import 'dart:async';
import 'dart:typed_data';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:test/test.dart';

import 'fake_server.dart';
import 'mongo_server.dart';

typedef Answer = List<int>? Function(FakePeer peer, FakeCommand command);

/// An answer to an `aggregate` or a `getMore`, with the [events] as JSON.
List<int> batch(
  FakeCommand command,
  List<String> events, {
  String token = '{"_data":"t"}',
  int cursor = 5,
}) => FakeMongo.reply(
  command.id,
  BsonDocument.fromExtendedJson(
    '{"cursor":{"${command.name == 'getMore' ? 'nextBatch' : 'firstBatch'}":'
    '[${events.join(',')}],"postBatchResumeToken":$token,'
    '"id":{"\$numberLong":"$cursor"},"ns":"a.b"},"ok":1.0}',
  ),
);

const String good =
    r'{"_id":{"_data":"1"},"operationType":"insert",'
    r'"clusterTime":{"$timestamp":{"t":1,"i":1}},'
    r'"wallTime":{"$date":{"$numberLong":"1"}},"fullDocument":{"n":1},'
    r'"ns":{"db":"a","coll":"b"},"documentKey":{"_id":1},'
    r'"updateDescription":{"updatedFields":{"n":1},"removedFields":["x"],'
    r'"truncatedArrays":[{"field":"l","newSize":1}]}}';

/// Listens to a server that gives [answer], and returns what came: the events
/// and the error.
Future<(List<MongoChange<BsonDocument>>, Object?)> watch(
  Answer answer, {
  List<String>? names,
  Duration? most,
  bool isKilled = false,
  String login = '',
}) async {
  FakeMongo server = FakeMongo((FakePeer peer, FakeCommand command) {
    names?.add(command.name);
    return answer(peer, command);
  });
  await server.start();
  MongoClient client = MongoClient.open(
    'mongodb://${login}127.0.0.1:${server.port}/?retryReads=false',
    requestTimeout: const Duration(seconds: 20),
  );
  List<MongoChange<BsonDocument>> events = <MongoChange<BsonDocument>>[];
  Object? error;
  Completer<void> done = Completer<void>();
  StreamSubscription<MongoChange<BsonDocument>> listener = client
      .database('a')
      .collection('b')
      .watch()
      .listen(
        events.add,
        onError: (Object e) => error = e,
        onDone: done.complete,
      );
  try {
    await (most == null
        ? done.future.timeout(const Duration(seconds: 5))
        : Future<void>.delayed(most));
    // the stream ends before the server has the command
    if (isKilled) await until(() async => names!.contains('killCursors'));
    return (events, error);
  } finally {
    await listener.cancel();
    client.close();
    await server.stop();
  }
}

