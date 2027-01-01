import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// A server that says what a test wants: for answers that MongoDB does not
/// give.
///
/// It answers `hello` like MongoDB 8.0, unless the test wants another answer.
base class FakeMongo {
  FakeMongo(this._answer, {this._answerMonitor});

  /// Like [_answer], for the connections of the monitor. They do not count in
  /// [connections].
  final List<int>? Function(FakePeer peer, FakeCommand command)? _answerMonitor;

  /// Gets each command. Gives the bytes to send, see [reply]. Null: what a
  /// good server says. An empty list: nothing.
  final List<int>? Function(FakePeer peer, FakeCommand command) _answer;

  late final ServerSocket _server;
  int connections = 0;

  /// The connections that are open now, also those of the monitor.
  int open = 0;

  int get port => _server.port;

  Future<void> start() async {
    _server = await ServerSocket.bind('127.0.0.1', 0);
    _server.listen(_serve);
  }

  Future<void> stop() => _server.close();

  void _serve(Socket socket) {
    connections++;
    open++;
    socket
      ..setOption(SocketOption.tcpNoDelay, true)
      ..setRawOption(_reset)
      // a client that left is no error of the test
      ..done.ignore();
    FakePeer peer = FakePeer(socket);
    BytesBuilder got = BytesBuilder();
    socket.listen(
      (Uint8List part) {
        got.add(part);
        Uint8List all = got.takeBytes();
        int at = 0;
        while (all.length - at >= 4) {
          int length = ByteData.sublistView(all).getInt32(at, Endian.little);
          if (all.length - at < length) break;
          _take(peer, FakeCommand(Uint8List.sublistView(all, at, at + length)));
          at += length;
        }
        got.add(Uint8List.sublistView(all, at));
      },
      onError: (Object _) {},
      onDone: () {
        open--;
        socket.destroy();
      },
    );
  }

  void _take(FakePeer peer, FakeCommand command) {
    if (command.name == 'hello' && !command.document.contains('helloOk')) {
      // only the connections of the pool say that
      if (!peer.isMonitor) connections--;
      peer.isMonitor = true;
    }
    List<int> bytes =
        (peer.isMonitor ? _answerMonitor : _answer)?.call(peer, command) ??
        reply(command.id, peer.usual(command));
    if (bytes.isNotEmpty && !peer.isClosed) peer.socket.add(bytes);
  }

  /// SO_LINGER with 0 seconds: a close is a reset. Else each connection keeps
  /// its port for a while, and many of them take all ports of the system.
  static final RawSocketOption _reset = RawSocketOption(
    RawSocketOption.levelSocket,
    Platform.isLinux ? 13 : 0x80,
    Uint8List.sublistView(Int32List.fromList(<int>[1, 0])),
  );

  // ---- messages ----

  static const String hello =
      '"maxWireVersion":25,"maxBsonObjectSize":16777216,'
      '"maxMessageSizeBytes":48000000,"maxWriteBatchSize":100000,"ok":1.0';

  static Uint8List reply(int to, BsonDocument document) =>
      message(to, <int>[0, ...document.toBytes()]);

  /// A message with the [sections]. The others: what a test wants to be wrong.
  static Uint8List message(
    int to,
    List<int> sections, {
    int? length,
    int opCode = 2013,
    int flags = 0,
  }) {
    Uint8List head = Uint8List(20);
    ByteData.sublistView(head)
      ..setInt32(0, length ?? 20 + sections.length, Endian.little)
      ..setInt32(4, 7, Endian.little)
      ..setInt32(8, to, Endian.little)
      ..setInt32(12, opCode, Endian.little)
      ..setUint32(16, flags, Endian.little);
    return (BytesBuilder()
          ..add(head)
          ..add(sections))
        .takeBytes();
  }

  /// The answer to a `find`, or to a `getMore`.
  static BsonDocument batch(
    List<BsonDocument> rows, {
    int cursor = 0,
    bool isNext = false,
  }) => BsonDocument(<(String, BsonValue)>[
    (
      'cursor',
      BsonDocument(<(String, BsonValue)>[
        (isNext ? 'nextBatch' : 'firstBatch', BsonArray(rows)),
        ('id', BsonInt64(cursor)),
        ('ns', const BsonString('a.b')),
      ]),
    ),
    ('ok', const BsonDouble(1)),
  ]);
}

