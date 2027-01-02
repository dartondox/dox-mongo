import 'dart:ffi' show Abi;
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/op_msg.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/login/mongo_credential.dart';
import 'package:dox_mongo_driver/src/login/scram_login.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// What one server takes, from its answer to `hello` on a connection.
final class ServerLimits {
  const ServerLimits({
    required this.document,
    required this.message,
    required this.writes,
    this.hasSessions = false,
    this.isMember = false,
  });

  /// All servers have these today, so they count until the first answer.
  static const ServerLimits usual = ServerLimits(
    document: 16777216,
    message: OpMsg.maxLength,
    writes: 100000,
  );

  /// The biggest document.
  final int document;

  /// The biggest message.
  final int message;

  /// The most writes in one command.
  final int writes;

  /// The server takes the id of a session. The connection knows it best: what
  /// the monitor says can be from before or after.
  final bool hasSessions;

  /// It is in a replica set, or waits for one.
  final bool isMember;
}

/// The first messages of a connection: `hello`, and the login.
///
/// `hello` has the first step of the login in it, so a login needs two round
/// trips and not three. It makes and reads messages, and knows nothing of
/// sockets.
final class Handshake {
  Handshake(this._settings);

  /// The version in the pubspec. The server writes it in its log.
  static const String version = '0.1.0-alpha.2';

  final MongoSettings _settings;
  late final MongoCredential? _credential = _settings.credential;
  late ScramLogin _login;

  ServerLimits limits = ServerLimits.usual;

  /// Of the last message.
  int id = 0;

  /// What to do with the next answer.
  late BsonWriter? Function(BsonDocument answer) _next;
  int _conversation = 0;

  /// 7.0, see `wireversion-featurelist` of the specs.
  static const int _oldestVersion = 21;

  /// Of a server that does not know `hello`: only those before 4.4.2.
  static const int commandNotFound = 59;

  // ---- hello ----

  BsonWriter hello() {
    BsonWriter out = _start('hello');
    out
      ..writeBool('helloOk', true)
      ..writeDocument('client', client(_settings.appName))
      ..writeString('backpressure', backpressure);
    MongoCredential? credential = _credential;
    if (credential != null) {
      out
        ..writeString(
          'saslSupportedMechs',
          '${credential.source}.${credential.user}',
        )
        ..startDocument('speculativeAuthenticate');
      _saslStart(out);
      out
        ..writeString('db', credential.source)
        ..end();
    }
    return _end(out, 'admin', _readHello);
  }

  /// The most bytes of the document with the client, or the server ends the
  /// connection.
  static const int _maxClient = 512;

  /// The server can say that it has too much to do, see the spec
  /// `client-backpressure`.
  static const String backpressure = '2';

  /// What the server writes in its log about this client.
  static BsonDocument client(String? appName) {
    BsonDocument client = _describe(appName, full: true);
    return client.toBytes().length <= _maxClient
        ? client
        : _describe(appName, full: false);
  }

  /// The name of the app has 128 bytes at most, so the short form always fits.
  static BsonDocument _describe(String? appName, {required bool full}) {
    BsonDocument client = BsonDocument();
    if (appName != null) {
      client.setDocument(
        'application',
        BsonDocument()..setString('name', appName),
      );
    }
    client.setDocument(
      'driver',
      BsonDocument()
        ..setString('name', 'dox_mongo_driver')
        ..setString('version', version),
    );
    BsonDocument os = BsonDocument()
      ..setString('type', switch (Platform.operatingSystem) {
        'linux' => 'Linux',
        'macos' => 'Darwin',
        'windows' => 'Windows',
        _ => 'unknown',
      });
    if (full) {
      os
        ..setString('architecture', '${Abi.current()}'.split('_').last)
        ..setString('version', Platform.operatingSystemVersion);
    }
    client
      ..setDocument('os', os)
      ..setString('platform', 'Dart ${Platform.version.split(' ').first}');
    return client;
  }

  /// The server answered to `hello`: what comes now is the login.
  bool hasAnswer = false;

