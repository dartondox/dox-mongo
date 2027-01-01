import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

import '../../test/fake_server.dart';

/// A server on a loopback port that gives the answers of an input.
///
/// An input: byte 0 the size of the pieces, byte 1 the kind of the command,
/// then the answers, each one with 2 bytes for its length before it. The
/// answers go out one after the other, one for each message of the client.
/// After the last one the server closes the connection. Only the first
/// connection of a run gets them: a cursor whose connection broke goes on with
/// a new one, and the first answer again and again would give rows with no end.
final class ScriptedServer {
  /// [greets]: the connection is ready with no login, and the answers are for
  /// the commands. Else the first one is for the `hello` of a login.
  ScriptedServer({required this.greets});

  final bool greets;
  late FakeMongo _server;
  List<Uint8List> _answers = const <Uint8List>[];
  int _piece = 1;
  int _runs = 0;

  /// The first connection of this run.
  FakePeer? _first;

  /// The number of the run that a `hello` is of: each one has it as its appName.
  static String _runOf(FakeCommand hello) => hello.document
      .getDocument('client')
      .getDocument('application')
      .getString('name');

  /// In a seed: the id of the message that the answer is for.
  static const int _rightId = 0x7e7e7e7e;

  Future<void> start() async {
    _server = FakeMongo(_answer);
    await _server.start();
  }

  Future<void> stop() => _server.stop();

  List<int>? _answer(FakePeer peer, FakeCommand command) {
    if (greets && command.name == 'hello') {
      if (_first == null && _runOf(command) == '$_runs') _first = peer;
      return null;
    }
    // a late command of the last run can come too
    if (greets && !identical(_first, peer)) {
      peer.close();
      return const <int>[];
    }
    // the good answer to `hello` is a step too
    int step = peer.step++ - (greets ? 1 : 0);
    bool isLast = step >= _answers.length;
    if (!isLast) {
      Uint8List bytes = Uint8List.fromList(_answers[step]);
      if (bytes.length >= 12) {
        ByteData data = ByteData.sublistView(bytes);
        if (data.getInt32(8, Endian.little) == _rightId) {
          data.setInt32(8, command.id, Endian.little);
        }
        // the client waits for more, which never comes
        isLast = data.getInt32(0, Endian.little) != bytes.length;
      } else {
        isLast = true;
      }
      unawaited(_send(peer.socket, bytes, isLast));
    } else {
      peer.close();
    }
    return const <int>[];
  }

  Future<void> _send(Socket socket, Uint8List bytes, bool thenClose) async {
    try {
      for (int at = 0; at < bytes.length; at += _piece) {
        int end = min(at + _piece, bytes.length);
        socket.add(Uint8List.sublistView(bytes, at, end));
        if (end < bytes.length) await socket.flush();
      }
      if (thenClose) await socket.close();
    } on Object {
      // the client left
    }
  }

  // ---- inputs ----

  static Uint8List seed(int kind, List<String> answers) {
    BytesBuilder out = BytesBuilder()
      ..addByte(6)
      ..addByte(kind);
    for (String json in answers) {
      Uint8List bytes = FakeMongo.reply(
        _rightId,
        BsonDocument.fromExtendedJson(json),
      );
      out
        ..addByte(bytes.length & 255)
        ..addByte(bytes.length >> 8)
        ..add(bytes);
    }
    return out.takeBytes();
  }

  /// What the command of [input] gives: with the answers all at once, which
  /// must be the same as in pieces.
  Future<String> check(Uint8List input) async {
    if (input.length < 2) return '';
    _answers = <Uint8List>[];
    for (int at = 2; at + 2 <= input.length;) {
      int from = at + 2;
      at = min(from + input[at] + (input[at + 1] << 8), input.length);
      _answers.add(Uint8List.sublistView(input, from, at));
    }
    _piece = input.length;
    String whole = await _run(input[1]);
    // not too many pieces, so a long input does not take long
    _piece = max(input[0] % 64 + 1, input.length ~/ 64);
    String parts = await _run(input[1]);
    if (whole != parts) {
      throw StateError(
        'all at once and in pieces give other results:\n$whole\n$parts',
      );
    }
    return whole;
  }

  /// The kinds of commands.
  static const int find = 0;
  static const int insert = 1;
  static const int findAndModify = 2;
  static const int command = 3;
  static const int stream = 4;
  static const int distinct = 5;
  static const int bulk = 6;
  static const int collections = 7;

  Future<String> _run(int kind) async {
    _first = null;
    MongoClient client = MongoClient.open(
      'mongodb://${greets ? '' : 'u:${FakePeer.password}@'}'
      '127.0.0.1:${_server.port}/'
      // a pool of its own: one of the last run can still close a cursor
      // and no retry: the answers are for one connection
      '?maxPoolSize=1&retryReads=false&retryWrites=false&appName=${++_runs}',
    );
    MongoDatabase db = client.database('a');
    MongoCollection<BsonDocument> rows = db.collection('b');
    BsonDocument one = BsonDocument()..setInt('_id', 1);
    StringBuffer got = StringBuffer();
    try {
      switch (kind % 8) {
        case find:
          got.write(await rows.find(one).toList());
        case insert:
          MongoInsertManyResult result = await rows.insertMany(<BsonDocument>[
            one,
            one,
            one,
          ], ordered: false);
          got.write(result.insertedIds);
        case findAndModify:
          got.write(await rows.findOneAndDelete(one));
        case command:
          got.write(await db.runCommand(BsonDocument()..setInt('ping', 1)));
        case stream:
          await for (BsonDocument row in rows.find(one)) {
            got.write(row);
          }
        case distinct:
          got.write(await rows.distinct('a', one));
        case bulk:
          MongoBulkResult result = await rows.bulkWrite(
            <MongoWrite<BsonDocument>>[
              ReplaceOne<BsonDocument>(one, one, upsert: true),
              DeleteOne<BsonDocument>(one),
            ],
          );
          got.write('${result.upserts.length} ${result.deletedCount}');
        case collections:
          got.write((await db.listCollections()).length);
      }
    } on BsonException {
      // bad data of the server must come as an error of the answer
      rethrow;
    } on MongoConnectionException {
      // which one it is can depend on the pieces: the bad bytes come before or
      // after the next command went out
      got.write('the connection broke');
    } on MongoException catch (e) {
      // every other type of error is a failure of the target
      got.write('$e');
    } finally {
      client.close();
    }
    return '$got';
  }

  /// Words that a change can insert.
  static const List<String> words = <String>[
    '\x10ok\x00\x01\x00\x00\x00',
    '\x01ok\x00\x00\x00\x00\x00\x00\x00\xf0\x3f',
    '\x02errmsg\x00\x02\x00\x00\x00x\x00',
    '\x10code\x00\x0b\x00\x00\x00',
    '\x04writeErrors\x00\x05\x00\x00\x00\x00',
    '\x03cursor\x00\x05\x00\x00\x00\x00',
    '\x04nextBatch\x00\x05\x00\x00\x00\x00',
    '\x12id\x00\x05\x00\x00\x00\x00\x00\x00\x00',
    '\x02ns\x00\x04\x00\x00\x00a.b\x00',
    '\x08done\x00\x01',
    '\xdd\x07\x00\x00',
    '\xff\xff\xff\xff',
    '\xff\xff\xff\x7f',
    '\x00\x00\x00\x00',
    '\x05\x00\x00\x00\x00',
  ];
}
