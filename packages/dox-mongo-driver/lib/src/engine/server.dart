import 'package:dox_io/pool.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/connection.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/handshake.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/topology/server_error.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';

/// One server of a [Cluster] in this isolate, with its pools of connections: one
/// for the commands, and one for the change streams.
final class MongoServer {
  MongoServer(this._cluster, this._settings, this.state);

  final Cluster _cluster;
  final MongoPoolSettings _settings;

  /// What is known of it now.
  ServerState state;

  MongoHost get host => _settings.server;

  /// The commands that wait or run here. Of two servers, the one with fewer
  /// gets the next command. Without those that wait for a change: they are no
  /// work for the server.
  int commands = 0;

  // ponytail: the open of an isolate that ended with no close stays, so the
  // pool lives until the process ends. Its free connections close with
  // maxIdleTimeMS.
  int? _handle;
  int? _streamsHandle;
  bool _isClosed = false;

  /// Who uses each pool, by the key of its settings, for [loginFailed].
  static final Map<String, Set<MongoServer>> _users =
      <String, Set<MongoServer>>{};

  /// Null: there was no command yet. It can be another one after each call, see
  /// [Engine.find].
  Pool? get _pool => switch (_handle) {
    int handle => mongo.find(handle),
    null => null,
  };

  int _openPool() => _handle = _open(_settings);
  int _openStreams() => _streamsHandle = _open(_settings.forStreams);

  int _open(MongoPoolSettings settings) {
    int handle = mongo.open(settings);
    (_users[settings.key] ??= <MongoServer>{}).add(this);
    return handle;
  }

  ServerLimits get limits {
    Pool? pool = _pool;
    return pool == null ? ServerLimits.usual : MongoConnection.limitsOf(pool);
  }

  /// Sends [command]. Its end comes to [Cluster.answered] or [Cluster.failed].
  void run(Command<Object?> command) {
    command.server = this;
    bool waits = command.waitsForChange;
    if (!waits) commands++;
    try {
      if (_isClosed) {
        throw mongo.driver.error('the server $host left the replica set');
      }
      mongo.query(
        command.pool = mongo.find(
          waits ? _streamsHandle ?? _openStreams() : _handle ?? _openPool(),
        ),
        command,
        const <Object?>[],
        0,
      );
    } on Object catch (e, stack) {
      _cluster.failed(command, e, stack);
    }
  }

  /// [command] has an answer or an error.
  void ended(Command<Object?> command) {
    if (!command.waitsForChange) commands--;
  }

  /// The server hangs, see [ServerState.isHung]: the commands on the connections
  /// of before fail now, and do not wait for the `requestTimeout`.
  void interrupt() {
    int? streams = _streamsHandle;
    for (PoolConnection conn in <PoolConnection>[
      ...?_pool?.conns,
      if (streams != null) ...mongo.find(streams).conns,
    ]) {
      if (conn.isStale) {
        conn.lost(
          mongo.driver.error('the server $host gives no answer any more'),
        );
      }
    }
  }

  /// The running commands end. The pool closes with its last user.
  void close() {
    _isClosed = true;
    _close(_settings, _handle);
    _close(_settings.forStreams, _streamsHandle);
  }

  void _close(MongoPoolSettings settings, int? handle) {
    if (handle == null) return;
    Set<MongoServer> users = _users[settings.key]!..remove(this);
    if (users.isEmpty) _users.remove(settings.key);
    mongo.close(handle, mongo.find(handle));
  }

  /// The errors that came from a login, see [loginFailed].
  static final Expando<bool> _ofLogin = Expando<bool>();

  static bool isOfLogin(Object error) => _ofLogin[error] ?? false;

  /// A login on a connection of [pool] failed. [generation]: of it.
  static void loginFailed(Pool pool, Object error, int generation) {
    _ofLogin[error] = true;
    for (MongoServer server
        in _users[pool.settings?.key] ?? const <MongoServer>{}) {
      server._cluster.report(
        ServerError.network(server.host, '$error', generation),
      );
    }
  }
}
