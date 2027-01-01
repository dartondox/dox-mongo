import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_io/pool.dart';
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/dns/srv_resolver.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/topology/server_error.dart';
import 'package:dox_mongo_driver/src/topology/server_monitor.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// Which watch a client needs: one for the same settings in the process.
final class WatchKey {
  const WatchKey(this.settings, this.timeout);

  /// Of the connection string. The `+srv` ones have no hosts yet.
  final MongoSettings settings;

  /// The `requestTimeout` of the client, in microseconds.
  final int timeout;

  /// It has the password, so never log it.
  @override
  String toString() => jsonEncode(<Object>[settings.key, timeout]);

  factory WatchKey.parse(String key) => switch (jsonDecode(key)) {
    [String settings, int timeout] => WatchKey(
      MongoSettings.fromKey(settings),
      timeout,
    ),
    _ => throw const FormatException('bad key of a watch'),
  };
}

/// What the watch tells the isolates.
final class TopologyNews {
  const TopologyNews(
    this.key,
    this.settings,
    this.topology,
    this.lookupError, {
    this.clears = 0,
  });

  /// The [WatchKey], for an isolate that only has the handle.
  final String key;

  /// The settings of the pools: with the hosts of DNS.
  final MongoSettings settings;
  final Topology topology;

  /// Why DNS gave no servers. Null for none.
  final String? lookupError;

  /// How often a pool was cleared until now. Only the tests look at it.
  final int clears;

  Uint8List toBytes() {
    BsonWriter out = BsonWriter(4096)
      ..startDocument()
      ..writeString('key', key)
      ..writeString('settings', settings.key)
      ..writeInt('clears', clears);
    if (lookupError != null) out.writeString('lookupError', lookupError!);
    topology.write(out);
    return (out..end()).toBytes();
  }

  factory TopologyNews.read(Uint8List bytes) {
    BsonDocument from = BsonDocument.fromBytes(bytes);
    return TopologyNews(
      from.getString('key'),
      MongoSettings.fromKey(from.getString('settings')),
      Topology.read(from),
      from.getStringOrNull('lookupError'),
      clears: from.getInt('clears'),
    );
  }
}

/// What an isolate says to the watch.
abstract final class WatchOrder {
  /// A command waits for a server: look at all of them now.
  static final Uint8List check = BsonDocument().toBytes();

  static Uint8List failed(ServerError error) {
    BsonWriter out = BsonWriter(512)..startDocument();
    error.write(out);
    return (out..end()).toBytes();
  }
}

/// Knows all servers of a client. It runs one time in the process, and tells
/// each change to all isolates.
final class TopologyWatch extends Watch implements MonitorOwner {
  TopologyWatch(this._key) : _from = WatchKey.parse(_key);

  final String _key;
  final WatchKey _from;
  late MongoSettings _settings = _from.settings;
  late Topology _topology = Topology(_settings);
  final Map<MongoHost, ServerMonitor> _monitors = <MongoHost, ServerMonitor>{};
  bool _isStopped = false;
  String? _lookupError;
  int _lastNumber = 0;

  @override
  void start() {
    if (_settings.needsLookup) {
      unawaited(_resolve());
    } else {
      _follow();
    }
    // an isolate must know the settings before the first answer
    _publish();
  }

  @override
  void stop() {
    _isStopped = true;
    _lookupTimer?.cancel();
    for (ServerMonitor monitor in _monitors.values) {
      monitor.stop();
    }
  }

  @override
  void told(Uint8List bytes) {
    BsonDocument order = BsonDocument.fromBytes(bytes);
    if (order.isEmpty) {
      for (ServerMonitor monitor in _monitors.values) {
        monitor.request();
      }
      return;
    }
    _failed(ServerError.read(order));
  }

  int _clears = 0;

  void _publish() => publish(
    TopologyNews(
      _key,
      _settings,
      _topology,
      _lookupError,
      clears: _clears,
    ).toBytes(),
  );