/// A command as a [FakeMongo] got it.
final class FakeCommand {
  FakeCommand(Uint8List bytes)
    : id = ByteData.sublistView(bytes).getInt32(4, Endian.little),
      document = _body(bytes);

  final int id;
  final BsonDocument document;

  String get name => document.names.first;

  static BsonDocument _body(Uint8List bytes) {
    ByteData data = ByteData.sublistView(bytes);
    int at = 20;
    while (bytes[at] == 1) {
      at += 1 + data.getInt32(at + 1, Endian.little);
    }
    return BsonDocument.fromBytes(Uint8List.sublistView(bytes, at + 1));
  }
}

/// A client of a [FakeMongo], with the server side of SCRAM for the password
/// [password].
final class FakePeer {
  FakePeer(this.socket);

  static const String password = 'pw';

  final Socket socket;
  bool isClosed = false;
  bool isMonitor = false;

  /// How many commands came on this connection.
  int step = 0;

  String _first = '';
  String _challenge = '';

  void close() {
    isClosed = true;
    socket.destroy();
  }

  /// The answer of a good server to [command].
  BsonDocument usual(FakeCommand command) {
    step++;
    BsonDocument document = command.document;
    switch (command.name) {
      case 'hello':
        BsonDocument? login = document.getDocumentOrNull(
          'speculativeAuthenticate',
        );
        BsonDocument answer = BsonDocument.fromExtendedJson(
          '{${FakeMongo.hello}}',
        );
        if (login != null) {
          answer.setDocument('speculativeAuthenticate', challenge(login));
        }
        return answer;
      case 'saslStart':
        return challenge(document);
      case 'saslContinue':
        return prove(document);
      case 'find':
        return FakeMongo.batch(<BsonDocument>[
          BsonDocument()..setString('a', 'hello'),
        ]);
    }
    return BsonDocument()..setDouble('ok', 1);
  }

  BsonDocument challenge(BsonDocument start) {
    _first = utf8.decode(start.getBytes('payload')).substring(3);
    String nonce = _first.substring(_first.indexOf('r=') + 2);
    _challenge = 'r=${nonce}server,s=${base64.encode(_salt)},i=4096';
    return _step(_challenge, isDone: false);
  }

  static final List<int> _salt = List<int>.filled(28, 5);

  BsonDocument prove(BsonDocument next, {bool isDone = true}) {
    String last = utf8.decode(next.getBytes('payload'));
    String bare = last.substring(0, last.lastIndexOf(',p='));
    Digest signature = Hmac(
      sha256,
      _serverKey,
    ).convert(utf8.encode('$_first,$_challenge,$bare'));
    return _step('v=${base64.encode(signature.bytes)}', isDone: isDone);
  }

  static final List<int> _serverKey = () {
    Hmac hmac = Hmac(sha256, utf8.encode(password));
    List<int> block = hmac.convert(<int>[..._salt, 0, 0, 0, 1]).bytes;
    List<int> salted = block.toList();
    for (int i = 1; i < 4096; i++) {
      block = hmac.convert(block).bytes;
      for (int j = 0; j < 32; j++) {
        salted[j] ^= block[j];
      }
    }
    return Hmac(sha256, salted).convert(utf8.encode('Server Key')).bytes;
  }();

  static BsonDocument _step(String payload, {required bool isDone}) =>
      BsonDocument()
        ..setInt('conversationId', 1)
        ..setBool('done', isDone)
        ..set('payload', BsonBinary(utf8.encode(payload)))
        ..setDouble('ok', 1);
}

/// Different bytes of a good message, the same ones in each run.
final class Damage {
  Damage(int seed) : _random = Random(seed);

  final Random _random;

  Uint8List hurt(Uint8List good) {
    Uint8List bad = Uint8List.fromList(good);
    for (int i = _random.nextInt(3); i >= 0; i--) {
      bad[_random.nextInt(bad.length)] = _random.nextInt(256);
    }
    return bad;
  }
}
