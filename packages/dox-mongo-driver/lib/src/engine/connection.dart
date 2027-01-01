import 'dart:developer' show Timeline;
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/pool.dart';
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/handshake.dart';
import 'package:dox_mongo_driver/src/engine/op_msg.dart';
import 'package:dox_mongo_driver/src/engine/server.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';

/// One connection to a MongoDB server, with one command at a time.
final class MongoConnection extends PoolConnection {
  MongoConnection(super.pool, super.slot, super.born, super.last) {
    Duration limit = _settings.mongo.connectTimeout;
    if (limit == Duration.zero) return;
    _connectUntil = Timeline.now + limit.inMicroseconds;
    if (state != PoolConnection.ready) engine.dueAt(_connectUntil);
  }

  late final MongoPoolSettings _settings = pool.settings! as MongoPoolSettings;

  /// Only before it is ready.
  late final Handshake _handshake = Handshake(_settings.mongo);

  /// The login is done.
  bool _isOpen = false;

  ServerLimits _limits = ServerLimits.usual;

  /// The limits of the server of each pool, for the writes that are split
  /// before they have a connection.
  static final Expando<ServerLimits> _known = Expando<ServerLimits>();

  static ServerLimits limitsOf(Pool pool) => _known[pool] ?? ServerLimits.usual;

  // ---- moves ----

  @override
  List<Object?> save(BytesBuilder fresh) => <Object?>[
    _limits.document,
    _limits.message,
    _limits.writes,
    _limits.hasSessions,
    _limits.isMember,
  ];

  @override
  void restore(List<Object?> state) {
    _isOpen = true;
    _setLimits(
      ServerLimits(
        document: state[0]! as int,
        message: state[1]! as int,
        writes: state[2]! as int,
        hasSessions: state[3]! as bool,
        isMember: state[4]! as bool,
      ),
    );
  }

  void _setLimits(ServerLimits limits) => _known[pool] = _limits = limits;

  // ---- connect ----

  /// `connectTimeoutMS`, for the connect with TLS and the login. The pool has
  /// its own limit of 15 s.
  int _connectUntil = _never;
  static const int _never = 0x7fffffffffffffff;

  @override
  int expire() {
    int next = super.expire();
    if (state >= PoolConnection.ready) return next;
    if (engine.now < _connectUntil) return min(next, _connectUntil);
    lost(mongo.driver.error(_settings.connectError('connection timed out')));
    return _never;
  }

  @override
  void connected() => hasTls ? startTls() : secured();

  /// Never: no server is asked if it has TLS.
  @override
  void asked() => mongo.driver.badMessage();

  @override
  void secured() {
    state = PoolConnection.greeting;
    try {
      _send(_handshake.hello());
    } on MongoException catch (e) {
      // eg. a user with no password
      throw Broken(e);
    }
  }

  void _send(BsonWriter message) {
    bytes(Uint8List.sublistView(message.out, 0, message.len));
    engine.touch(this);
  }

  @override
  void greet(Uint8List b, ByteData d, int end) {
    while (state == PoolConnection.greeting) {
      int at = this.at;
      int next = OpMsg.endOf(d, at, end);
      if (next < 0) return;
      this.at = next;
      BsonWriter? message;
      try {
        message = _handshake.read(
          DocumentCommand.documentOf(b, d, at, next, _handshake.id),
        );
      } on MongoServerException catch (e) {
        throw Broken(_handshake.refused(e));
      } on BsonException catch (e) {
        throw Broken(
          MongoException('the login failed: bad answer: ${e.message}'),
        );
      } on MongoException catch (e) {
        throw Broken(e);
      }
      if (message == null) {
        _setLimits(_handshake.limits);
        _isOpen = true;
        opened();
      } else {
        _send(message);
      }
    }
  }

  /// An error of the login says that the others can not log in either. Only the
  /// connection knows that it was the login: see [MongoServer.loginFailed].
  @override
  bool clears(Object error) {
    // it is closed by now, so its state does not say where it was
    if (!_isOpen && _handshake.hasAnswer) {
      MongoServer.loginFailed(pool, error, generation);
    }
    return false;
  }

  // ---- commands ----

  @override
  void put(covariant Command<Object?> request, List<Object?> values) {
    request.finish(_settings.mongo, _limits);
    if (request.length > _limits.message) {
      throw MongoException(
        'the command has ${request.length} bytes, and the server takes '
        '${_limits.message}',
      );
    }
    request.giveTo(this);
  }

  /// MongoDB has no message for it: the server stops a read when the connection
  /// closes.
  @override
  void stopping(StopRequest request) => lost(mongo.driver.cancelled());

  /// Never: [stopping] does not ask for it.
  @override
  Future<void> stop() => Future<void>.value();

  @override
  int needOf(ByteData d, int rest) => OpMsg.needOf(d, rest);

  @override
  void replies(Uint8List b, ByteData d, int end) {
    while (true) {
      int at = this.at;
      int next = OpMsg.endOf(d, at, end);
      if (next < 0) return;
      this.at = next;
      Command<Object?>? command = head as Command<Object?>?;
      if (command == null) {
        throw Broken(
          const MongoConnectionException(
            'dox_mongo_driver: an answer for no command',
          ),
        );
      }
      Object? error;
      StackTrace? stack;
      try {
        command.read(b, d, at, next);
      } on Broken {
        rethrow;
      } on BsonException catch (e, s) {
        error = mongo.driver.unreadable(e);
        stack = s;
      } on MongoException catch (e) {
        error = e;
      } on Object catch (e, s) {
        // of the codec of the app
        error = e;
        stack = s;
      }
      pop(command);
      if (holds && head == null) proceed();
      error == null ? command.complete() : command.fail(error, stack);
    }
  }
}
