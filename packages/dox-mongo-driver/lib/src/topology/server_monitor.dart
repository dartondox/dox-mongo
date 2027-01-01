import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/dox_io.dart' show Socket;
import 'package:dox_io/pool.dart' show Broken;
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/handshake.dart';
import 'package:dox_mongo_driver/src/engine/op_msg.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';

/// Opens a connection of its own to a server, see `Watch.connect`.
typedef Dial = Future<Socket> Function(
  MongoPoolSettings settings, {
  required Duration timeout,
});

/// A connection that only asks `hello`, with no login.
final class HelloConnection {
  HelloConnection._(this._socket, this._settings) {
    _socket.done.ignore();
    _bytes = StreamIterator<Uint8List>(_socket);
  }

  final Socket _socket;
  final MongoPoolSettings _settings;
  late final StreamIterator<Uint8List> _bytes;
  bool _isClosed = false;

  /// What came after the last message.
  Uint8List _rest = Uint8List(0);

  /// The id of the message that the next answer is for.
  int _id = 0;

  /// The server sends the next answer by itself.
  bool _streams = false;

  /// Connects, and asks the first time. Gives the answer, and how long it took
  /// in microseconds.
  static Future<(HelloConnection, BsonDocument, int)> open(
    Dial dial,
    MongoPoolSettings settings,
  ) async {
    Duration limit = _limitOf(settings);
    Socket socket = await dial(settings, timeout: limit);
    HelloConnection connection = HelloConnection._(socket, settings);
    try {
      Stopwatch time = Stopwatch()..start();
      BsonDocument answer = await connection._ask(limit, isFirst: true);
      return (connection, answer, time.elapsedMicroseconds);
    } on Object {
      connection.close();
      rethrow;
    }
  }

  /// `connectTimeoutMS`, where zero is no limit.
  static Duration _limitOf(MongoPoolSettings settings) =>
      settings.mongo.connectTimeout == Duration.zero
      ? const Duration(days: 365)
      : settings.mongo.connectTimeout;

  void close() {
    _isClosed = true;
    _socket.destroy();
  }

  /// The answer of now.
  Future<BsonDocument> ask() => _ask(_limitOf(_settings));

  /// The answer when the server has another state than [version], or after
  /// `heartbeatFrequencyMS`.
  Future<BsonDocument> wait(TopologyVersion version) {
    Duration limit = _limitOf(_settings) + _settings.mongo.heartbeatFrequency;
    return _streams ? _read(limit) : _ask(limit, version: version);
  }

  Future<BsonDocument> _ask(
    Duration limit, {
    bool isFirst = false,
    TopologyVersion? version,
  }) {
    BsonWriter out = BsonWriter(1024);
    OpMsg.start(out);
    OpMsg.startBody(out);
    out.writeInt('hello', 1);
    if (isFirst) {
      out
        ..writeDocument('client', Handshake.client(_settings.mongo.appName))
        ..writeString('backpressure', Handshake.backpressure);
    }
    if (version != null) {
      version.write(out);
      out.writeValue(
        'maxAwaitTimeMS',
        BsonInt64(_settings.mongo.heartbeatFrequency.inMilliseconds),
      );
    }
    out
      ..writeString(r'$db', 'admin')
      ..end();
    _id = OpMsg.finish(out, flags: version == null ? 0 : OpMsg.manyAnswers);
    _socket.add(out.toBytes());
    return _read(limit);
  }

  Future<BsonDocument> _read(Duration limit) async {
    try {
      return await _message().timeout(limit);
    } on TimeoutException {
      close();
      throw const MongoTimeoutException('no answer to hello in time');
    } on MongoException {
      rethrow;
    } on Object {
      // what a socket says has no more than this
      throw const MongoConnectionException('the connection broke');
    }
  }

  /// A good answer has less than 10 kB.
  static const int _maxAnswer = 1 << 20;