void main() {
  test('a good event', () async {
    (List<MongoChange<BsonDocument>>, Object?) got = await watch(
      (FakePeer peer, FakeCommand command) => command.name == 'aggregate'
          ? batch(command, <String>[good], cursor: 0)
          : null,
    );
    expect(got.$2, isNull);
    expect(got.$1.single.updateDescription!.truncatedArrays.single.newSize, 1);
  });

  test('bad fields give an error, and close the cursor', () async {
    for (String bad in <String>[
      '{"operationType":"insert"}',
      '{"_id":5}',
      '{"_id":{},"operationType":5}',
      '{"_id":{},"clusterTime":5}',
      '{"_id":{},"wallTime":"x"}',
      '{"_id":{},"fullDocument":5}',
      '{"_id":{},"ns":"a.b"}',
      '{"_id":{},"ns":{"db":5}}',
      '{"_id":{},"documentKey":5}',
      '{"_id":{},"updateDescription":5}',
      '{"_id":{},"updateDescription":{"removedFields":[1]}}',
      '{"_id":{},"updateDescription":{"truncatedArrays":[1]}}',
      '{"_id":{},"updateDescription":{"truncatedArrays":[{"field":"x"}]}}',
    ]) {
      for (String when in <String>['aggregate', 'getMore']) {
        List<String> names = <String>[];
        (List<MongoChange<BsonDocument>>, Object?) got = await watch(
          (FakePeer peer, FakeCommand command) => switch (command.name) {
            'aggregate' || 'getMore' => batch(command, <String>[
              if (command.name == when) bad,
            ]),
            _ => null,
          },
          names: names,
          isKilled: true,
        );
        expect(got.$1, isEmpty, reason: bad);
        expect(got.$2, isA<MongoException>(), reason: bad);
        expect(got.$2, isNot(isA<BsonException>()), reason: bad);
        // it is no reason to start again
        expect(
          names.where((String name) => name == 'aggregate'),
          hasLength(1),
          reason: bad,
        );
      }
    }
  });

  test('no token after a batch', () async {
    for (String token in <String>['null', '5']) {
      (List<MongoChange<BsonDocument>>, Object?) got = await watch(
        (FakePeer peer, FakeCommand command) => command.name == 'aggregate'
            ? batch(command, <String>[], token: token)
            : null,
      );
      expect(got.$2, isA<MongoException>());
    }
  });

  test('an error of the login of the second connection', () async {
    for (int code in <int>[18, 91]) {
      int logins = 0;
      (List<MongoChange<BsonDocument>>, Object?) got = await watch(
        (FakePeer peer, FakeCommand command) => switch (command.name) {
          // the getMore has a connection of its own
          'saslContinue' when ++logins == 2 => FakeMongo.reply(
            command.id,
            BsonDocument.fromExtendedJson(
              '{"ok":0.0,"errmsg":"no","code":$code}',
            ),
          ),
          'aggregate' => batch(command, <String>[]),
          'getMore' => batch(command, <String>[good], cursor: 0),
          _ => null,
        },
        login: 'u:${FakePeer.password}@',
      );
      if (code == 18) {
        expect('${got.$2}', contains('the login failed'));
        expect(got.$1, isEmpty);
      } else {
        expect(got.$2, isNull);
        expect(got.$1, hasLength(1));
      }
    }
  });

  test('a server that breaks each getMore gets a pause', () async {
    for (String how in <String>['close', '43', '91']) {
      List<String> names = <String>[];
      (List<MongoChange<BsonDocument>>, Object?) got = await watch(
        (FakePeer peer, FakeCommand command) {
          if (command.name == 'aggregate') return batch(command, <String>[]);
          if (command.name != 'getMore') return null;
          if (how != 'close') {
            return FakeMongo.reply(
              command.id,
              BsonDocument.fromExtendedJson(
                '{"ok":0.0,"errmsg":"gone","code":$how}',
              ),
            );
          }
          peer.close();
          return const <int>[];
        },
        names: names,
        most: const Duration(seconds: 2),
      );
      expect(got.$2, isNull);
      expect(
        names.where((String name) => name == 'aggregate').length,
        inInclusiveRange(2, 12),
        reason: how,
      );
    }
  });

  test('empty batches at once have an end', () async {
    (List<MongoChange<BsonDocument>>, Object?) got = await watch(
      (FakePeer peer, FakeCommand command) =>
          <String>['aggregate', 'getMore'].contains(command.name)
          ? batch(command, <String>[])
          : null,
    );
    expect('${got.$2}', contains('gives no rows'));
  });

  test('wrong bytes at any place', () async {
    Damage damage = Damage(1);
    for (int i = 0; i < 300; i++) {
      (List<MongoChange<BsonDocument>>, Object?) got = await watch((
        FakePeer peer,
        FakeCommand command,
      ) {
        if (command.name != 'aggregate') return null;
        return damage.hurt(
          Uint8List.fromList(batch(command, <String>[good, good], cursor: 0)),
        );
      }, most: const Duration(milliseconds: 15));
      expect(got.$2, anyOf(isNull, isA<MongoException>()));
      expect(got.$2, isNot(isA<BsonException>()));
    }
  });
}