  /// See [clear]. What is wrong with one of the two pools of a server is wrong
  /// with the other one too, so they are always cleared together. Thus it does not
  /// matter that both can have the same [generation].
  bool _clear(MongoHost host, [int? generation]) {
    MongoPoolSettings commands = _poolOf(host);
    MongoPoolSettings streams = commands.forStreams;
    if (clear(commands, generation)) {
      clear(streams);
    } else if (clear(streams, generation)) {
      clear(commands);
    } else {
      return false;
    }
    _clears++;
    return true;
  }

  MongoPoolSettings _poolOf(MongoHost host) =>
      MongoPoolSettings(_settings, host, timeout: _from.timeout);

  // ---- changes ----

  /// Starts and stops the monitors, so that each server has one.
  void _follow() {
    for (MongoHost host in _monitors.keys.toList()) {
      if (_topology[host] == null) _monitors.remove(host)!.stop();
    }
    for (ServerState server in _topology.servers) {
      _monitors[server.host] ??= ServerMonitor(
        _poolOf(server.host),
        connect,
        this,
      );
    }
  }

  void _change(Topology next) {
    Topology before = _topology;
    _topology = next;
    for (ServerState server in next.servers) {
      ServerState? old = before[server.host];
      // It was a primary until another one came: it has to say what it is now.
      if (old?.kind == ServerKind.primary &&
          server.kind == ServerKind.unknown) {
        _monitors[server.host]?.request();
      }
    }
    _follow();
  }

  ServerState _numbered(ServerState state) => state.numbered(++_lastNumber);

  @override
  bool get needsTimes => _topology.isReplicaSet;

  @override
  void checked(ServerState state) {
    if (_topology[state.host] == null) return;
    _change(_topology.update(_numbered(state)));
    if (state.kind == ServerKind.unknown) _clear(state.host);
    _publish();
  }

  @override
  void timed(MongoHost host, int roundTrip) {
    ServerState? server = _topology[host];
    if (server == null || server.kind == ServerKind.unknown) return;
    _topology = _topology.update(server.timed(roundTrip));
    _publish();
  }

  void _failed(ServerError error) {
    ServerState? server = _topology[error.host];
    if (server == null) return;
    Topology? next = error.change(_topology);
    // The pool knows if the connection was an old one. Two errors of one reason
    // count once.
    if (next != null && error.clears && !_clear(error.host, error.generation)) {
      next = null;
    }
    if (next == null) {
      // the isolate waits for news of this server
      _topology = _topology.update(_numbered(server));
    } else {
      _change(next.update(_numbered(next[error.host]!)));
      ServerMonitor? monitor = _monitors[error.host];
      if (!error.isState) {
        monitor?.cancel();
      } else if (error.version == null) {
        monitor?.doubt();
      } else {
        monitor?.request();
      }
    }
    _publish();
  }

  // ---- DNS ----

  /// The spec `polling-srv-records-for-mongos-discovery` says 60 s at least.
  static const Duration _rescan = Duration(seconds: 60);

  /// After an error. DNS can come back soon.
  static const Duration _again = Duration(seconds: 1);

  Timer? _lookupTimer;

  Future<void> _resolve() async {
    bool isFirst = _settings.needsLookup;
    Duration pause = _rescan;
    try {
      MongoSettings found = await const SrvResolver().resolve(_from.settings);
      if (_isStopped) return;
      _lookupError = null;
      if (isFirst) {
        _settings = found;
        _topology = Topology(found);
      } else if (_topology.kind == TopologyKind.unknown) {
        _topology = _topology.withSeeds(found.hosts);
      }
      _follow();
      _publish();
    } on MongoException catch (e) {
      if (_isStopped) return;
      pause = isFirst ? _again : _settings.heartbeatFrequency;
      if (isFirst) {
        _lookupError = e.message;
        _publish();
      }
    }
    _lookupTimer = Timer(pause, _rescanned);
  }

  /// A replica set that was found says itself who its members are.
  void _rescanned() {
    if (_settings.needsLookup || _topology.kind == TopologyKind.unknown) {
      unawaited(_resolve());
    }
  }
}
