import 'dart:async';
import 'dart:isolate';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/topology/server_error.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/topology/topology_watch.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';
import 'package:test/test.dart';

import 'fake_server.dart';
import 'mongo_server.dart' show Doc, until;

/// A replica set of one, that does what a test wants.
final class FakeMember {
  FakeMember({this.answer, this.monitor}) {
    server = FakeMongo(_answer, answerMonitor: _answerMonitor);
  }

  /// See [FakeMongo]. An answer to `hello` too.
  final List<int>? Function(FakePeer peer, FakeCommand command)? answer;
  final List<int>? Function(FakePeer peer, FakeCommand command)? monitor;

  late final FakeMongo server;

  /// The commands that came, with no `hello`.
  final List<BsonDocument> got = <BsonDocument>[];

  Future<void> start() async {
    await server.start();
    addTearDown(server.stop);
  }

  String url([String options = '']) =>
      'mongodb://127.0.0.1:${server.port}/?replicaSet=one$options';

  MongoClient open([String options = '']) {
    MongoClient client = MongoClient.open(url(options));
    addTearDown(client.close);
    return client;
  }

  BsonDocument hello([String more = '']) => Doc(
    '{${FakeMongo.hello},"setName":"one","isWritablePrimary":true,'
    '"hosts":["127.0.0.1:${server.port}"],"logicalSessionTimeoutMinutes":30'
    '$more}',
  );

  List<int>? _answer(FakePeer peer, FakeCommand command) {
    if (command.name != 'hello') got.add(command.document);
    return answer?.call(peer, command) ?? _usual(command);
  }

  List<int>? _answerMonitor(FakePeer peer, FakeCommand command) =>
      monitor?.call(peer, command) ?? _usual(command);

  List<int>? _usual(FakeCommand command) =>
      command.name == 'hello' ? FakeMongo.reply(command.id, hello()) : null;

  Iterable<BsonDocument> named(String name) =>
      got.where((BsonDocument command) => command.names.first == name);
}

/// A server that was in the set, and is alone after the first command, whose
/// connection breaks.
FakeMember _leaver() {
  bool isAlone = false;
  return FakeMember(
    answer: (FakePeer peer, FakeCommand command) {
      if (command.name == 'hello') {
        return isAlone
            ? FakeMongo.reply(command.id, Doc('{${FakeMongo.hello}}'))
            : null;
      }
      if (command.name == 'startUp' || isAlone) return null;
      if (command.document['autocommit'] != null &&
          command.name != 'commitTransaction') {
        return null;
      }
      isAlone = true;
      peer.close();
      return const <int>[];
    },
  );
}

