import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:test/test.dart';

import 'failover.dart';
import 'mongo_server.dart';
import 'replica_set.dart';

void main() {
  late ReplicaSet set;
  Doc all = Doc('{}');

  setUpAll(() async => set = await ReplicaSet.start());

  MongoClient open([String options = '', List<int>? only]) {
    MongoClient client = MongoClient.open(set.url(options, only));
    addTearDown(client.close);
    return client;
  }

  Future<MongoCollection<BsonDocument>> empty(
    MongoClient client,
    String name,
  ) async {
    MongoCollection<BsonDocument> rows = client
        .database('sets')
        .collection(name);
    await rows.drop();
    await client.database('sets').createCollection(name);
    return rows;
  }

  /// The port of the server that answers a read.
  Future<int> portOf(MongoCollection<BsonDocument> rows) async {
    BsonDocument answer = (await rows.aggregate(<BsonWritable>[
      Doc(r'{"$collStats":{}}'),
    ]).toList()).single;
    return int.parse(answer.getString('host').split(':').last);
  }

  group('which server', () {
    test('one secondary in the url is enough for a write', () async {
      int primary = await set.primary();
      int other = set.ports.firstWhere((int port) => port != primary);
      MongoClient client = open('', <int>[other]);
      MongoCollection<BsonDocument> rows = await empty(client, 'one');
      await rows.insertOne(Doc('{"_id":1}'));
      expect(await rows.countDocuments(all), 1);
      expect(await portOf(rows), primary);
    });

    test('readPreference=secondary never reads from the primary', () async {
      int primary = await set.primary();
      await empty(open(), 'two');
      MongoCollection<BsonDocument> rows = open(
        'readPreference=secondary&localThresholdMS=1000',
      ).database('sets').collection('two');
      Set<int> ports = <int>{};
      for (int i = 0; i < 40; i++) {
        ports.add(await portOf(rows));
      }
      expect(
        ports,
        set.ports.where((int port) => port != primary).toSet(),
        reason: 'both of them',
      );
    });

    test('readPreferenceTags', () async {
      await empty(open(), 'two');
      for (int i = 0; i < ReplicaSet.size; i++) {
        MongoCollection<BsonDocument> rows = open(
          'readPreference=nearest&readPreferenceTags=n:$i',
        ).database('sets').collection('two');
        expect(await portOf(rows), set.ports[i]);
      }
    });

    test('directConnection=true takes the secondary as it is', () async {
      int primary = await set.primary();
      int other = set.ports.firstWhere((int port) => port != primary);
      await empty(open(), 'two');
      MongoClient client = MongoClient.open(set.urlOf(other));
      addTearDown(client.close);
      MongoCollection<BsonDocument> rows = client
          .database('sets')
          .collection('two');
      await until(() async {
        try {
          return await portOf(rows) == other;
        } on MongoServerException {
          // it did not see the new collection yet
          return false;
        }
      });
      await expectLater(
        rows.insertOne(Doc('{"_id":1}')),
        throwsA(
          isA<MongoServerException>().having(
            (MongoServerException e) => e.code,
            'code',
            10107,
          ),
        ),
      );
    });

    test('another replicaSet name is an error that says both', () async {
      MongoClient client = MongoClient.open(
        set
            .url('serverSelectionTimeoutMS=1000')
            .replaceFirst('replicaSet=dox', 'replicaSet=other'),
      );
      addTearDown(client.close);
      await expectLater(
        client.database('admin').runCommand(Doc('{"ping":1}')),
        throwsA(
          isA<MongoConnectionException>().having(
            (MongoConnectionException e) => e.message,
            'message',
            allOf(contains('dox'), contains('other')),
          ),
        ),
      );
    });

    test('TLS and login', () async {
      MongoClient client = open('tls=true&tlsCAFile=${set.caFile}');
      MongoCollection<BsonDocument> rows = await empty(client, 'tls');
      await rows.insertOne(Doc('{"_id":1}'));
      expect(await rows.countDocuments(all), 1);
    });

    test(
      'a wrong password is an error at once, with no password in it',
      () async {
        MongoClient client = MongoClient.open(
          'mongodb://tester:wrong-secret@localhost:${set.firstPort}/'
          '?authSource=admin&replicaSet=dox',
        );
        addTearDown(client.close);
        Stopwatch time = Stopwatch()..start();
        await expectLater(
          client.database('admin').runCommand(Doc('{"ping":1}')),
          throwsA(
            isA<MongoException>().having(
              (MongoException e) => '$e',
              'text',
              isNot(contains('wrong-secret')),
            ),
          ),
        );
        expect(time.elapsed.inSeconds, lessThan(10));
      },
    );
  });

  group('sessions', () {
    test('a read on a secondary sees the write before it', () async {
      MongoClient client = open(
        'readPreference=secondary&readConcernLevel=majority&w=majority',
      );
      MongoCollection<BsonDocument> rows = await empty(client, 'causal');
      MongoSession session = client.startSession();
      for (int i = 0; i < 50; i++) {
        BsonDocument row = BsonDocument()..setInt('_id', i);
        await rows.insertOne(row, session: session);
        expect(await rows.findOne(row, session: session), isNotNull);
      }
      // another session gets the times of this one
      MongoSession other = client.startSession()
        ..advanceClusterTime(session.clusterTime!)
        ..advanceOperationTime(session.operationTime!);
      expect(await rows.countDocuments(all, session: other), 50);
      await session.end();
      await other.end();
      await expectLater(
        rows.findOne(all, session: session),
        throwsA(isA<MongoException>()),
      );
    });

    test('a session of another client is an error', () async {
      MongoSession session = open('appName=one').startSession();
      await expectLater(
        open('appName=two')
            .database('sets')
            .collection('a')
            .findOne(all, session: session),
        throwsA(isA<MongoException>()),
      );
    });

    test('close ends the sessions on the server', () async {
      MongoClient client = MongoClient.open(set.url('appName=ends'));
      MongoSession session = client.startSession();
      await client
          .database('sets')
          .collection('a')
          .findOne(all, session: session);
      await session.end();
      // the server forgets them later, so only the command can be seen
      List<String> sent = <String>[];
      Command.onSend = (Cluster cluster, Uint8List message) =>
          sent.add(latin1.decode(message));
      addTearDown(() => Command.onSend = null);
      client.close();
      await until(
        () async => sent.any((String one) => one.contains('endSessions')),
      );
    });
  });

  group('transactions', () {
    test('commit, and an abort by an error of the body', () async {
      MongoClient client = open();
      MongoCollection<BsonDocument> rows = await empty(client, 'body');
      int result = await client.transaction((MongoSession session) async {
        await rows.insertOne(Doc('{"_id":1}'), session: session);
        expect(await rows.countDocuments(all), 0, reason: 'outside of it');
        return rows.countDocuments(all, session: session);
      });
      expect(result, 1);
      expect(await rows.countDocuments(all), 1);
      int runs = 0;
      await expectLater(
        client.transaction((MongoSession session) async {
          runs++;
          await rows.insertOne(Doc('{"_id":2}'), session: session);
          throw const FormatException('of the app');
        }),
        throwsFormatException,
      );
      expect(runs, 1);
      expect(await rows.countDocuments(all), 1);
    });

    test('by hand: start, commit and abort', () async {
      MongoClient client = open();
      MongoCollection<BsonDocument> rows = await empty(client, 'hand');
      MongoSession session = client.startSession()..startTransaction();
      expect(session.isInTransaction, isTrue);
      await rows.insertOne(Doc('{"_id":1}'), session: session);
      await session.commitTransaction();
      expect(session.isInTransaction, isFalse);
      session.startTransaction(readConcernLevel: 'snapshot');
      await rows.insertOne(Doc('{"_id":2}'), session: session);
      await session.abortTransaction();
      // [end] aborts it too
      session.startTransaction();
      await rows.insertOne(Doc('{"_id":3}'), session: session);
      await session.end();
      expect(await rows.countDocuments(all), 1);
    });

    test('all rows of a cursor with many batches, and a big write', () async {
      MongoClient client = open();
      MongoCollection<BsonDocument> rows = await empty(client, 'cursor');
      await client.transaction((MongoSession session) async {
        await rows.insertMany(<BsonDocument>[
          for (int i = 0; i < 2500; i++) BsonDocument()..setInt('_id', i),
        ], session: session);
        List<BsonDocument> found = await rows
            .find(all, batchSize: 100, session: session)
            .toList();
        expect(found.length, 2500);
      });
      expect(await rows.countDocuments(all), 2500);
    });

    test('a conflict has the label, and the easy way runs again', () async {
      MongoClient client = open();
      MongoCollection<BsonDocument> rows = await empty(client, 'conflict');
      await rows.insertOne(Doc('{"_id":1,"n":0}'));
      Doc one = Doc('{"_id":1}');
      Doc more = Doc(r'{"$inc":{"n":1}}');
      MongoSession a = client.startSession()..startTransaction();
      MongoSession b = client.startSession()..startTransaction();
      await rows.updateOne(one, more, session: a);
      await expectLater(
        rows.updateOne(one, more, session: b),
        throwsA(
          isA<MongoException>().having(
            (MongoException e) => e.hasLabel(MongoException.transient),
            'transient',
            isTrue,
          ),
        ),
      );
      await b.end();
      await a.commitTransaction();
      await a.end();
      int runs = 0;
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 20; i++)
          client.transaction((MongoSession session) async {
            runs++;
            int n = (await rows.findOne(one, session: session))!.getInt('n');
            await rows.updateOne(
              one,
              BsonDocument()
                ..setDocument(r'$set', BsonDocument()..setInt('n', n + 1)),
              session: session,
            );
          }),
      ]);
      expect((await rows.findOne(one))!.getInt('n'), 21);
      expect(runs, greaterThan(20), reason: 'there was a conflict');
    });
  });

  group('one broken connection', () {
    /// A client for the primary alone: until the next answer of the monitor,
    /// no server is known.
    Future<MongoClient> direct(String name) async {
      MongoClient client = MongoClient.open(
        set.urlOf(
          await set.primary(),
          'appName=$name&maxPoolSize=2&retryReads=false',
        ),
      );
      addTearDown(client.close);
      return client;
    }

    Future<void> breakOne(MongoClient client, String name, String command) =>
        client
            .database('admin')
            .runCommand(
              Doc(
                '{"configureFailPoint":"failCommand","mode":{"times":1},'
                '"data":{"failCommands":["$command"],"closeConnection":true,'
                '"appName":"$name"}}',
              ),
            );

    test('all writes that wait keep their number', () async {
      MongoClient client = await direct('numbers');
      MongoCollection<BsonDocument> rows = await empty(client, 'numbers');
      await breakOne(client, 'numbers', 'insert');
      int all = 0;
      int numbered = 0;
      Command.onSend = (Cluster _, Uint8List message) {
        String text = latin1.decode(message);
        if (!text.contains('insert\x00')) return;
        all++;
        if (text.contains('txnNumber')) numbered++;
      };
      addTearDown(() => Command.onSend = null);
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 20; i++) rows.insertOne(Doc('{"_id":$i}')),
      ]);
      expect(all, 21);
      expect(numbered, all);
      expect(await rows.countDocuments(Doc('{}')), 20);
    });

    test('an open cursor goes on', () async {
      MongoClient client = await direct('cursor');
      MongoCollection<BsonDocument> rows = await empty(client, 'cursor');
      await rows.insertMany(<BsonDocument>[
        for (int i = 0; i < 100; i++) Doc('{"_id":$i}'),
      ]);
      StreamIterator<BsonDocument> cursor = StreamIterator<BsonDocument>(
        rows.find(Doc('{}'), batchSize: 10),
      );
      await cursor.moveNext();
      await breakOne(client, 'cursor', 'ping');
      await expectLater(
        client.database('admin').runCommand(Doc('{"ping":1}')),
        throwsA(isA<MongoConnectionException>()),
      );
      int count = 1;
      while (await cursor.moveNext()) {
        count++;
      }
      expect(count, 100);
    });
  });

  group('a command that the app does not wait for', () {
    test('never runs outside of its transaction', () async {
      MongoClient client = open('maxPoolSize=1');
      MongoCollection<BsonDocument> rows = await empty(client, 'late');
      await rows.insertOne(Doc('{"_id":0}'));
      late Future<void> late;
      await expectLater(
        client.transaction((MongoSession session) async {
          await rows.insertOne(Doc('{"_id":1}'), session: session);
          // the only connection is busy
          rows.find(Doc(r'{"$where":"sleep(1000) || true"}')).toList().ignore();
          late = expectLater(
            rows.insertOne(Doc('{"_id":2}'), session: session),
            throwsA(isA<MongoException>()),
          );
          throw StateError('the app gives up');
        }),
        throwsStateError,
      );
      await late;
      expect(await rows.countDocuments(Doc('{}')), 1);
    });

    test('of a run that failed does not get into the next one', () async {
      MongoClient client = open();
      MongoCollection<BsonDocument> rows = await empty(client, 'again');
      await rows.insertOne(Doc('{"_id":1,"n":0}'));
      Doc one = Doc('{"_id":1}');
      Doc add = Doc(r'{"$inc":{"n":1}}');
      Completer<void> isAgain = Completer<void>();
      late Future<void> late;
      late MongoSession last;
      int runs = 0;
      await client.transaction((MongoSession session) async {
        last = session;
        if (++runs == 1) {
          late = expectLater(
            isAgain.future.then(
              (_) => rows.updateOne(one, add, session: session),
            ),
            throwsA(
              isA<MongoException>().having(
                (MongoException e) => e.message,
                'message',
                contains('session has ended'),
              ),
            ),
          );
          throw const MongoException(
            'a conflict',
            labels: <String>[MongoException.transient],
          );
        }
        await rows.updateOne(one, add, session: session);
        isAgain.complete();
        await late;
      });
      expect(runs, 2);
      expect((await rows.findOne(one))!.getInt('n'), 1);
      await expectLater(
        rows.updateOne(one, add, session: last),
        throwsA(isA<MongoException>()),
      );
    });

    test(
      'of a run that ended its transaction itself does not go out',
      () async {
        MongoClient client = open('maxPoolSize=1');
        MongoCollection<BsonDocument> rows = await empty(client, 'itself');
        await rows.insertOne(Doc('{"_id":0}'));
        late Future<void> late;
        int runs = 0;
        await client.transaction((MongoSession session) async {
          if (++runs == 1) {
            await session.abortTransaction();
            rows
                .find(Doc(r'{"$where":"sleep(500) || true"}'))
                .toList()
                .ignore();
            await Future<void>.delayed(const Duration(milliseconds: 100));
            late = expectLater(
              rows.insertOne(Doc('{"_id":1}'), session: session),
              throwsA(isA<MongoException>()),
            );
            throw const MongoException(
              'a conflict',
              labels: <String>[MongoException.transient],
            );
          }
          await rows.insertOne(Doc('{"_id":2}'), session: session);
          await late;
        });
        expect(runs, 2);
        expect(await rows.countDocuments(all), 2);
      },
    );

    test('keeps its server session until it ended', () async {
      MongoClient client = open('maxPoolSize=1');
      MongoCollection<BsonDocument> rows = await empty(client, 'ended');
      MongoSession first = client.startSession();
      await rows.findOne(all, session: first);
      await rows.insertOne(Doc('{"_id":0}'));
      rows.find(Doc(r'{"$where":"sleep(500) || true"}')).toList().ignore();
      // it is on its way
      await Future<void>.delayed(const Duration(milliseconds: 100));
      Future<void> write = rows.insertOne(Doc('{"_id":1}'), session: first);
      String id = '${first.id}';
      await first.end();
      MongoSession second = client.startSession()..startTransaction();
      expect('${second.id}', isNot(id));
      await rows.insertOne(Doc('{"_id":2}'), session: second);
      await write;
      await second.commitTransaction();
      await second.end();
      expect(await rows.countDocuments(all), 3);
    });

    test('and is too big does not start the transaction', () async {
      MongoClient client = open();
      MongoCollection<BsonDocument> rows = await empty(client, 'big');
      MongoSession session = client.startSession()..startTransaction();
      await expectLater(
        client
            .database('sets')
            .runCommand(
              BsonDocument()..setString('ping', 'x' * 48000100),
              session: session,
            ),
        throwsA(isA<MongoException>()),
      );
      await rows.insertOne(Doc('{"_id":1}'), session: session);
      await session.commitTransaction();
      await session.end();
      expect(await rows.countDocuments(all), 1);
    });

    test('does not join the transaction after it', () async {
      MongoClient client = open('maxPoolSize=1');
      MongoCollection<BsonDocument> rows = await empty(client, 'early');
      await rows.insertOne(Doc('{"_id":0}'));
      MongoSession session = client.startSession();
      rows.find(Doc(r'{"$where":"sleep(500) || true"}')).toList().ignore();
      Future<void> before = rows.insertOne(Doc('{"_id":1}'), session: session);
      session.startTransaction();
      await rows.insertOne(Doc('{"_id":2}'), session: session);
      await session.abortTransaction();
      await before;
      expect(
        (await rows.find(Doc('{}'), sort: Doc('{"_id":1}')).toList()).map(
          (BsonDocument row) => row.getInt('_id'),
        ),
        <int>[0, 1],
      );
      await session.end();
    });
  });

  test('a client goes on after the isolate that opened it ended', () async {
    ReceivePort port = ReceivePort();
    ReceivePort end = ReceivePort();
    Isolate opener = await Isolate.spawn(_open, (
      set.url('appName=gone'),
      port.sendPort,
    ), onExit: end.sendPort);
    MongoClient client = MongoClient.fromHandle(await port.first as int);
    MongoDatabase admin = client.database('admin');
    await admin.runCommand(Doc('{"ping":1}'));
    opener.kill();
    await end.first;
    // the others notice it a moment later
    await Future<void>.delayed(const Duration(seconds: 2));
    await admin.runCommand(Doc('{"ping":1}'));
    client.close();
  });

  group('failover', () {
    tearDown(() => set.isReady());

    /// Runs [failure] while 4 isolates write, 2 of them in a group of their
    /// own. Each write that came back must be there, and only once.
    Future<void> underLoad(
      String what,
      Future<void> Function() failure, {
      String options = '',
      int time = 12000,
    }) async {
      MongoClient client = open('appName=load$options');
      await client
          .database(Failover.database)
          .runCommand(Doc('{"dropDatabase":1}'));
      int handle = client.handle;
      Future<List<Failover>> work = Future.wait(<Future<Failover>>[
        for (int i = 0; i < 2; i++) _spawn(handle, 'same$i', time),
        for (int i = 0; i < 2; i++) _spawnUri(handle, 'other$i', time),
      ]);
      await Future<void>.delayed(const Duration(seconds: 3));
      await failure();
      for (Failover one in await work) {
        // ignore: avoid_print
        print(
          '$what, ${one.name}: ${one.inserts} inserts, ${one.updates} updates, '
          '${one.transactions} transactions, ${one.reads} reads, '
          'the longest wait was ${one.longest} ms, and ${one.longestRead} ms '
          'for a read',
        );
        expect(one.error, isEmpty);
        Doc ofIt = Doc('{"name":"${one.name}"}');
        Doc itsId = Doc('{"_id":"${one.name}"}');
        Future<int> count(String name) =>
            Failover.rows(client, name).countDocuments(ofIt);
        Future<int> n(String name) async =>
            (await Failover.rows(client, name).findOne(itsId))!.getInt('n');
        expect(await count('inserts'), one.inserts);
        expect(await n('updates'), one.updates);
        expect(await count('parts'), one.transactions);
        expect(await n('counts'), one.transactions);
        expect(one.longest, lessThan(20000));
        expect(one.longestRead, lessThan(10000));
      }
    }

    test('the primary dies under load', () async {
      int primary = await set.primary();
      await underLoad('kill', () => set.kill(primary));
      await set.startMember(primary);
    });

    test('the primary steps down under load', () async {
      // more than once: it refuses writes some milliseconds before its news
      await underLoad('step down', () async {
        for (int i = 0; i < 3; i++) {
          await set.stepDown(2);
          await Future<void>.delayed(const Duration(seconds: 3));
          await set.isReady();
        }
      }, time: 15000);
    });

    test('the primary hangs under load', () async {
      int primary = await set.primary();
      await underLoad(
        'hang',
        () => set.pause(primary),
        options: '&connectTimeoutMS=1000&heartbeatFrequencyMS=1000',
      );
      await set.unpause(primary);
    });

    test('no primary: reads go on, a write waits for one', () async {
      int primary = await set.primary();
      MongoClient client = open('readPreference=primaryPreferred&w=3');
      MongoCollection<BsonDocument> rows = await empty(client, 'none');
      // on all three
      await rows.insertOne(Doc('{"_id":1}'));
      List<int> dead = <int>[
        primary,
        set.ports.firstWhere((int port) => port != primary),
      ];
      await Future.wait(dead.map(set.pause));
      try {
        // one that starts now
        MongoClient late = open(
          'readPreference=primaryPreferred&appName=late&connectTimeoutMS=1000',
        );
        expect(
          await late.database('sets').collection('none').countDocuments(all),
          1,
        );
        bool isDone = false;
        Future<void> write = late
            .database('sets')
            .collection('none')
            .insertOne(Doc('{"_id":2}'))
            .whenComplete(() => isDone = true);
        MongoClient quick = open(
          'serverSelectionTimeoutMS=1500&connectTimeoutMS=500&appName=quick',
        );
        Stopwatch time = Stopwatch()..start();
        await expectLater(
          quick.database('sets').collection('none').insertOne(Doc('{}')),
          throwsA(
            isA<MongoConnectionException>().having(
              (MongoConnectionException e) => e.message,
              'message',
              allOf(<Matcher>[
                contains('no primary was found in 1500 ms'),
                for (int port in set.ports) contains('localhost:$port'),
                contains('a secondary'),
                isNot(contains(MongoTestServer.password)),
              ]),
            ),
          ),
        );
        expect(time.elapsedMilliseconds, inInclusiveRange(1400, 3000));
        expect(isDone, isFalse);
        await Future.wait(dead.map(set.unpause));
        await write;
        expect(await rows.countDocuments(all), 2);
      } finally {
        await Future.wait(dead.map(set.unpause))
            .catchError((Object _) => <void>[]);
      }
    });
  });
}

/// Opens a client, and keeps it until the isolate ends.
void _open((String, SendPort) start) {
  start.$2.send(MongoClient.open(start.$1).handle);
  // keeps the isolate alive
  ReceivePort();
}

Future<Failover> _spawn(int handle, String name, int time) =>
    Isolate.run(() => Failover.run(handle, name, time));

Future<Failover> _spawnUri(int handle, String name, int time) async {
  ReceivePort port = ReceivePort();
  await Isolate.spawnUri(
    File('test/failover.dart').absolute.uri,
    <String>['$handle', name, '$time'],
    port.sendPort,
    onError: port.sendPort,
  );
  List<Object?> answer = await port.first as List<Object?>;
  if (answer.length == 2) throw StateError('$answer');
  return Failover.fromList(answer);
}
