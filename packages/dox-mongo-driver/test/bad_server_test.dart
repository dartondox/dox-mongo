import 'dart:async';
import 'dart:typed_data';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:test/test.dart';

import 'fake_server.dart';
import 'mongo_server.dart' show until;

typedef Answer = List<int>? Function(FakePeer peer, FakeCommand command);

/// The longest time that a command can take here.
const Duration limit = Duration(seconds: 5);

/// Runs [body] with a server that gives [answer].
Future<T> withServer<T>(
  Answer answer,
  Future<T> Function(FakeMongo server, MongoCollection<BsonDocument> rows)
  body, {
  String user = '',
  String options = '',
  Duration timeout = const Duration(seconds: 20),
  Answer? monitor,
}) async {
  FakeMongo server = FakeMongo(answer, answerMonitor: monitor);
  await server.start();
  MongoClient client = MongoClient.open(
    'mongodb://$user${user.isEmpty ? '' : '@'}127.0.0.1:${server.port}/'
    // a retry would hide the error
    '?maxPoolSize=1&retryReads=false&retryWrites=false$options',
    requestTimeout: timeout,
  );
  try {
    return await body(
      server,
      client.database('a').collection('b'),
    ).timeout(limit);
  } finally {
    client.close();
    await server.stop();
  }
}

/// The rows, or the error, of one find. Any other error than a
/// [MongoException] goes on, and a [BsonException] too: bad data of the server
/// must come as an error of the answer.
Future<String> find(MongoCollection<BsonDocument> rows) async {
  try {
    return '${await rows.find(BsonDocument()).toList()}';
  } on BsonException {
    rethrow;
  } on MongoException catch (e) {
    return '$e';
  }
}

/// A find on a server that gives [answer] to it.
Future<String> findWith(
  List<int> Function(int id) answer, {
  bool thenClose = false,
}) => withServer((FakePeer peer, FakeCommand command) {
  if (command.name != 'find') return null;
  peer.socket.add(answer(command.id));
  if (thenClose) unawaited(peer.socket.close());
  return const <int>[];
}, (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows));

const String oneRow = '[{"a":"hello"}]';
const String user = 'u:${FakePeer.password}';