void main() {
  Doc ping = Doc('{"ping":1}');

  group('a retry', () {
    test('of a write is never sent without its number', () async {
      FakeMember member = _leaver();
      await member.start();
      await expectLater(
        member.open().database('a').collection('b').insertOne(Doc('{"_id":1}')),
        throwsA(isA<MongoConnectionException>()),
      );
      expect(member.named('insert'), hasLength(1));
      expect(member.named('insert').single['txnNumber'], isNotNull);
    });

    test('of a commit that can not go out: nobody knows', () async {
      FakeMember member = _leaver();
      await member.start();
      MongoClient client = member.open();
      MongoSession session = client.startSession()..startTransaction();
      await client
          .database('a')
          .collection('b')
          .insertOne(Doc('{"_id":1}'), session: session);
      await expectLater(
        session.commitTransaction(),
        throwsA(
          isA<MongoException>().having(
            (MongoException e) => e.labels,
            'labels',
            contains(MongoException.unknownCommit),
          ),
        ),
      );
      expect(member.named('commitTransaction'), hasLength(1));
    });

    test('has nothing of the answer before it', () async {
      int count = 0;
      FakeMember member = FakeMember(
        answer: (FakePeer _, FakeCommand command) {
          if (command.name != 'findAndModify') return null;
          return FakeMongo.reply(
            command.id,
            Doc(
              ++count == 1
                  ? '{"value":{"_id":1},"ok":1.0,'
                        '"errorLabels":["RetryableWriteError"],'
                        '"writeConcernError":{"code":91,"errmsg":"stop"}}'
                  : '{"value":null,"ok":1.0}',
            ),
          );
        },
      );
      await member.start();
      BsonDocument? found = await member
          .open()
          .database('a')
          .collection('b')
          .findOneAndDelete(Doc('{"_id":1}'));
      expect(count, 2);
      expect(found, isNull);
    });
  });

  for (String name in <String>['commitTransaction', 'abortTransaction']) {
    test('a command is refused until the end of $name', () async {
      Completer<void> asked = Completer<void>();
      Completer<void> go = Completer<void>();
      FakeMember member = FakeMember(
        answer: (FakePeer peer, FakeCommand command) {
          if (command.name != name || asked.isCompleted) return null;
          asked.complete();
          go.future
              .then(
                (_) => peer.socket.add(
                  FakeMongo.reply(command.id, Doc('{"ok":1.0}')),
                ),
              )
              .ignore();
          return const <int>[];
        },
      );
      await member.start();
      MongoClient client = member.open();
      MongoCollection<BsonDocument> rows = client.database('a').collection('b');
      MongoSession session = client.startSession()..startTransaction();
      await rows.insertOne(Doc('{"_id":1}'), session: session);
      bool isCommit = name == 'commitTransaction';
      Future<void> end = isCommit
          ? session.commitTransaction()
          : session.abortTransaction();
      await asked.future;
      Matcher isEarly = throwsA(
        isA<MongoException>().having(
          (MongoException e) => e.message,
          'message',
          contains('not over yet'),
        ),
      );
      await expectLater(
        rows.insertOne(Doc('{"_id":2}'), session: session),
        isEarly,
      );
      await expectLater(
        rows.find(BsonDocument(), session: session).toList(),
        isEarly,
      );
      expect(session.startTransaction, isEarly);
      go.complete();
      await end;
      // it is still the same transaction
      if (isCommit) await session.commitTransaction();
      expect(member.named(name), hasLength(isCommit ? 2 : 1));
      await rows.insertOne(Doc('{"_id":3}'), session: session);
      expect(member.named('insert'), hasLength(2));
      expect(member.named('insert').last['autocommit'], isNull);
    });
  }

  test('a session works on a hidden member', () async {
    late FakeMember member;
    member = FakeMember(
      monitor: (FakePeer _, FakeCommand command) => FakeMongo.reply(
        command.id,
        Doc(
          member
              .hello(',"hidden":true,"secondary":true')
              .toExtendedJson()
              .replaceFirst('"isWritablePrimary":true', '"x":1'),
        ),
      ),
    );
    await member.start();
    MongoClient client = member.open('&directConnection=true');
    await client
        .database('a')
        .collection('b')
        .findOne(BsonDocument(), session: client.startSession());
    expect(member.named('find').single['lsid'], isNotNull);
  });

  test('the next part of many writes does not leave a transaction', () async {
    Completer<void> first = Completer<void>();
    Completer<void> go = Completer<void>();
    late FakeMember member;
    member = FakeMember(
      answer: (FakePeer peer, FakeCommand command) {
        if (command.name == 'hello') {
          return FakeMongo.reply(
            command.id,
            Doc(member.hello().toExtendedJson().replaceFirst('100000', '1')),
          );
        }
        if (command.name != 'insert') return null;
        if (!first.isCompleted) first.complete();
        go.future
            .then(
              (_) => peer.socket.add(
                FakeMongo.reply(command.id, Doc('{"n":1,"ok":1.0}')),
              ),
            )
            .ignore();
        return const <int>[];
      },
    );
    await member.start();
    MongoClient client = member.open();
    // from now on the limits are known
    await client.database('a').runCommand(ping);
    MongoSession session = client.startSession()..startTransaction();
    Future<void> writes = expectLater(
      client.database('a').collection('b').insertMany(<BsonDocument>[
        for (int i = 0; i < 3; i++) Doc('{"_id":$i}'),
      ], session: session),
      throwsA(isA<MongoBulkException>()),
    );
    await first.future;
    await session.abortTransaction();
    go.complete();
    await writes;
    expect(member.named('insert'), hasLength(1));
  });

  group('when another isolate has the pool, the second open of this one', () {
    late FakeMember member;
    bool hangs = false;

    setUp(() async {
      hangs = false;
      member = FakeMember(
        answer: (FakePeer _, FakeCommand command) =>
            command.name == 'find' ? const <int>[] : null,
        monitor: (FakePeer _, FakeCommand command) =>
            hangs ? const <int>[] : null,
      );
      await member.start();
    });

    Future<MongoDatabase> reopened(String options) async {
      ReceivePort port = ReceivePort();
      Isolate other = await Isolate.spawn(_hold, (
        member.url(options),
        port.sendPort,
      ));
      addTearDown(other.kill);
      await port.first;
      MongoClient before = MongoClient.open(member.url(options));
      await before.database('a').runCommand(ping);
      before.close();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      MongoDatabase database = member.open(options).database('a');
      await database.runCommand(ping);
      return database;
    }

    test('does not ask for each command', () async {
      MongoDatabase database = await reopened('');
      int sent = mongo.sent;
      for (int i = 0; i < 200; i++) {
        await database.runCommand(ping);
      }
      expect(mongo.sent - sent, lessThan(20));
    });

    for (bool isSecond in <bool>[false, true]) {
      test('ends the commands of a server that hangs: $isSecond', () async {
        String options =
            '&connectTimeoutMS=300&heartbeatFrequencyMS=500&retryReads=false'
            '&serverSelectionTimeoutMS=1000';
        MongoDatabase database = isSecond
            ? await reopened(options)
            : member.open(options).database('a');
        await database.runCommand(ping);
        Stopwatch time = Stopwatch()..start();
        Future<void> work = expectLater(
          database.collection('b').find(BsonDocument()).toList(),
          throwsA(
            isA<MongoConnectionException>().having(
              (MongoConnectionException e) => e.message,
              'message',
              contains('gives no answer any more'),
            ),
          ),
        );
        hangs = true;
        await work;
        expect(time.elapsed.inSeconds, lessThan(5));
      });
    }
  });

  test('close does not wait long for a server that hangs', () async {
    FakeMember member = FakeMember(
      answer: (FakePeer _, FakeCommand command) =>
          command.name == 'endSessions' ? const <int>[] : null,
    );
    await member.start();
    MongoClient client = member.open();
    await client.database('a').collection('b').findOne(BsonDocument());
    client.close();
    await until(() async => member.named('endSessions').isNotEmpty);
    await until(() async => member.server.open == 0);
  });

  group('the monitor', () {
    /// How many `hello` come in 2 seconds.
    Future<int> checks(
      List<int>? Function(FakeMember member, FakePeer peer, FakeCommand command)
      answer,
    ) async {
      int count = 0;
      late FakeMember member;
      member = FakeMember(
        monitor: (FakePeer peer, FakeCommand command) {
          count++;
          return answer(member, peer, command);
        },
      );
      await member.start();
      member.open();
      await Future<void>.delayed(const Duration(seconds: 2));
      return count;
    }

    const String version =
        ',"topologyVersion":{"processId":{"\$oid":"655f00000000000000000001"},'
        '"counter":{"\$numberLong":"1"}}';

    test('has a pause when a server answers once and closes', () async {
      int count = await checks((
        FakeMember member,
        FakePeer peer,
        FakeCommand command,
      ) {
        if (peer.step++ == 0) {
          return FakeMongo.reply(command.id, member.hello(version));
        }
        peer.close();
        return const <int>[];
      });
      expect(count, inInclusiveRange(2, 20));
    });

    test('has a pause when a server never waits', () async {
      int count = await checks(
        (FakeMember member, FakePeer _, FakeCommand command) =>
            FakeMongo.reply(command.id, member.hello(version)),
      );
      expect(count, inInclusiveRange(10, 30));
    });

    test('takes no answer that is too big', () async {
      late FakeMember member;
      member = FakeMember(
        monitor: (FakePeer _, FakeCommand command) => FakeMongo.reply(
          command.id,
          member.hello(',"x":"${'x' * (2 << 20)}"'),
        ),
      );
      await member.start();
      await expectLater(
        member
            .open('&serverSelectionTimeoutMS=700')
            .database('a')
            .runCommand(ping),
        throwsA(
          isA<MongoConnectionException>().having(
            (MongoConnectionException e) => e.message,
            'message',
            contains('too big'),
          ),
        ),
      );
    });
  });

  test('the hosts of many bad members have a limit', () {
    List<MongoHost> seeds = <MongoHost>[
      for (int i = 0; i < 10; i++) MongoHost('s$i', 1),
    ];
    Topology topology = Topology(
      MongoSettings.fromUrl('mongodb://${seeds.join(',')}/?replicaSet=one'),
    );
    for (MongoHost seed in seeds) {
      String hosts = <String>[
        '"$seed"',
        for (int i = 0; i < 90; i++) '"${seed.host}-$i:1"',
      ].join(',');
      topology = topology.update(
        ServerState.fromHello(
          seed,
          Doc(
            '{${FakeMongo.hello},"setName":"one","secondary":true,'
            '"hosts":[$hosts]}',
          ),
        ),
      );
    }
    expect(topology.servers, hasLength(100));
  });

  test('the news of a new watch count, also after an error', () {
    String url = 'mongodb://127.0.0.1:1/?replicaSet=one';
    MongoSettings settings = MongoSettings.fromUrl(url);
    MongoHost host = settings.hosts.single;
    String key = '${WatchKey(settings, 1000000)}';
    Cluster cluster = Cluster.open(key);
    addTearDown(cluster.close);
    void tell(int number) => cluster.news(
      TopologyNews(
        key,
        settings,
        Topology(settings).update(
          ServerState.fromHello(
            host,
            Doc(
              '{${FakeMongo.hello},"setName":"one","isWritablePrimary":true,'
              '"hosts":["$host"]}',
            ),
            number: number,
          ),
        ),
        null,
      ).toBytes(),
    );
    tell(50);
    cluster.report(ServerError.network(host, 'broken', 0));
    expect(cluster.topology!.primary, isNull);
    cluster.report(ServerError.network(host, 'broken again', 0));
    tell(50);
    expect(cluster.topology!.primary, isNull, reason: 'they are from before');
    tell(51);
    expect(cluster.topology!.primary, isNotNull);
    cluster.report(ServerError.network(host, 'broken', 1));
    tell(51);
    expect(cluster.topology!.primary, isNull, reason: 'they are from before');
    cluster.ended(const MongoException('the watch broke'));
    tell(1);
    expect(cluster.topology!.primary, isNotNull);
  });
}

/// Uses a client until the isolate ends.
Future<void> _hold((String, SendPort) start) async {
  MongoClient client = MongoClient.open(start.$1);
  await client.database('a').runCommand(Doc('{"ping":1}'));
  start.$2.send(true);
  // keeps the isolate alive
  ReceivePort();
}
