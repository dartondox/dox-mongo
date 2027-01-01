import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:dox_mongo_driver/src/engine/handshake.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'workout.dart';

void main() {
  late MongoTestServer server;
  late MongoClient client;
  late MongoDatabase admin;
  late MongoDatabase db;
  Doc all = Doc('{}');

  setUpAll(() async {
    server = await MongoTestServer.start();
    client = MongoClient.open(server.url());
    admin = client.database('admin');
    db = client.database('engine');
    await db.runCommand(Doc('{"dropDatabase":1}'));
  });

  tearDownAll(() => client.close());

  Future<BsonDocument> ping(
    String url, [
    Duration timeout = const Duration(seconds: 20),
  ]) async {
    MongoClient one = MongoClient.open(url, requestTimeout: timeout);
    try {
      return await one.database('admin').runCommand(Doc('{"ping":1}'));
    } finally {
      one.close();
    }
  }

  /// The operations and the idle connections of the clients named [appName],
  /// without the ones that ask how the server is.
  Future<List<BsonDocument>> connections(String appName) =>
      admin.aggregate(<BsonWritable>[
        Doc(r'{"$currentOp":{"allUsers":true,"idleConnections":true}}'),
        BsonDocument()..setDocument(
          r'$match',
          Doc(r'{"command.hello":{"$exists":false}}')
            ..setString('appName', appName),
        ),
      ]).toList();

  /// Lets the next [times] commands [name] of the clients named [appName] fail.
  Future<void> failNext(String name, String appName, String data) =>
      admin.runCommand(
        Doc(
          '{"configureFailPoint":"failCommand","mode":{"times":1},'
          '"data":{"failCommands":["$name"],"appName":"$appName",$data}}',
        ),
      );

  Matcher fails<E extends MongoException>(Object text) =>
      throwsA(isA<E>().having((E e) => '$e', 'text', text));

  group('isolates', () {
    test('this one', () async {
      // it closes this one
      MongoClient own = MongoClient.open(server.url());
      expect(own.handle, client.handle);
      expect(await Workout.tryRun(own.handle, 'here'), Workout.good);
    });

    test('five of one group at the same time', () async {
      // not in the closure: it would take the whole test along
      List<Future<String>> runs = <Future<String>>[
        for (int i = 0; i < 5; i++) _spawn(client.handle, 'group$i'),
      ];
      expect(await Future.wait(runs), everyElement(Workout.good));
    });

    test('two other isolate groups at the same time', () async {
      List<Future<String>> runs = <Future<String>>[
        for (int i = 0; i < 2; i++) _spawnUri(client.handle, 'other$i'),
      ];
      expect(await Future.wait(runs), everyElement(Workout.good));
    });
  });

  test(
    'maxPoolSize is the limit of all isolates, seen on the server',
    () async {
      MongoClient few = MongoClient.open(
        server.url('maxPoolSize=3&appName=few'),
      );
      bool isDone = false;
      int most = 0;
      Future<List<String>> work = Future.wait(<Future<String>>[
        for (int i = 0; i < 4; i++) _spawn(few.handle, 'few$i'),
        _spawnUri(few.handle, 'few_other'),
      ]).whenComplete(() => isDone = true);
      while (!isDone) {
        int now = (await connections('few')).length;
        if (now > most) most = now;
      }
      expect(await work, everyElement(Workout.good));
      expect(most, 3);
      few.close();
      await until(() async => (await connections('few')).isEmpty);
    },
  );

  test('a command for each connection at the same time', () async {
    MongoClient slow = MongoClient.open(server.url('appName=slow'));
    Stopwatch time = Stopwatch()..start();
    await Future.wait(<Future<BsonDocument>>[
      for (int i = 0; i < 8; i++)
        slow
            .database('admin')
            .runCommand(Doc('{"sleep":1,"millis":500,"lock":"none"}')),
    ]);
    expect(time.elapsedMilliseconds, lessThan(3000));
    slow.close();
  });

  group('login', () {
    setUpAll(() async {
      for (String user in <String>['old', 'new']) {
        await admin
            .runCommand(Doc('{"dropUser":"$user"}'))
            .then<void>((_) {}, onError: (Object _) {});
      }
      await admin.runCommand(
        Doc(
          '{"createUser":"old","pwd":"secret","roles":[],'
          '"mechanisms":["SCRAM-SHA-1"]}',
        ),
      );
    });

    test('a wrong password, and a user that is not there', () async {
      for (String user in <String>[MongoTestServer.user, 'nobody']) {
        await expectLater(
          ping('mongodb://$user:wr0ng@localhost:${server.port}/admin'),
          throwsA(
            isA<MongoServerException>()
                .having((MongoServerException e) => e.code, 'code', 18)
                .having(
                  (MongoServerException e) => '$e',
                  'text',
                  allOf(contains('the login failed'), isNot(contains('wr0ng'))),
                ),
          ),
        );
      }
    });

    test('a user with an old kind of password', () async {
      await expectLater(
        ping('mongodb://old:secret@localhost:${server.port}/admin'),
        fails<MongoException>(contains('no SCRAM-SHA-256 password')),
      );
    });

    test('no login, where one is needed', () async {
      MongoClient nobody = MongoClient.open(
        'mongodb://localhost:${server.port}',
      );
      await expectLater(
        nobody.database('engine').collection('a').findOne(all),
        throwsA(
          isA<MongoServerException>().having(
            (MongoServerException e) => e.code,
            'code',
            13,
          ),
        ),
      );
      nobody.close();
    });
  });

  group('TLS', () {
    test('with the authority of the server', () async {
      await ping(server.url('tls=true&tlsCAFile=${server.caFile}'));
    });

    test('an authority or a name that is wrong', () async {
      for (String url in <String>[
        server.url('tls=true'),
        server.url('tls=true&tlsCAFile=${server.otherCaFile}'),
        server.url('tls=true&tlsCAFile=${server.caFile}', '127.0.0.1'),
      ]) {
        await expectLater(
          ping(url),
          fails<MongoConnectionException>(contains('TLS to')),
        );
      }
    });

    test('with no check of the name, or none at all', () async {
      await ping(
        server.url(
          'tls=true&tlsCAFile=${server.caFile}&tlsAllowInvalidHostnames=true',
          '127.0.0.1',
        ),
      );
      await ping(server.url('tls=true&tlsInsecure=true', '127.0.0.1'));
    });

    test('a tlsCAFile that is not there', () {
      expect(
        () => MongoClient.open(server.url('tls=true&tlsCAFile=/nothing.pem')),
        fails<MongoConnectionException>(contains('/nothing.pem')),
      );
    });
  });

  test('a Unix socket', () async {
    Directory folder = Directory.systemTemp.createTempSync('dox');
    String path = '${folder.path}/mongodb.sock';
    Proxy proxy = await Proxy.start(
      InternetAddress(path, type: InternetAddressType.unix),
      server.port,
    );
    await ping(
      'mongodb://${MongoTestServer.user}:'
      '${Uri.encodeComponent(MongoTestServer.password)}@'
      '${Uri.encodeComponent(path)}/?authSource=admin',
    );
    await proxy.stop();
    folder.deleteSync(recursive: true);
  }, testOn: '!windows');

  group('big', () {
    test('documents of 16 MB', () async {
      MongoCollection<BsonDocument> big = db.collection('big');
      // the _id and the heads of the fields have 33 bytes
      for (int over in <int>[0, 1]) {
        BsonDocument document = BsonDocument()
          ..setInt('_id', over)
          ..setString('s', 'x' * (16777216 - 22 + over));
        expect(document.toBytes().length, 16777216 + over);
        if (over == 1) {
          await expectLater(
            big.insertOne(document),
            throwsA(isA<MongoException>()),
          );
        } else {
          await big.insertOne(document);
          BsonDocument? back = await big.findOne(Doc('{"_id":0}'));
          expect(back!.getString('s') == document.getString('s'), isTrue);
        }
      }
      // the connection is still good
      expect(await big.countDocuments(all), 1);
      await big.drop();
    });

    test('more writes than one message can have', () async {
      MongoCollection<BsonDocument> many = db.collection('many');
      String text = 'x' * 2000000;
      MongoInsertManyResult result = await many.insertMany(<BsonDocument>[
        for (int i = 0; i < 30; i++)
          BsonDocument()
            ..setInt('_id', i)
            ..setString('s', text),
      ]);
      expect(result.insertedCount, 30);
      expect(await many.countDocuments(all), 30);
      await many.drop();
      // 100000 is the limit of the server
      result = await many
          .insertMany(<BsonDocument>[
            for (int i = 0; i < 100002; i++) BsonDocument()..setInt('_id', i),
            BsonDocument()..setInt('_id', 5),
          ], ordered: false)
          .catchError((Object error) {
            MongoWriteException e = error as MongoWriteException;
            expect(e.errors.single.index, 100002);
            expect(e.result.insertedIds, hasLength(100002));
            return MongoInsertManyResult(e.result.insertedIds);
          });
      expect(await many.estimatedDocumentCount(), 100002);
      await many.drop();
    });
  });

  group('errors', () {
    test('a validator says why', () async {
      await db.createCollection(
        'checked',
        options: Doc(r'{"validator":{"n":{"$gt":1}}}'),
      );
      await expectLater(
        db.collection('checked').insertOne(Doc('{"n":1}')),
        throwsA(
          isA<MongoWriteException>()
              .having((MongoWriteException e) => e.code, 'code', 121)
              .having(
                (MongoWriteException e) => '${e.errors.single.details}',
                'details',
                contains('failingDocumentId'),
              ),
        ),
      );
    });

    test('a text that the server cut in a character', () async {
      // It cuts the key of a duplicate.
      MongoCollection<BsonDocument> keys = db.collection('keys');
      for (int i = 0; i < 4; i++) {
        BsonDocument long = BsonDocument()
          ..setString('_id', '${'x' * i}${'😀' * 300}');
        await keys.insertOne(long);
        await expectLater(
          keys.insertOne(long),
          throwsA(
            isA<MongoWriteException>().having(
              (MongoWriteException e) => e.isDuplicateKey,
              'isDuplicateKey',
              isTrue,
            ),
          ),
        );
      }
    });

    test('a write concern that was not reached', () async {
      MongoClient one = MongoClient.open(server.url('appName=concern'));
      MongoCollection<BsonDocument> rows = one
          .database('engine')
          .collection('concern');
      await failNext(
        'insert',
        'concern',
        '"writeConcernError":{"code":64,"codeName":"WriteConcernFailed",'
            '"errmsg":"waiting timed out","errInfo":{"wtimeout":true}}',
      );
      try {
        await rows.insertOne(Doc('{"_id":1}'));
        fail('no error');
      } on MongoWriteException catch (e) {
        expect(e.errors, isEmpty);
        expect(e.code, 64);
        expect(e.concernError!.message, 'waiting timed out');
        expect('${e.concernError!.details}', '{"wtimeout":true}');
        expect(e.result.insertedIds, hasLength(1));
      }
      // it is written
      expect(await rows.countDocuments(all), 1);
      one.close();
    });

    test('a write concern of an aggregate and of a findOneAnd...', () async {
      MongoClient one = MongoClient.open(server.url('appName=concern2'));
      MongoCollection<BsonDocument> rows = one
          .database('engine')
          .collection('concern2');
      await rows.insertOne(Doc('{"_id":1,"a":"x"}'));
      const String data =
          '"writeConcernError":{"code":64,"errmsg":"waiting timed out"}';
      Matcher isLate = isA<MongoWriteException>()
          .having((MongoWriteException e) => e.code, 'code', 64)
          .having((MongoWriteException e) => e.errors, 'errors', isEmpty);
      for (String stage in <String>[r'{"$out":"c3"}', r'{"$merge":"c3"}']) {
        await failNext('aggregate', 'concern2', data);
        await expectLater(
          rows.aggregate(<BsonWritable>[Doc(stage)]).toList(),
          throwsA(isLate),
        );
        expect(
          await one.database('engine').collection('c3').countDocuments(all),
          1,
        );
      }
      await failNext('findAndModify', 'concern2', data);
      await expectLater(
        rows.findOneAndDelete(all),
        throwsA(
          allOf(
            isLate,
            isA<MongoWriteException>().having(
              (MongoWriteException e) => '${e.document}',
              'document',
              '{"_id":1,"a":"x"}',
            ),
          ),
        ),
      );
      expect(await rows.countDocuments(all), 0);
      await failNext('findAndModify', 'concern2', data);
      await expectLater(
        rows.findOneAndDelete(all),
        throwsA(
          allOf(
            isLate,
            isA<MongoWriteException>().having(
              (MongoWriteException e) => e.document,
              'document',
              isNull,
            ),
          ),
        ),
      );
      one.close();
    });

    test('w=0 is refused', () async {
      Matcher isRefused = fails<MongoException>(contains('w=0'));
      expect(() => MongoClient.open(server.url('w=0')), isRefused);
      for (String w in <String>['0', r'{"$numberLong":"0"}', '0.0']) {
        Doc options = Doc('{"writeConcern":{"w":$w}}');
        await expectLater(
          db.createCollection('w0', options: options),
          isRefused,
        );
        await expectLater(
          db.runCommand(Doc('{"drop":"w0","writeConcern":{"w":$w}}')),
          isRefused,
        );
      }
      await db.createCollection('w1', options: Doc('{"writeConcern":{"w":1}}'));
      // the connection string has one too
      MongoClient one = MongoClient.open(server.url('w=majority'));
      await one
          .database('engine')
          .createCollection('w2', options: Doc('{"writeConcern":{"w":1}}'));
      one.close();
    });

    test('data that BSON can not have', () async {
      BsonDocument bad = BsonDocument();
      // a name with a zero byte
      await expectLater(
        () async => db
            .collection('a')
            .insertOne(bad..set('a\u0000b', const BsonNull())),
        throwsA(isA<MongoException>()),
      );
      expect(() => ObjectId.parse('x'), throwsA(isA<MongoException>()));
      expect(() => ObjectId.parse('x'), throwsFormatException);
    });

    test('the labels of an error, and a connection that breaks', () async {
      MongoClient one = MongoClient.open(
        server.url('appName=labels&retryReads=false'),
      );
      MongoDatabase database = one.database('engine');
      await failNext(
        'find',
        'labels',
        '"errorCode":189,"errorLabels":["SomeLabel"]',
      );
      await expectLater(
        database.collection('a').findOne(all),
        throwsA(
          isA<MongoServerException>()
              .having((MongoServerException e) => e.code, 'code', 189)
              .having(
                (MongoServerException e) => e.codeName,
                'codeName',
                'PrimarySteppedDown',
              )
              .having((MongoServerException e) => e.labels, 'labels', <String>[
                'SomeLabel',
              ]),
        ),
      );
      await failNext('find', 'labels', '"closeConnection":true');
      await expectLater(
        database.collection('a').findOne(all),
        throwsA(isA<MongoConnectionException>()),
      );
      expect(await database.collection('a').findOne(all), isNull);
      one.close();
    });

    test('a read that breaks goes out again', () async {
      MongoClient one = MongoClient.open(server.url('appName=again'));
      MongoCollection<BsonDocument> rows = one
          .database('engine')
          .collection('a');
      await failNext('find', 'again', '"closeConnection":true');
      expect(await rows.findOne(all), isNull);
      // no retry for a write of a single server: it can not know if it is done
      await failNext('insert', 'again', '"closeConnection":true');
      await expectLater(
        rows.insertOne(Doc('{}')),
        throwsA(isA<MongoConnectionException>()),
      );
      one.close();
    });

    test('a server that is not there', () async {
      ServerSocket none = await ServerSocket.bind('127.0.0.1', 0);
      int port = none.port;
      await none.close();
      await expectLater(
        ping(
          'mongodb://u:hidden@127.0.0.1:$port/?serverSelectionTimeoutMS=700',
        ),
        fails<MongoConnectionException>(
          allOf(contains('127.0.0.1:$port'), isNot(contains('hidden'))),
        ),
      );
    });

    test('a connection string or a timeout that is wrong', () {
      expect(
        () => MongoClient.open('mongodb://u:pass word@h:x/'),
        fails<MongoException>(isNot(contains('pass word'))),
      );
      expect(
        () => MongoClient.open('mongodb://a', requestTimeout: Duration.zero),
        throwsArgumentError,
      );
    });
  });

  group('stop', () {
    // 100 rows with 100 ms each
    Doc slowly = Doc(r'{"$where":"sleep(100) || true"}');

    setUpAll(() async {
      await db.collection('slow').insertMany(<BsonDocument>[
        for (int i = 0; i < 100; i++) BsonDocument()..setInt('n', i),
      ]);
    });

    Future<bool> isQuiet(String appName) async {
      for (BsonDocument one in await connections(appName)) {
        if (one.getBoolOrNull('active') ?? false) return false;
      }
      return true;
    }

    test('a timeout stops a read on the server', () async {
      MongoClient short = MongoClient.open(
        server.url('appName=short&maxPoolSize=1'),
        requestTimeout: const Duration(milliseconds: 1000),
      );
      MongoCollection<BsonDocument> slow = short
          .database('engine')
          .collection('slow');
      Future<Object?> work = expectLater(
        slow.find(slowly).toList(),
        throwsA(isA<MongoTimeoutException>()),
      );
      await until(() async => !await isQuiet('short'));
      await work;
      await until(() => isQuiet('short'));
      expect(await slow.countDocuments(all), 100);
      short.close();
    });

    test('a cancel token', () async {
      MongoClient one = MongoClient.open(
        server.url('appName=cancel&maxPoolSize=1'),
      );
      MongoCollection<BsonDocument> slow = one
          .database('engine')
          .collection('slow');
      Matcher isCancelled = throwsA(isA<MongoCancelledException>());

      MongoCancelToken token = MongoCancelToken();
      Future<Object?> running = expectLater(
        slow.find(slowly, cancelToken: token).toList(),
        isCancelled,
      );
      // this one waits for the connection
      Future<Object?> waiting = expectLater(
        slow.countDocuments(all, cancelToken: token),
        isCancelled,
      );
      Future<int> other = slow.countDocuments(all);
      await until(() async => !await isQuiet('cancel'));
      token
        ..cancel()
        ..cancel();
      expect(token.isCancelled, isTrue);
      await running;
      await waiting;
      await until(() => isQuiet('cancel'));
      expect(await other, 100);
      await expectLater(
        slow.insertOne(Doc('{}'), cancelToken: token),
        isCancelled,
      );

      // a late one does nothing to the next command
      MongoCancelToken late = MongoCancelToken();
      await slow.findOne(all, cancelToken: late);
      Future<int> next = slow.countDocuments(all);
      late.cancel();
      expect(await next, 100);
      one.close();
    });

    test('close lets running work end, and refuses new work', () async {
      MongoClient one = MongoClient.open(server.url('appName=closing'));
      Future<BsonDocument> work = one
          .database('admin')
          .runCommand(Doc('{"sleep":1,"millis":300,"lock":"none"}'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      one
        ..close()
        ..close();
      await expectLater(
        one.database('admin').runCommand(Doc('{"ping":1}')),
        fails<MongoException>(contains('closed')),
      );
      expect((await work).getDouble('ok'), 1);
      await until(() async => (await connections('closing')).isEmpty);
    });
  });

  test('the server knows the client', () async {
    MongoClient one = MongoClient.open(server.url('appName=who'));
    await one.database('admin').runCommand(Doc('{"ping":1}'));
    BsonDocument about = (await connections('who')).single
        .getDocument('clientMetadata');
    BsonDocument driver = about.getDocument('driver');
    expect(driver.getString('name'), 'dox_mongo_driver');
    expect(driver.getString('version'), Handshake.version);
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('\nversion: ${Handshake.version}\n'),
    );
    one.close();
    // the longest name, 3 bytes for each character
    await ping(server.url('appName=${Uri.encodeComponent('€' * 42)}'));
  });

  test('an open client lets the process end, a warning comes once', () async {
    ProcessResult result = await Process.run(
      Platform.resolvedExecutable,
      <String>[
        'run',
        'test/idle_app.dart',
        server.url('maxPoolSize=2&zlibCompressionLevel=3&bogus=1'),
      ],
    ).timeout(const Duration(seconds: 30));
    expect(result.stdout, contains('done'));
    expect(result.exitCode, 0);
    List<String> warnings = <String>[
      for (String line in '${result.stderr}'.split('\n'))
        if (line.contains('warning')) line,
    ];
    expect(warnings, isNotEmpty);
    expect(warnings.toSet(), hasLength(warnings.length));
    expect(warnings.join(), isNot(contains('p%40ss')));
  });
}

Future<String> _spawn(int handle, String name) =>
    Isolate.run(() => Workout.tryRun(handle, name));

Future<String> _spawnUri(int handle, String name) async {
  ReceivePort port = ReceivePort();
  await Isolate.spawnUri(
    File('test/workout.dart').absolute.uri,
    <String>['$handle', name],
    port.sendPort,
    onError: port.sendPort,
  );
  Object? answer = await port.first;
  return '$answer';
}