  Future<BsonDocument> _message() async {
    BytesBuilder parts = BytesBuilder(copy: false)..add(_rest);
    int need = 4;
    while (true) {
      while (parts.length < need) {
        if (!await _bytes.moveNext() || _isClosed) {
          throw const MongoConnectionException(
            'the server closed the connection',
          );
        }
        parts.add(_bytes.current);
      }
      Uint8List all = parts.takeBytes();
      ByteData data = ByteData.sublistView(all);
      BsonDocument? answer = _take(all, data);
      if (answer != null) return answer;
      need = data.getInt32(0, Endian.little);
      if (need > _maxAnswer) {
        throw const MongoConnectionException('the answer to hello is too big');
      }
      parts.add(all);
    }
  }

  /// The first message of [b], or null when it is not all there.
  BsonDocument? _take(Uint8List b, ByteData d) {
    try {
      int end = OpMsg.endOf(d, 0, b.length);
      if (end < 0) return null;
      BsonDocument answer = DocumentCommand.documentOf(
        b,
        d,
        0,
        end,
        _id,
        many: true,
      );
      _streams = OpMsg.hasMore(d, 0);
      // the next answer of a stream is for the one before it
      if (_streams) _id = OpMsg.idOf(d, 0);
      _rest = Uint8List.sublistView(b, end);
      return answer;
    } on Broken catch (e) {
      // that is only for the pools
      throw e.error;
    }
  }
}

/// Who gets the news of a [ServerMonitor].
abstract interface class MonitorOwner {
  /// A check gave [state]. An unknown one: it failed.
  void checked(ServerState state);

  /// [host] answers in [roundTrip] microseconds now.
  void timed(MongoHost host, int roundTrip);

  /// The set has members, so the answer times count.
  bool get needsTimes;
}

/// Asks one server again and again how it is, with the rules of the MongoDB
/// spec `server-monitoring`.
///
/// The server answers at once when its state changes, and after
/// `heartbeatFrequencyMS` when nothing changes. So it costs nearly nothing.
final class ServerMonitor {
  ServerMonitor(this.settings, this._dial, this._owner) {
    unawaited(_checks());
  }

  final MongoPoolSettings settings;
  final Dial _dial;
  final MonitorOwner _owner;

  MongoHost get host => settings.server;
  Duration get _pause => settings.mongo.heartbeatFrequency;

  bool _isStopped = false;
  HelloConnection? _connection;

  /// Another one after each [cancel]: the check that runs is for nothing.
  int _round = 0;

  final AverageTime _times = AverageTime();

  void stop() {
    _isStopped = true;
    cancel();
    _wake();
    _wakeTimes();
  }

  /// A connection to the server broke, so the check that runs says nothing
  /// any more. The next one starts now, or [_shortest] after the last one.
  void cancel() {
    _round++;
    _connection?.close();
    _connection = null;
  }

  // ---- state ----

  /// The shortest time between two checks.
  static const Duration _shortest = Duration(milliseconds: 500);

  final Stopwatch _sinceCheck = Stopwatch()..start();
  Completer<void>? _resting;
  Timer? _timer;

  /// The next check is now, or [_shortest] after the last one. Nothing happens
  /// while one runs.
  void request() {
    if (_resting != null) _wakeAfter(_shortest - _sinceCheck.elapsed);
  }

  Timer? _doubt;

  /// The server said that it has another state, with no version of it.
  ///
  /// It mostly sends the news by itself. To ask again at once would be too
  /// early: a primary that steps down still says for some milliseconds that it
  /// is one. But when its state is the old one there are no news, and the check
  /// that runs would take until the next heartbeat.
  void doubt() {
    request();
    if (_resting == null) _doubt ??= Timer(_shortest, cancel);
  }

  void _wakeAfter(Duration time) {
    _timer?.cancel();
    _timer = Timer(time.isNegative ? Duration.zero : time, _wake);
  }

  void _wake() {
    _timer?.cancel();
    _resting?.complete();
    _resting = null;
  }

  Future<void> _rest(Duration time) {
    if (_isStopped) return Future<void>.value();
    Completer<void> resting = _resting = Completer<void>();
    _wakeAfter(time);
    return resting.future;
  }