  BsonWriter? _readHello(BsonDocument answer) {
    hasAnswer = true;
    int newest = answer.getIntOrNull('maxWireVersion') ?? 0;
    if (newest < _oldestVersion) throw _tooOld;
    if (answer.getStringOrNull('msg') == 'isdbgrid') {
      throw const MongoException(
        'the server is a mongos: sharded clusters are not supported',
      );
    }
    limits = ServerLimits(
      document: _limit(answer, 'maxBsonObjectSize'),
      message: _limit(answer, 'maxMessageSizeBytes'),
      writes: _limit(answer, 'maxWriteBatchSize'),
      hasSessions: answer.getIntOrNull('logicalSessionTimeoutMinutes') != null,
      isMember:
          answer.getStringOrNull('setName') != null ||
          (answer.getBoolOrNull('isreplicaset') ?? false),
    );
    if (_credential == null) return null;
    BsonDocument? first = answer.getDocumentOrNull('speculativeAuthenticate');
    if (first != null) return _prove(first);
    BsonArray? known = answer.getArrayOrNull('saslSupportedMechs');
    if (known != null &&
        !known.values.contains(const BsonString(ScramLogin.mechanism))) {
      throw const MongoException(
        'the login failed: the user has no SCRAM-SHA-256 password, only an '
        'older kind like SCRAM-SHA-1. Set its password again with the '
        'mechanism SCRAM-SHA-256',
      );
    }
    // the server says why it is not good
    BsonWriter out = _start('saslStart');
    _saslFields(out);
    return _end(out, _credential.source, _prove);
  }

  static const MongoException _tooOld = MongoException(
    'the server is too old: MongoDB 7.0 or newer is needed',
  );

  static int _limit(BsonDocument answer, String name) {
    int limit = answer.getInt(name);
    if (limit < 1) throw MongoException('the server has a bad $name: $limit');
    return limit;
  }

  // ---- login ----

  void _saslStart(BsonWriter out) {
    out.writeInt('saslStart', 1);
    _saslFields(out);
  }

  /// A new login: each one has its own nonce.
  void _saslFields(BsonWriter out) {
    _login = ScramLogin(_credential!);
    out
      ..writeString('mechanism', ScramLogin.mechanism)
      ..writeBinary('payload', _login.start())
      ..startDocument('options')
      ..writeBool('skipEmptyExchange', true)
      ..end();
  }

  BsonWriter _prove(BsonDocument answer) {
    _conversation = answer.getInt('conversationId');
    return _continue(_login.prove(answer.getBytes('payload')), _finish);
  }

  BsonWriter? _finish(BsonDocument answer) {
    _login.finish(answer.getBytes('payload'));
    return answer.getBool('done') ? null : _continue(Uint8List(0), _isDone);
  }

  BsonWriter? _isDone(BsonDocument answer) => answer.getBool('done')
      ? null
      : throw const MongoException('the login failed: it has no end');

  BsonWriter _continue(
    Uint8List payload,
    BsonWriter? Function(BsonDocument answer) next,
  ) {
    BsonWriter out = _start('saslContinue')
      ..writeInt('conversationId', _conversation)
      ..writeBinary('payload', payload);
    return _end(out, _credential!.source, next);
  }

  // ---- messages ----

  static BsonWriter _start(String command) {
    BsonWriter out = BsonWriter(1024);
    OpMsg.start(out);
    OpMsg.startBody(out);
    return out..writeInt(command, 1);
  }

  BsonWriter _end(
    BsonWriter out,
    String database,
    BsonWriter? Function(BsonDocument answer) next,
  ) {
    out
      ..writeString(r'$db', database)
      ..end();
    id = OpMsg.finish(out);
    _next = next;
    return out;
  }

  /// Reads an [answer], and gives the next message. Null: the connection is
  /// ready.
  BsonWriter? read(BsonDocument answer) {
    BsonWriter? message = _next(answer);
    // the `done` of the server says nothing about who it is
    if (message == null && _credential != null && !_login.isDone) {
      throw const MongoException('the login failed: it ended too early');
    }
    return message;
  }

  /// The server refused a message of the handshake.
  MongoException refused(MongoServerException error) {
    if (error.code == commandNotFound) return _tooOld;
    return MongoServerException(
      'the login failed: ${error.message}',
      code: error.code,
      codeName: error.codeName,
      labels: error.labels,
    );
  }
}
