import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'replica_set.dart';
import 'watcher.dart';

/// Reads only the `n` of a document.
final class NumberCodec implements BsonCodec<int> {
  const NumberCodec();

  @override
  int read(BsonReader reader) {
    int n = -1;
    while (reader.next()) {
      if (reader.name == 'n') n = reader.readInt();
    }
    return n;
  }

  @override
  void write(BsonWriter writer, int value) => writer.writeInt('n', value);
}

/// A listener that keeps all it gets.
final class Listener<T> {
  Listener(this.stream) {
    subscription = stream.listen(
      events.add,
      onError: errors.add,
      onDone: _done.complete,
    );
  }

  final MongoChangeStream<T> stream;
  late final StreamSubscription<MongoChange<T>> subscription;
  final List<MongoChange<T>> events = <MongoChange<T>>[];
  final List<Object> errors = <Object>[];
  final Completer<void> _done = Completer<void>();

  Future<void> get done => _done.future.timeout(const Duration(seconds: 10));

  Future<void> has(int count) => until(() async => events.length >= count);

  List<int?> get ids => <int?>[
    for (MongoChange<T> event in events) event.documentKey?.getIntOrNull('_id'),
  ];
}

void main() {
  const String database = 'streams';
  late ReplicaSet set;
  late MongoClient client;
  Doc all = Doc('{}');

  /// The commands of each client, by its handle.
  Map<int, List<BsonDocument>> sent = <int, List<BsonDocument>>{};

  void see(Cluster cluster, Uint8List message) {
    ByteData data = ByteData.sublistView(message);
    int at = 20;
    while (message[at] == 1) {
      at += 1 + data.getInt32(at + 1, Endian.little);
    }
    (sent[cluster.handle] ??= <BsonDocument>[]).add(
      BsonDocument.fromBytes(message.sublist(at + 1)),
    );
  }

  setUpAll(() async {
    set = await ReplicaSet.start();
    client = MongoClient.open(set.url('appName=tests'));
    Command.onSend = see;
  });

  tearDownAll(() {
    Command.onSend = null;
    client.close();
  });

  MongoClient open([String options = '', Duration? requestTimeout]) {
    MongoClient client = MongoClient.open(
      set.url(options),
      requestTimeout: requestTimeout ?? const Duration(seconds: 300),
    );
    addTearDown(client.close);
    return client;
  }

  /// The commands [name] that [client] sent.
  List<BsonDocument> commands(MongoClient client, String name) =>
      <BsonDocument>[
        for (BsonDocument command in sent[client.handle] ?? <BsonDocument>[])
          if (command.names.first == name) command,
      ];

  /// The `$changeStream` stage of each `aggregate` that [client] sent.
  List<BsonDocument> stages(MongoClient client) => <BsonDocument>[
    for (BsonDocument command in commands(client, 'aggregate'))
      (command.getArray('pipeline')[0] as BsonDocument).getDocument(
        r'$changeStream',
      ),
  ];

  int count = 0;

  /// A new collection, with the same name for each client.
  Future<String> collection([String options = '{}']) async {
    String name = 'c${count++}';
    await client.database(database).collection(name).drop();
    await client
        .database(database)
        .createCollection(name, options: Doc(options));
    return name;
  }

  MongoCollection<BsonDocument> rows(String name, [MongoClient? of]) =>
      (of ?? client).database(database).collection(name);

  Future<void> insert(String name, int from, int to) => rows(name)
      .insertMany(<BsonDocument>[
        for (int i = from; i < to; i++)
          BsonDocument()
            ..setInt('_id', i)
            ..setInt('n', i),
      ]);

  Future<Listener<BsonDocument>> listen(
    MongoChangeStream<BsonDocument> stream,
  ) async {
    Listener<BsonDocument> listener = Listener<BsonDocument>(stream);
    addTearDown(listener.subscription.cancel);
    await stream.ready;
    return listener;
  }

  /// The cursors on the collection [name] that are open on the servers, those
  /// that wait and those that nobody reads.
  Future<List<BsonDocument>> cursors(String name) async {
    List<BsonDocument> found = <BsonDocument>[];
    for (int port in set.ports) {
      MongoClient one = MongoClient.open(set.urlOf(port, 'appName=look'));
      try {
        found.addAll(
          await one.database('admin').aggregate(<BsonWritable>[
            Doc(r'{"$currentOp":{"allUsers":true,"idleCursors":true}}'),
            Doc(
              '{"\$match":{"ns":"$database.$name","cursor":{"\$exists":true}}}',
            ),
          ]).toList(),
        );
      } finally {
        one.close();
      }
    }
    return found;
  }

  /// [hung]: the port of a server that hung. It can not get the `killCursors`,
  /// so a cursor there stays until the server closes it by itself.
  Future<void> noCursor(String name, {int? hung}) async {
    List<BsonDocument> left = <BsonDocument>[];
    try {
      await until(() async {
        left = <BsonDocument>[
          for (BsonDocument one in await cursors(name))
            if (!one.getString('host').endsWith(':$hung')) one,
        ];
        return left.isEmpty;
      });
    } on StateError {
      fail('still open: ${left.map(_describe).join(', ')}');
    }
  }

  group('the events', () {
    test('of each type', () async {
      String name = await collection();
      Listener<BsonDocument> got = await listen(rows(name).watch());
      MongoCollection<BsonDocument> posts = rows(name);
      Doc one = Doc('{"_id":1}');
      await posts.insertOne(Doc('{"_id":1,"n":1,"gone":1,"list":[1,2,3]}'));
      await posts.updateOne(
        one,
        Doc(r'{"$set":{"n":2,"a.b":5},"$unset":{"gone":1}}'),
      );
      await posts.replaceOne(one, Doc('{"n":3}'));
      await posts.deleteOne(one);
      await got.has(4);
      expect(
        got.events.map((MongoChange<BsonDocument> e) => e.operationType),
        <MongoOperationType>[
          MongoOperationType.insert,
          MongoOperationType.update,
          MongoOperationType.replace,
          MongoOperationType.delete,
        ],
      );
      expect(got.ids, <int>[1, 1, 1, 1]);
      MongoChange<BsonDocument> insert = got.events.first;
      expect(insert.fullDocument!.getInt('n'), 1);
      expect('${insert.namespace}', '$database.$name');
      expect(insert.updateDescription, isNull);
      expect(insert.clusterTime!.seconds, greaterThan(1700000000));
      expect(insert.wallTime!.year, greaterThan(2025));
      MongoChange<BsonDocument> update = got.events[1];
      expect(update.fullDocument, isNull);
      expect(update.updateDescription!.updatedFields.getInt('n'), 2);
      expect(
        update.updateDescription!.updatedFields.names,
        unorderedEquals(<String>['n', 'a']),
      );
      expect(update.updateDescription!.removedFields, <String>['gone']);
      expect(got.events[2].fullDocument!.getInt('n'), 3);
      expect(got.events[3].fullDocument, isNull);
    });

    test('with the whole document, before and after', () async {
      String name = await collection(
        '{"changeStreamPreAndPostImages":{"enabled":true}}',
      );
      await insert(name, 0, 1);
      Listener<BsonDocument> lookup = await listen(
        rows(name).watch(fullDocument: MongoFullDocument.updateLookup),
      );
      MongoChangeStream<int> numbers = rows(name)
          .withCodec(const NumberCodec())
          .watch(
            fullDocument: MongoFullDocument.required,
            fullDocumentBeforeChange: MongoFullDocumentBeforeChange.required,
          );
      Listener<int> typed = Listener<int>(numbers);
      addTearDown(typed.subscription.cancel);
      await numbers.ready;
      await rows(name).updateOne(all, Doc(r'{"$inc":{"n":5}}'));
      await rows(name).deleteOne(all);
      await typed.has(2);
      await lookup.has(2);
      expect(typed.events[0].fullDocument, 5);
      expect(typed.events[0].fullDocumentBeforeChange, 0);
      expect(typed.events[1].fullDocument, isNull);
      expect(typed.events[1].fullDocumentBeforeChange, 5);
      expect(
        lookup.events[0].fullDocument?.getInt('n'),
        // it can be gone by now
        anyOf(5, isNull),
      );
    });

    test('a document that the codec can not read', () async {
      String name = await collection();
      Listener<BsonDocument> start = await listen(rows(name).watch());
      BsonDocument token = start.stream.resumeToken!;
      await rows(name).insertMany(<BsonDocument>[
        for (int i = 0; i < 10; i++)
          Doc('{"_id":$i,"n":${i == 5 ? '"bad"' : i}}'),
      ]);
      await start.has(10);
      MongoCollection<int> numbers = rows(name)
          .withCodec<int>(const NumberCodec());
      Listener<int> got = Listener<int>(numbers.watch(startAfter: token));
      // the token is that of what the listener has, also when it is paused
      got.subscription.onData((MongoChange<int> change) {
        got.events.add(change);
        if (got.events.length == 5) got.subscription.pause();
      });
      await got.has(5);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(got.errors, isEmpty);
      expect('${got.stream.resumeToken}', '${got.events.last.resumeToken}');
      got.subscription.resume();
      await got.done;
      expect(got.ids, <int>[0, 1, 2, 3, 4]);
      expect(got.errors, hasLength(1));
      expect('${got.stream.resumeToken}', '${start.events[5].resumeToken}');
      // the app goes on after the bad one
      Listener<int> next = Listener<int>(
        numbers.watch(startAfter: got.stream.resumeToken),
      );
      await next.has(4);
      expect(next.ids, <int>[6, 7, 8, 9]);
      expect(next.errors, isEmpty);
      await next.subscription.cancel();
      await start.subscription.cancel();
      await noCursor(name);
    });

    test('a document that the server does not have ends the stream', () async {
      String name = await collection();
      await insert(name, 0, 1);
      Listener<BsonDocument> got = await listen(
        rows(name).watch(
          fullDocumentBeforeChange: MongoFullDocumentBeforeChange.required,
        ),
      );
      await rows(name).deleteOne(all);
      await got.done;
      expect(got.errors.single, isA<MongoServerException>());
      await noCursor(name);
    });

    test('through a pipeline, of a database and of all', () async {
      String name = await collection();
      String other = await collection();
      Doc deletes = Doc(r'{"$match":{"operationType":"delete"}}');
      Listener<BsonDocument> some = await listen(
        rows(name).watch(pipeline: <BsonWritable>[deletes]),
      );
      Listener<BsonDocument> ofAll = await listen(client.watch());
      Listener<BsonDocument> ofDatabase = await listen(
        client.database(database).watch(batchSize: 1, comment: 'hello'),
      );
      await insert(name, 0, 2);
      await insert(other, 2, 3);
      await client.database('streams2').collection('x').drop();
      await client
          .database('streams2')
          .collection('x')
          .insertOne(Doc('{"_id":3}'));
      await rows(name).deleteOne(Doc('{"_id":1}'));
      await some.has(1);
      await ofDatabase.has(4);
      await until(() async => ofAll.ids.contains(1) && ofAll.ids.length > 4);
      expect(some.ids, <int>[1]);
      expect(ofDatabase.ids, <int>[0, 1, 2, 1]);
      expect(ofDatabase.events[2].namespace!.collection, other);
      expect(ofAll.ids, containsAllInOrder(<int>[0, 1, 2, 3, 1]));
    });

    test('of a collection that is dropped, and comes back', () async {
      String name = await collection();
      Listener<BsonDocument> got = await listen(rows(name).watch());
      await insert(name, 0, 1);
      await rows(name).drop();
      await got.done;
      expect(got.errors, isEmpty);
      expect(
        got.events.map((MongoChange<BsonDocument> e) => e.operationType),
        <MongoOperationType>[
          MongoOperationType.insert,
          MongoOperationType.drop,
          MongoOperationType.invalidate,
        ],
      );
      await insert(name, 1, 2);
      BsonDocument token = got.stream.resumeToken!;
      Listener<BsonDocument> next = await listen(
        rows(name).watch(startAfter: token),
      );
      await next.has(1);
      expect(next.ids, <int>[1]);
      await next.subscription.cancel();
      await noCursor(name);
    });

    test('in a session, and from a time on', () async {
      String name = await collection();
      MongoSession session = client.startSession();
      await rows(name).insertOne(Doc('{"_id":0}'), session: session);
      BsonTimestamp time = session.operationTime!;
      await insert(name, 1, 3);
      Listener<BsonDocument> got = await listen(
        rows(name).watch(startAtOperationTime: time, session: session),
      );
      await got.has(3);
      expect(got.ids, <int>[0, 1, 2]);
      await got.subscription.cancel();
      session.startTransaction();
      Listener<BsonDocument> inside = Listener<BsonDocument>(
        rows(name).watch(session: session),
      );
      await inside.done;
      expect(inside.errors.single, isA<MongoServerException>());
      await session.end();
    });

    test('with an empty database', () async {
      await client.database('later').runCommand(Doc('{"dropDatabase":1}'));
      MongoCollection<BsonDocument> late = client
          .database('later')
          .collection('x');
      Listener<BsonDocument> got = await listen(late.watch());
      await late.insertOne(Doc('{"_id":1}'));
      await got.has(1);
      expect(got.ids, <int>[1]);
    });
  });

  test('one server alone has no change streams', () async {
    MongoTestServer server = await MongoTestServer.start();
    MongoClient alone = MongoClient.open(server.url());
    addTearDown(alone.close);
    MongoChangeStream<BsonDocument> stream = alone
        .database('a')
        .collection('b')
        .watch();
    await expectLater(
      stream.toList(),
      throwsA(
        isA<MongoServerException>().having(
          (MongoServerException e) => e.message,
          'message',
          contains('replica set'),
        ),
      ),
    );
    await expectLater(stream.ready, throwsA(isA<MongoServerException>()));
  });

  test('wrong arguments', () {
    MongoCollection<BsonDocument> posts = rows('x');
    expect(() => posts.watch(batchSize: -1), throwsArgumentError);
    expect(() => posts.watch(maxAwaitTime: Duration.zero), throwsArgumentError);
  });

  group('the resume token', () {
    test('is that of the event which the listener has', () async {
      String name = await collection();
      MongoChangeStream<BsonDocument> first = rows(name).watch();
      StreamIterator<MongoChange<BsonDocument>> events =
          StreamIterator<MongoChange<BsonDocument>>(first);
      expect(first.resumeToken, isNull);
      Future<bool> next = events.moveNext();
      await first.ready;
      // one batch has all of them
      await client.transaction((MongoSession session) async {
        for (int i = 0; i < 5; i++) {
          await rows(name)
              .insertOne(BsonDocument()..setInt('_id', i), session: session);
        }
      });
      for (int i = 0; i < 4; i++) {
        expect(await next, isTrue);
        expect(events.current.documentKey!.getInt('_id'), i);
        String token = '${first.resumeToken}';
        expect(token, '${events.current.resumeToken}');
        // as an app that starts again
        StreamIterator<MongoChange<BsonDocument>> again =
            StreamIterator<MongoChange<BsonDocument>>(
              rows(name)
                  .watch(startAfter: BsonDocument.fromExtendedJson(token)),
            );
        expect(await again.moveNext(), isTrue);
        expect(again.current.documentKey!.getInt('_id'), i + 1);
        await again.cancel();
        next = events.moveNext();
      }
      expect(await next, isTrue);
      await events.cancel();
      await noCursor(name);
    });

    test('goes on while no event comes', () async {
      String name = await collection();
      String other = await collection();
      Listener<BsonDocument> got = await listen(
        rows(name).watch(maxAwaitTime: const Duration(milliseconds: 100)),
      );
      String before = '${got.stream.resumeToken}';
      // the server moves it once in a second
      await until(() async {
        await rows(other).insertOne(Doc('{}'));
        return '${got.stream.resumeToken}' != before;
      });
      expect(got.events, isEmpty);
    });

    test('of a resume is as the spec says', () async {
      String name = await collection();
      Listener<BsonDocument> start = await listen(rows(name).watch());
      await insert(name, 0, 1);
      await start.has(1);
      BsonDocument token = start.events.single.resumeToken;

      /// Breaks the next getMore of [other].
      Future<void> breakNext(String app) => set.primary().then(
        (int port) => set.commandOn(
          port,
          '{"configureFailPoint":"failCommand","mode":{"times":1},"data":'
          '{"failCommands":["getMore"],"appName":"$app",'
          '"closeConnection":true}}',
        ),
      );

      MongoClient other = open('appName=resumes');
      Listener<BsonDocument> got = await listen(
        rows(name, other).watch(
          startAfter: token,
          maxAwaitTime: const Duration(milliseconds: 200),
        ),
      );
      expect(stages(other).single.names, <String>['startAfter']);
      await breakNext('resumes');
      await until(() async => stages(other).length == 2);
      expect(stages(other).last.names, <String>['startAfter']);
      await insert(name, 1, 2);
      await got.has(1);
      await breakNext('resumes');
      await until(() async => stages(other).length == 3);
      expect(stages(other).last.names, <String>['resumeAfter']);
      await insert(name, 2, 3);
      await got.has(2);
      expect(got.ids, <int>[1, 2]);
      // the spec: all in one session
      expect(
        commands(
          other,
          'aggregate',
        ).map((BsonDocument command) => '${command['lsid']}').toSet(),
        hasLength(1),
      );
      expect(got.errors, isEmpty);
    });
  });

  group('a stream that waits', () {
    test('takes no connection from the commands', () async {
      String name = await collection();
      MongoClient small = open('maxPoolSize=2&appName=small');
      List<Listener<BsonDocument>> many = <Listener<BsonDocument>>[
        for (int i = 0; i < 6; i++)
          Listener<BsonDocument>(
            rows(
              name,
              small,
            ).watch(maxAwaitTime: const Duration(milliseconds: 500)),
          ),
      ];
      for (Listener<BsonDocument> one in many) {
        await one.stream.ready;
      }
      Stopwatch time = Stopwatch()..start();
      for (int i = 0; i < 50; i++) {
        await rows(name, small).insertOne(BsonDocument()..setInt('_id', i));
      }
      // 50 waits for a stream would take 10 seconds and more
      expect(time.elapsedMilliseconds, lessThan(2000));
      for (Listener<BsonDocument> one in many) {
        await one.has(50);
        expect(one.ids, <int>[for (int i = 0; i < 50; i++) i]);
        expect(one.errors, isEmpty);
      }
      time.reset();
      small.close();
      for (Listener<BsonDocument> one in many) {
        await one.done;
        expect(one.errors, isEmpty);
      }
      expect(time.elapsedMilliseconds, lessThan(300));
      await noCursor(name);
    });

    test('gets a change at once', () async {
      String name = await collection();
      Listener<BsonDocument> got = await listen(
        rows(name).watch(maxAwaitTime: const Duration(seconds: 20)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      Stopwatch time = Stopwatch()..start();
      await insert(name, 0, 1);
      await got.has(1);
      expect(time.elapsedMilliseconds, lessThan(1000));
    });

    test('ends at once with a cancel, a token and a close', () async {
      String name = await collection();
      const Duration wait = Duration(seconds: 20);
      for (bool isWaiting in <bool>[true, false]) {
        MongoClient other = open('appName=ends$isWaiting');
        MongoCancelToken token = MongoCancelToken();
        MongoChangeStream<BsonDocument> watch([MongoCancelToken? token]) =>
            rows(name, other).watch(maxAwaitTime: wait, cancelToken: token);
        Listener<BsonDocument> cancelled = Listener<BsonDocument>(watch());
        Listener<BsonDocument> stopped = Listener<BsonDocument>(watch(token));
        Listener<BsonDocument> closed = Listener<BsonDocument>(watch());
        if (isWaiting) {
          await cancelled.stream.ready;
          await stopped.stream.ready;
          await closed.stream.ready;
          await until(() async => (await cursors(name)).length == 3);
        } else {
          // the first command is on its way
          await other.database('admin').runCommand(Doc('{"ping":1}'));
        }
        Stopwatch time = Stopwatch()..start();
        await cancelled.subscription.cancel();
        token.cancel();
        await stopped.done;
        expect(stopped.errors.single, isA<MongoCancelledException>());
        if (!isWaiting) await closed.stream.ready;
        other.close();
        await closed.done;
        expect(closed.errors, isEmpty);
        expect(time.elapsedMilliseconds, lessThan(500));
        await noCursor(name);
      }
    });

    for (bool isResume in <bool>[false, true]) {
      String first = isResume ? 'of a resume' : 'of the start';
      test('a token leaves no cursor, before the answer $first', () async {
        String name = await collection();
        int primary = await set.primary();
        Proxy slow = await Proxy.start(
          '127.0.0.1',
          primary,
          delay: const Duration(milliseconds: 200),
        );
        addTearDown(slow.stop);
        MongoClient other = MongoClient.open(
          set
              .urlOf(primary, 'appName=slow$isResume')
              .replaceFirst(':$primary', ':${slow.port}'),
        );
        addTearDown(other.close);
        // a connection is there, so the command goes out at once
        await rows(name, other).findOne(all);
        if (isResume) {
          await set.commandOn(
            primary,
            '{"configureFailPoint":"failCommand","mode":{"times":1},"data":'
            '{"failCommands":["getMore"],"appName":"slow$isResume",'
            '"errorCode":91}}',
          );
        }
        MongoCancelToken token = MongoCancelToken();
        Listener<BsonDocument> got = Listener<BsonDocument>(
          rows(name, other).watch(cancelToken: token),
        );
        await until(() async => stages(other).length == (isResume ? 2 : 1));
        // the server has the command, and the proxy holds its answer
        await until(() async => (await cursors(name)).isNotEmpty);
        Stopwatch time = Stopwatch()..start();
        token.cancel();
        await got.done;
        expect(time.elapsedMilliseconds, lessThan(100));
        expect(got.errors.single, isA<MongoCancelledException>());
        if (!isResume) {
          await expectLater(
            got.stream.ready,
            throwsA(isA<MongoCancelledException>()),
          );
        }
        await noCursor(name);
      });
    }

    test('a cancel right after the listen leaves no cursor', () async {
      String name = await collection();
      // a connection is there, so the command goes out at once
      await rows(name).findOne(all);
      for (int i = 0; i < 20; i++) {
        StreamSubscription<MongoChange<BsonDocument>> one = rows(name)
            .watch()
            .listen(null);
        await Future<void>.delayed(Duration(microseconds: 200 * i));
        await one.cancel();
      }
      await noCursor(name);
    });

    test('the process ends after the close', () async {
      String name = await collection();
      Stopwatch time = Stopwatch()..start();
      Process app = await Process.start(Platform.resolvedExecutable, <String>[
        'test/watching_app.dart',
        set.url('appName=app'),
        name,
      ]);
      addTearDown(app.kill);
      Stream<String> lines = app.stdout.transform(systemEncoding.decoder);
      Completer<void> closed = Completer<void>();
      StringBuffer text = StringBuffer();
      lines.listen((String part) {
        text.write(part);
        if ('$text'.contains('closed') && !closed.isCompleted) {
          time.reset();
          closed.complete();
        }
      });
      app.stderr.transform(systemEncoding.decoder).listen(text.write);
      expect(
        await app.exitCode.timeout(const Duration(seconds: 30)),
        0,
        reason: '$text',
      );
      expect(closed.isCompleted, isTrue, reason: '$text');
      expect(time.elapsedMilliseconds, lessThan(1500));
      await noCursor(name);
    });

    test('longer than a command may take', () async {
      String name = await collection();
      MongoClient quick = open(
        'appName=quick',
        const Duration(milliseconds: 600),
      );
      // the wait of the server is one second when nobody says another one
      Listener<BsonDocument> got = await listen(rows(name, quick).watch());
      await Future<void>.delayed(const Duration(seconds: 2));
      await insert(name, 0, 1);
      await got.has(1);
      expect(stages(quick), hasLength(1), reason: 'no resume');
      Listener<BsonDocument> wrong = Listener<BsonDocument>(
        rows(name, quick).watch(maxAwaitTime: const Duration(seconds: 1)),
      );
      await wrong.done;
      expect('${wrong.errors.single}', contains('requestTimeout'));
    });
  });

  group('a paused listener', () {
    test('gets no more than one batch', () async {
      String name = await collection();
      MongoClient other = open('appName=paused');
      Listener<BsonDocument> got = await listen(
        rows(name, other).watch(batchSize: 10),
      );
      got.subscription.pause();
      await insert(name, 0, 500);
      await until(() async => commands(other, 'getMore').isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      int before = commands(other, 'getMore').length;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(commands(other, 'getMore').length, before);
      expect(before, lessThan(4));
      expect(got.events, isEmpty);
      got.subscription.resume();
      await got.has(500);
      expect(got.ids, <int>[for (int i = 0; i < 500; i++) i]);
    });

    test('goes on after the server lost the cursor', () async {
      String name = await collection();
      Listener<BsonDocument> got = await listen(rows(name).watch(batchSize: 2));
      got.subscription.pause();
      await insert(name, 0, 20);
      // the one batch is here, so the cursor is idle
      await until(() async {
        List<BsonDocument> open = await cursors(name);
        return open.length == 1 &&
            open.single.getString('type') == 'idleCursor';
      });
      BsonValue id = (await cursors(name)).single
          .getDocument('cursor')['cursorId']!;
      await client
          .database(database)
          .runCommand(
            BsonDocument()
              ..setString('killCursors', name)
              ..setArray('cursors', BsonArray(<BsonValue>[id])),
          );
      got.subscription.resume();
      await got.has(20);
      await insert(name, 20, 21);
      await got.has(21);
      expect(got.ids, <int>[for (int i = 0; i < 21; i++) i]);
      expect(got.errors, isEmpty);
    });

    test('and a client that closes', () async {
      String name = await collection();
      MongoClient other = open('appName=idle');
      Listener<BsonDocument> got = await listen(rows(name, other).watch());
      await insert(name, 0, 3);
      got.subscription.pause();
      await insert(name, 3, 5);
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      other.close();
      await noCursor(name);
      got.subscription.resume();
      await got.done;
      expect(got.errors, isEmpty);
      expect(got.ids.toSet().length, got.ids.length);
    });
  });

  group('each event comes one time and in its order, when the primary', () {
    tearDown(() => set.isReady());

    /// Five isolates look at the inserts, two of them in groups of their own.
    Future<void> underLoad(
      Future<void> Function() failure, {
      String options = '',
      int? hung,
    }) async {
      String name = await collection();
      MongoClient one = open('appName=load$name$options');
      List<StreamIterator<Object?>> watchers = <StreamIterator<Object?>>[
        for (int i = 0; i < 5; i++)
          await _spawn(one.handle, name, isOwnGroup: i > 2),
      ];
      for (StreamIterator<Object?> watcher in watchers) {
        await watcher.moveNext();
        expect(watcher.current, 'ready');
      }
      bool isOver = false;
      Future<void> work = failure().whenComplete(() => isOver = true);
      int count = 0;
      Stopwatch after = Stopwatch();
      while (after.elapsedMilliseconds < 2000) {
        await rows(name, one).insertOne(BsonDocument()..setInt('_id', count));
        count++;
        if (isOver) after.start();
      }
      await work;
      await rows(name, one).insertOne(Doc('{"_id":-1}'));
      // ignore: avoid_print
      print('$count inserts');
      for (StreamIterator<Object?> watcher in watchers) {
        await watcher.moveNext().timeout(const Duration(seconds: 40));
        expect(watcher.current, 'good $count');
        await watcher.cancel();
      }
      await set.isReady();
      await noCursor(name, hung: hung);
    }

    test('dies', () async {
      int primary = await set.primary();
      await underLoad(() async {
        await Future<void>.delayed(const Duration(seconds: 1));
        await set.kill(primary);
        await Future<void>.delayed(const Duration(seconds: 4));
        await set.startMember(primary);
      });
    });

    test('shuts down', () async {
      await underLoad(() async {
        for (int i = 0; i < 2; i++) {
          int primary = await set.primary();
          await Future<void>.delayed(const Duration(seconds: 1));
          await set.shutDown(primary);
          await set.startMember(primary);
          await set.isReady();
        }
      });
      // a shutdown takes 15 seconds
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('steps down', () async {
      await underLoad(() async {
        for (int i = 0; i < 3; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          await set.stepDown(2);
          await Future<void>.delayed(const Duration(seconds: 3));
          await set.isReady();
        }
      });
    });

    test('hangs', () async {
      int primary = await set.primary();
      await underLoad(
        () async {
          await Future<void>.delayed(const Duration(seconds: 1));
          await set.pause(primary);
          await Future<void>.delayed(const Duration(seconds: 6));
          await set.unpause(primary);
        },
        options: '&connectTimeoutMS=1000&heartbeatFrequencyMS=1000',
        hung: primary,
      );
    });
  });
}

/// A cursor of `$currentOp`, for the text of an error.
String _describe(BsonDocument left) {
  BsonDocument cursor = left.getDocument('cursor');
  return '${left.getString('type')} ${left.getString('host')} '
      // null: no command uses it now
      'command: ${left.getDocumentOrNull('command')?.toExtendedJson()}, '
      'batches: ${cursor.getInt('nBatchesReturned')}, '
      'made: ${cursor['createdDate']}, used: ${cursor['lastAccessDate']}, '
      'now: ${DateTime.now().toUtc()}, '
      'by: ${cursor.getDocumentOrNull('originatingCommand')?.names.first}';
}

/// What a [Watcher] in a new isolate says.
Future<StreamIterator<Object?>> _spawn(
  int handle,
  String name, {
  required bool isOwnGroup,
}) async {
  ReceivePort port = ReceivePort();
  isOwnGroup
      ? await Isolate.spawnUri(
          File('test/watcher.dart').absolute.uri,
          <String>['$handle', name],
          port.sendPort,
          onError: port.sendPort,
        )
      : await Isolate.spawn(_watch, (
          handle,
          name,
          port.sendPort,
        ), onError: port.sendPort);
  return StreamIterator<Object?>(port);
}

Future<void> _watch((int, String, SendPort) start) =>
    Watcher.run(start.$1, start.$2, start.$3);