  /// So many answers can come one right after the other: an election has some
  /// changes in a short time.
  static const int _maxQuick = 10;

  Future<void> _checks() async {
    int quick = 0;
    ServerState last = ServerState.unknown(host);
    while (!_isStopped) {
      int round = _round;
      ServerState state = await _check(last);
      _doubt?.cancel();
      _doubt = null;
      if (_isStopped) return;
      if (round != _round) {
        // cancelled: its owner knows why
        last = ServerState.unknown(host);
        await _rest(_shortest - _sinceCheck.elapsed);
        continue;
      }
      Duration early = _shortest - _sinceCheck.elapsed;
      quick = early > Duration.zero ? quick + 1 : max(0, quick - 1);
      _sinceCheck.reset();
      bool wasGood = last.kind != ServerKind.unknown;
      last = state;
      _owner.checked(state);
      if (state.kind == ServerKind.unknown) {
        _times.reset();
        // one lost connection is no lost server
        if (!wasGood) {
          await _rest(_pause);
        } else if (early > Duration.zero) {
          await _rest(early);
        }
      } else {
        if (_owner.needsTimes) _startTimes();
        // else the next question waits at the server
        if (state.topologyVersion == null) {
          await _rest(_pause);
        } else if (quick > _maxQuick) {
          await _rest(early);
        }
      }
    }
  }

  Future<ServerState> _check(ServerState last) async {
    try {
      HelloConnection? connection = _connection;
      BsonDocument hello;
      if (connection == null) {
        int round = _round;
        int time;
        (connection, hello, time) = await HelloConnection.open(_dial, settings);
        if (round != _round) {
          connection.close();
          return ServerState.unknown(host);
        }
        _connection = connection;
        _times.add(time);
      } else {
        TopologyVersion? version = last.topologyVersion;
        hello = version == null
            ? await connection.ask()
            : await connection.wait(version);
      }
      return ServerState.fromHello(
        host,
        hello,
        checkedAt: DateTime.now().millisecondsSinceEpoch,
        roundTrip: _times.value,
      );
    } on MongoException catch (e) {
      _connection?.close();
      _connection = null;
      if (e is MongoServerException && e.code == Handshake.commandNotFound) {
        // the version 0 says that it is too old
        return ServerState.fromHello(host, BsonDocument());
      }
      return ServerState.unknown(
        host,
        error: e.message,
        isHung: e is MongoTimeoutException,
      );
    }
  }

  // ---- answer times ----

  /// The answers of [_checks] come when the server wants, so their time says
  /// nothing. This is a connection for the time alone.
  void _startTimes() {
    if (_hasTimes) return;
    _hasTimes = true;
    unawaited(_measure());
  }

  bool _hasTimes = false;
  Completer<void>? _restingTimes;
  Timer? _timesTimer;

  void _wakeTimes() {
    _timesTimer?.cancel();
    _restingTimes?.complete();
    _restingTimes = null;
  }

  Future<void> _measure() async {
    HelloConnection? connection;
    while (true) {
      Completer<void> resting = _restingTimes = Completer<void>();
      _timesTimer = Timer(_pause, _wakeTimes);
      await resting.future;
      if (_isStopped) break;
      try {
        int time;
        if (connection == null) {
          (connection, _, time) = await HelloConnection.open(_dial, settings);
        } else {
          Stopwatch watch = Stopwatch()..start();
          await connection.ask();
          time = watch.elapsedMicroseconds;
        }
        if (_isStopped) break;
        _times.add(time);
        _owner.timed(host, _times.value);
      } on MongoException {
        // only [_checks] says what the server is
        connection?.close();
        connection = null;
      }
    }
    connection?.close();
  }
}

/// The usual time of an answer: the last ones count more.
final class AverageTime {
  static const double _weight = 0.2;
  double? _value;

  /// In microseconds.
  int get value => (_value ?? 0).round();

  void add(int time) {
    double? before = _value;
    _value = before == null
        ? time.toDouble()
        : _weight * time + (1 - _weight) * before;
  }

  void reset() => _value = null;
}
