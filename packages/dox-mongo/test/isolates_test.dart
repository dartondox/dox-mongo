import 'dart:io';
import 'dart:isolate';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'workout.dart';

void main() {
  late String url;

  setUpAll(
    () async => url =
        '${await MongoTestServer.open('isolates')}?maxPoolSize=4&appName=models',
  );
  tearDownAll(Mongo.close);

  test('five isolates of one group, and two other groups', () async {
    List<Future<String>> runs = <Future<String>>[
      for (int i = 0; i < 5; i++) _spawn(url, 'group$i'),
      for (int i = 0; i < 2; i++) _spawnUri(url, 'other$i'),
    ];
    bool isDone = false;
    Future<List<String>> all = Future.wait(runs)
        .whenComplete(() => isDone = true);
    int most = 0;
    while (!isDone) {
      int now = await _connections();
      if (now > most) most = now;
    }
    expect(await all, everyElement(Workout.good));
    // one pool for all of them
    expect(most, inInclusiveRange(1, 4));
  });
}

Future<int> _connections() async {
  List<BsonDocument> rows = await Mongo.client().database('admin').aggregate(
    <BsonDocument>[
      BsonDocument()..setDocument(
        r'$currentOp',
        BsonDocument()
          ..setBool('allUsers', true)
          ..setBool('idleConnections', true),
      ),
      BsonDocument()..setDocument(
        r'$match',
        BsonDocument()
          ..setString('appName', 'models')
          // the driver asks with one more connection how the server is
          ..setDocument(
            'command.hello',
            BsonDocument()..setBool(r'$exists', false),
          ),
      ),
    ],
  ).toList();
  return rows.length;
}

Future<String> _spawn(String url, String name) =>
    Isolate.run(() => Workout.tryRun(url, name));

Future<String> _spawnUri(String url, String name) async {
  ReceivePort port = ReceivePort();
  await Isolate.spawnUri(
    File('test/workout.dart').absolute.uri,
    <String>[url, name],
    port.sendPort,
    onError: port.sendPort,
  );
  Object? answer = await port.first;
  return '$answer';
}