void main() {
  BsonDocument good = FakeMongo.batch(<BsonDocument>[
    BsonDocument()..setString('a', 'hello'),
  ]);

  group('an answer', () {
    test('that is good, also in parts', () async {
      expect(await findWith((int id) => FakeMongo.reply(id, good)), oneRow);
      String parts = await withServer((FakePeer peer, FakeCommand command) {
        if (command.name != 'find') return null;
        unawaited(_drip(peer, FakeMongo.reply(command.id, good)));
        return const <int>[];
      }, (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows));
      expect(parts, oneRow);
    });

    test('with a checksum', () async {
      String text = await findWith(
        (int id) => FakeMongo.message(id, <int>[
          0,
          ...good.toBytes(),
          ...<int>[1, 2, 3, 4],
        ], flags: 1),
      );
      expect(text, oneRow);
    });

    test('cut off at each byte', () async {
      int length = FakeMongo.reply(0, good).length;
      for (int i = 0; i < length; i++) {
        String text = await findWith(
          (int id) => Uint8List.sublistView(FakeMongo.reply(id, good), 0, i),
          thenClose: true,
        );
        expect(text, startsWith('MongoConnectionException'), reason: '$i');
      }
    });

    test('with a wrong length', () async {
      for (int length in <int>[
        ...<int>[0, 1, 19, 25, -1, -0x80000000],
        ...<int>[48000001, 0x7fffffff],
      ]) {
        String text = await findWith(
          (int id) => FakeMongo.message(id, <int>[
            0,
            ...good.toBytes(),
          ], length: length),
        );
        expect(text, contains('bad message'), reason: '$length');
      }
    });

    test('with a wrong head or section', () async {
      List<int> body = <int>[0, ...good.toBytes()];
      List<int> tooLong = <int>[0, ...good.toBytes(), 0];
      for (List<int> Function(int id) bad in <List<int> Function(int id)>[
        (int id) => FakeMongo.message(id + 1, body),
        (int id) => FakeMongo.message(0, body),
        (int id) => FakeMongo.message(id, body, opCode: 1),
        (int id) => FakeMongo.message(id, body, flags: 2),
        (int id) => FakeMongo.message(id, body, flags: 4),
        // the checksum is not there
        (int id) => FakeMongo.message(id, body, flags: 1),
        (int id) => FakeMongo.message(id, <int>[1, ...body.skip(1)]),
        (int id) => FakeMongo.message(id, tooLong),
        (int id) => FakeMongo.message(id, <int>[0, 9, 0, 0, 0, 0]),
      ]) {
        expect(
          await findWith(bad),
          startsWith('MongoConnectionException: dox_mongo_driver: bad message'),
        );
      }
    });

    test('with no "ok", or fields of a wrong type', () async {
      for (String json in <String>[
        '{}',
        '{"cursor":{"firstBatch":[],"id":0,"ns":"a.b"}}',
        '{"ok":"yes"}',
        '{"ok":1}',
        '{"ok":1,"cursor":5}',
        '{"ok":1,"cursor":{}}',
        '{"ok":1,"cursor":{"id":0,"ns":"a.b"}}',
        '{"ok":1,"cursor":{"firstBatch":[1],"id":0,"ns":"a.b"}}',
        '{"ok":1,"cursor":{"firstBatch":{},"id":0,"ns":"a.b"}}',
        '{"ok":1,"cursor":{"firstBatch":[],"id":"x","ns":"a.b"}}',
        '{"ok":1,"cursor":{"firstBatch":[],"id":5,"ns":"ab"}}',
        '{"ok":1,"cursor":{"firstBatch":[],"id":5}}',
        '{"ok":0}',
        '{"ok":0,"errmsg":5}',
        '{"ok":0,"errmsg":"no","code":"x"}',
        '{"ok":0,"errmsg":"no","errorLabels":[1]}',
      ]) {
        String text = await findWith(
          (int id) => FakeMongo.reply(id, BsonDocument.fromExtendedJson(json)),
        );
        expect(text, contains('Exception: '), reason: json);
      }
    });

    test('with too many levels', () async {
      List<int> deep = <int>[5, 0, 0, 0, 0];
      for (int i = 0; i < 5000; i++) {
        int length = deep.length + 8;
        deep = <int>[
          ...<int>[length & 255, length >> 8, 0, 0, 3, 97, 0],
          ...deep,
          0,
        ];
      }
      for (String name in <String>['ok', 'x']) {
        String text = await findWith(
          (int id) => FakeMongo.message(id, <int>[0, ..._document(name, deep)]),
        );
        expect(text, contains('Exception: '));
      }
    });

    test('with wrong bytes at any place', () async {
      Damage damage = Damage(1);
      FakeMongo server = FakeMongo(
        (FakePeer peer, FakeCommand command) => command.name == 'find'
            ? damage.hurt(FakeMongo.reply(command.id, good))
            : null,
      );
      await server.start();
      for (int i = 0; i < 1500; i++) {
        // a new one: after an error, a client waits for the next check
        MongoClient client = MongoClient.open(
          'mongodb://127.0.0.1:${server.port}/?retryReads=false&appName=$i',
          // a wrong length can wait for more
          requestTimeout: const Duration(milliseconds: 20),
        );
        await find(client.database('a').collection('b'));
        client.close();
      }
      await server.stop();
    });

    test('that comes two times', () async {
      await withServer(
        (FakePeer peer, FakeCommand command) {
          if (command.name != 'find') return null;
          List<int> once = FakeMongo.reply(command.id, good);
          return <int>[...once, ...once];
        },
        (FakeMongo server, MongoCollection<BsonDocument> rows) async {
          expect(await find(rows), oneRow);
          expect(await find(rows), oneRow);
          expect(server.connections, 2);
        },
      );
    });

    test('that never comes', () async {
      String text = await withServer(
        (FakePeer _, FakeCommand command) =>
            command.name == 'find' ? const <int>[] : null,
        (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows),
        timeout: const Duration(milliseconds: 200),
      );
      expect(text, startsWith('MongoTimeoutException'));
    });
  });

  group('a cursor', () {
    test('with many empty batches that the server waits for', () async {
      int asked = 0;
      String text = await withServer((FakePeer peer, FakeCommand command) {
        bool isNext = command.name == 'getMore';
        if (!isNext && command.name != 'find') return null;
        int cursor = ++asked < 150 ? 5 : 0;
        Timer(const Duration(milliseconds: 12), () {
          peer.socket.add(
            FakeMongo.reply(
              command.id,
              FakeMongo.batch(<BsonDocument>[], cursor: cursor, isNext: isNext),
            ),
          );
        });
        return const <int>[];
      }, (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows));
      expect(text, '[]');
      expect(asked, 150);
    });

    test('that gives no rows and has no end', () async {
      int asked = 0;
      String text = await withServer((FakePeer _, FakeCommand command) {
        bool isNext = command.name == 'getMore';
        if (!isNext && command.name != 'find') return null;
        asked++;
        return FakeMongo.reply(
          command.id,
          FakeMongo.batch(<BsonDocument>[], cursor: 5, isNext: isNext),
        );
      }, (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows));
      expect(text, contains('has no end'));
      expect(asked, lessThan(200));
    });

    test('whose connection breaks', () async {
      List<BsonDocument> got = <BsonDocument>[];
      await withServer(
        (FakePeer peer, FakeCommand command) {
          if (command.name == 'getMore') peer.close();
          return command.name == 'find'
              ? FakeMongo.reply(
                  command.id,
                  FakeMongo.batch(<BsonDocument>[BsonDocument()], cursor: 5),
                )
              : null;
        },
        (FakeMongo _, MongoCollection<BsonDocument> rows) => expectLater(
          rows.find(BsonDocument()).forEach(got.add),
          throwsA(isA<MongoConnectionException>()),
        ),
      );
      expect(got, hasLength(1));
    });
  });

  group('a write', () {
    test('with an answer that makes no sense', () async {
      for (String json in <String>[
        '{"ok":1,"n":"x"}',
        '{"ok":1,"n":0,"writeErrors":5}',
        '{"ok":1,"n":0,"writeErrors":[{}]}',
        '{"ok":1,"n":0,"writeErrors":[{"index":9,"code":1,"errmsg":"x"}]}',
        '{"ok":1,"n":0,"writeErrors":[{"index":-1,"code":1,"errmsg":"x"}]}',
        '{"ok":1,"n":0,"upserted":[{"index":7,"_id":1}]}',
      ]) {
        await withServer(
          (FakePeer _, FakeCommand command) => command.name == 'insert'
              ? FakeMongo.reply(command.id, BsonDocument.fromExtendedJson(json))
              : null,
          (FakeMongo _, MongoCollection<BsonDocument> rows) => expectLater(
            rows.insertMany(<BsonDocument>[BsonDocument()]),
            throwsA(isA<MongoException>()),
            reason: json,
          ),
        );
      }
    });
  });

  group('writes in more than one command, where a later one fails', () {
    /// A server that takes 2 writes in a command. [answer]: to the command
    /// number 2.
    Future<void> check(
      Answer answer,
      Future<void> Function(MongoCollection<BsonDocument> rows) body, {
      Duration timeout = const Duration(seconds: 20),
    }) {
      int commands = 0;
      return withServer(
        (FakePeer peer, FakeCommand command) {
          if (command.name == 'hello') {
            String hello = FakeMongo.hello.replaceFirst('100000', '2');
            return FakeMongo.reply(
              command.id,
              BsonDocument.fromExtendedJson('{$hello}'),
            );
          }
          if (command.name == 'ping') return null;
          return ++commands == 2
              ? answer(peer, command)
              : FakeMongo.reply(
                  command.id,
                  BsonDocument.fromExtendedJson(
                    commands == 1
                        ? '{"n":1,"writeErrors":'
                              '[{"index":1,"code":11000,"errmsg":"dup"}],"ok":1}'
                        : '{"n":2,"ok":1}',
                  ),
                );
        },
        (FakeMongo _, MongoCollection<BsonDocument> rows) async {
          // the limits are known then
          await rows.estimatedDocumentCount().then<void>(
            (_) {},
            onError: (Object _) {},
          );
          commands = 0;
          await body(rows);
        },
        timeout: timeout,
      );
    }

    List<BsonDocument> documents(int count) => <BsonDocument>[
      for (int i = 0; i < count; i++) BsonDocument()..setInt('_id', i),
    ];

    Matcher ends<E>() => throwsA(
      isA<MongoBulkException>()
          .having((MongoBulkException e) => e.cause, 'cause', isA<E>())
          .having(
            (MongoBulkException e) => e.result.insertedIds,
            'insertedIds',
            <BsonValue>[BsonInt32(0)],
          )
          .having((MongoBulkException e) => e.errors.single.index, 'index', 1),
    );

    test('by the server, or with its connection', () async {
      await check(
        (FakePeer _, FakeCommand command) => FakeMongo.reply(
          command.id,
          BsonDocument.fromExtendedJson('{"ok":0,"errmsg":"no","code":5}'),
        ),
        (MongoCollection<BsonDocument> rows) => expectLater(
          rows.insertMany(documents(5), ordered: false),
          ends<MongoServerException>(),
        ),
      );
      await check(
        (FakePeer peer, FakeCommand _) {
          peer.close();
          return const <int>[];
        },
        (MongoCollection<BsonDocument> rows) => expectLater(
          rows.insertMany(documents(5), ordered: false),
          ends<MongoConnectionException>(),
        ),
      );
    });

    test('by a timeout or a cancel', () async {
      await check(
        (FakePeer _, FakeCommand _) => const <int>[],
        (MongoCollection<BsonDocument> rows) => expectLater(
          rows.insertMany(documents(5), ordered: false),
          ends<MongoTimeoutException>(),
        ),
        timeout: const Duration(milliseconds: 300),
      );
      MongoCancelToken token = MongoCancelToken();
      await check(
        (FakePeer _, FakeCommand _) {
          token.cancel();
          return const <int>[];
        },
        (MongoCollection<BsonDocument> rows) => expectLater(
          rows.insertMany(documents(5), ordered: false, cancelToken: token),
          ends<MongoCancelledException>(),
        ),
      );
    });

    test('before it goes out', () async {
      await check(
        (FakePeer _, FakeCommand _) => null,
        (MongoCollection<BsonDocument> rows) => expectLater(
          rows.bulkWrite(<MongoWrite<BsonDocument>>[
            for (BsonDocument document in documents(2))
              InsertOne<BsonDocument>(document),
            // not an update
            UpdateOne<BsonDocument>(BsonDocument(), documents(1).single),
          ], ordered: false),
          ends<ArgumentError>(),
        ),
      );
    });

    test('the first one gives its own error', () async {
      await check(
        (FakePeer _, FakeCommand _) => null,
        (MongoCollection<BsonDocument> rows) => expectLater(
          rows.bulkWrite(<MongoWrite<BsonDocument>>[
            UpdateOne<BsonDocument>(BsonDocument(), documents(1).single),
          ]),
          throwsArgumentError,
        ),
      );
    });

    test('the app can clear its list after the call', () async {
      await check((FakePeer _, FakeCommand command) => null, (
        MongoCollection<BsonDocument> rows,
      ) async {
        List<MongoWrite<BsonDocument>> writes = <MongoWrite<BsonDocument>>[
          for (BsonDocument document in documents(6))
            InsertOne<BsonDocument>(document),
        ];
        Future<MongoBulkResult> work = rows.bulkWrite(writes, ordered: false);
        writes.clear();
        // 1 of the first 2 is a duplicate
        await expectLater(
          work,
          throwsA(
            isA<MongoWriteException>().having(
              (MongoWriteException e) => e.result.insertedCount,
              'insertedCount',
              5,
            ),
          ),
        );
      });
    });
  });

  test('close gives the pool back when the next rows never come', () async {
    FakeMongo server = FakeMongo(
      (FakePeer _, FakeCommand command) => switch (command.name) {
        'find' => FakeMongo.reply(
          command.id,
          FakeMongo.batch(<BsonDocument>[BsonDocument()], cursor: 5),
        ),
        'getMore' => const <int>[],
        _ => null,
      },
    );
    await server.start();
    String url = 'mongodb://127.0.0.1:${server.port}/';
    MongoClient client = MongoClient.open(
      url,
      requestTimeout: const Duration(seconds: 7),
    );
    Future<Object?> work = expectLater(
      client.database('a').collection('b').find(BsonDocument()).toList(),
      throwsA(isA<MongoTimeoutException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    client.close();
    expect(server.open, greaterThan(0));
    await work;
    await until(() async => server.open == 0);
    await server.stop();
  });

  test('a killCursors with no answer ends after 5 s', () async {
    Completer<void> asked = Completer<void>();
    Completer<void> ended = Completer<void>();
    await withServer(
      (FakePeer peer, FakeCommand command) {
        if (command.name == 'find') {
          return FakeMongo.reply(
            command.id,
            FakeMongo.batch(<BsonDocument>[BsonDocument()], cursor: 5),
          );
        }
        if (command.name != 'killCursors') return null;
        asked.complete();
        peer.socket.done.whenComplete(ended.complete).ignore();
        return const <int>[];
      },
      (FakeMongo _, MongoCollection<BsonDocument> rows) async {
        await rows.find(BsonDocument()).first;
        await asked.future;
      },
    );
    // the client is closed, and its connection must end too
    await ended.future.timeout(const Duration(seconds: 7));
  });

  test('a killCursors waits for a connection as long as it must', () async {
    Completer<void> asked = Completer<void>();
    FakeMongo server = FakeMongo((FakePeer peer, FakeCommand command) {
      switch (command.name) {
        case 'find':
          return FakeMongo.reply(
            command.id,
            FakeMongo.batch(<BsonDocument>[BsonDocument()], cursor: 5),
          );
        case 'ping':
          Timer(const Duration(seconds: 7), () {
            peer.socket.add(
              FakeMongo.reply(command.id, BsonDocument()..setInt('ok', 1)),
            );
          });
          return const <int>[];
        case 'killCursors':
          asked.complete();
      }
      return null;
    });
    await server.start();
    MongoClient client = MongoClient.open(
      'mongodb://127.0.0.1:${server.port}/?maxPoolSize=1',
    );
    MongoDatabase database = client.database('a');
    StreamIterator<BsonDocument> rows = StreamIterator<BsonDocument>(
      database.collection('b').find(BsonDocument()),
    );
    expect(await rows.moveNext(), isTrue);
    Future<BsonDocument> slow = database.runCommand(
      BsonDocument()..setInt('ping', 1),
    );
    await rows.cancel();
    await slow;
    await asked.future.timeout(const Duration(seconds: 2));
    client.close();
    await server.stop();
  });

  test('a user with no password', () async {
    String text = await withServer(
      (FakePeer _, FakeCommand _) => null,
      (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows),
      user: 'bob',
    );
    expect(text, startsWith('MongoException: the login failed'));
  });

  group('the first answer', () {
    Future<String> hello(List<int>? Function(FakePeer peer, int id) answer) =>
        withServer(
          (FakePeer peer, FakeCommand command) =>
              command.name == 'hello' ? answer(peer, command.id) : null,
          (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows),
        );

    Future<String> helloJson(String json) => hello(
      (FakePeer _, int id) =>
          FakeMongo.reply(id, BsonDocument.fromExtendedJson(json)),
    );

    test('of a server that is too old, or a mongos', () async {
      expect(await helloJson('{"ok":1}'), contains('too old'));
      expect(
        await helloJson('{"maxWireVersion":20,"ok":1}'),
        contains('MongoDB 7.0 or newer'),
      );
      expect(
        await helloJson('{"ok":0,"errmsg":"no such command","code":59}'),
        contains('too old'),
      );
      expect(
        await helloJson('{"msg":"isdbgrid",${FakeMongo.hello}}'),
        contains('mongos'),
      );
    });

    test('with limits that make no sense', () async {
      expect(
        await helloJson('{"maxWireVersion":25,"ok":1}'),
        contains('maxBsonObjectSize'),
      );
      expect(
        await helloJson('{"maxWireVersion":25,"maxBsonObjectSize":0,"ok":1}'),
        contains('maxBsonObjectSize'),
      );
    });

    test('cut off at each byte', () async {
      BsonDocument document = BsonDocument.fromExtendedJson(
        '{${FakeMongo.hello}}',
      );
      int length = FakeMongo.reply(0, document).length;
      for (int i = 0; i < length; i++) {
        String text = await hello((FakePeer peer, int id) {
          peer.socket.add(
            Uint8List.sublistView(FakeMongo.reply(id, document), 0, i),
          );
          unawaited(peer.socket.close());
          return const <int>[];
        });
        expect(text, startsWith('MongoConnectionException'), reason: '$i');
      }
    });

    test('that never comes', () async {
      String text = await withServer(
        (FakePeer _, FakeCommand _) => const <int>[],
        (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows),
        options: '&connectTimeoutMS=200',
      );
      expect(text, contains('connection timed out'));
    });
  });

  group('a login', () {
    Future<String> login(Answer answer, [String user = user]) => withServer(
      answer,
      (FakeMongo _, MongoCollection<BsonDocument> rows) => find(rows),
      user: user,
    );

    test('that is good, with and without the login in hello', () async {
      expect(await login((FakePeer _, FakeCommand _) => null), oneRow);
      expect(
        await login(
          (FakePeer _, FakeCommand command) => command.name == 'hello'
              ? FakeMongo.reply(
                  command.id,
                  BsonDocument.fromExtendedJson('{${FakeMongo.hello}}'),
                )
              : null,
        ),
        oneRow,
      );
    });

    test('to a server that does not know the password', () async {
      expect(
        await login((FakePeer _, FakeCommand _) => null, 'u:other'),
        allOf(startsWith('MongoException'), isNot(contains('other'))),
      );
    });

    test('with one empty step at the end', () async {
      int steps = 0;
      String text = await login((FakePeer peer, FakeCommand command) {
        if (command.name != 'saslContinue') return null;
        return steps++ == 0
            ? FakeMongo.reply(
                command.id,
                peer.prove(command.document, isDone: false),
              )
            : FakeMongo.reply(
                command.id,
                BsonDocument.fromExtendedJson(
                  '{"conversationId":1,"done":true,"ok":1}',
                ),
              );
      });
      expect(text, oneRow);
    });

    test('that the server says is done before its proof', () async {
      List<String> names = <String>[];
      Future<String> early(String password) =>
          login((FakePeer peer, FakeCommand command) {
            names.add(command.name);
            if (command.name != 'hello') return null;
            BsonDocument answer = peer.usual(command);
            answer.getDocument('speculativeAuthenticate').setBool('done', true);
            return FakeMongo.reply(command.id, answer);
          }, 'u:$password');
      expect(await early(FakePeer.password), oneRow);
      expect(names, <String>['hello', 'saslContinue', 'find']);
      expect(await early('other'), contains('does not know the password'));
      expect(names.last, 'saslContinue');
    });

    test('with no end', () async {
      bool isProved = false;
      String text = await login((FakePeer peer, FakeCommand command) {
        if (command.name != 'saslContinue') return null;
        if (!isProved) {
          isProved = true;
          return FakeMongo.reply(
            command.id,
            peer.prove(command.document, isDone: false),
          );
        }
        return FakeMongo.reply(
          command.id,
          BsonDocument.fromExtendedJson(
            '{"conversationId":1,"done":false,"ok":1}',
          ),
        );
      });
      expect(text, contains('the login failed: it has no end'));
    });

    test('with an answer that makes no sense', () async {
      for (String json in <String>[
        '{"ok":1}',
        '{"conversationId":1,"ok":1}',
        '{"conversationId":1,"done":true,"payload":"x","ok":1}',
        r'{"conversationId":1,"done":true,"payload":{"$binary":{"base64":"","subType":"00"}},"ok":1}',
        '{"ok":0,"errmsg":"Authentication failed.","code":18}',
      ]) {
        String text = await login(
          (FakePeer _, FakeCommand command) => command.name == 'saslContinue'
              ? FakeMongo.reply(command.id, BsonDocument.fromExtendedJson(json))
              : null,
        );
        expect(text, contains('the login failed'), reason: json);
      }
    });

    test('where the server closes at each step', () async {
      for (int step = 0; step < 3; step++) {
        String text = await login((FakePeer peer, FakeCommand _) {
          if (peer.step == step) peer.close();
          return null;
        });
        expect(text, startsWith('MongoConnectionException'), reason: '$step');
      }
    });
  });
}

Future<void> _drip(FakePeer peer, Uint8List bytes) async {
  for (int i = 0; i < bytes.length; i++) {
    peer.socket.add(Uint8List.sublistView(bytes, i, i + 1));
    await peer.socket.flush();
    if (i % 16 == 0) await Future<void>.delayed(Duration.zero);
  }
}

/// A document with the document [value] in the field [name].
List<int> _document(String name, List<int> value) {
  List<int> fields = <int>[3, ...name.codeUnits, 0, ...value];
  int length = fields.length + 5;
  return <int>[length & 255, length >> 8 & 255, 0, 0, ...fields, 0];
}
