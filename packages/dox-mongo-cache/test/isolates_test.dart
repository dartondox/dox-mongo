@Timeout(Duration(minutes: 2))
library;

import 'dart:io';
import 'dart:isolate';

import 'package:dox_cache/dox_cache.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'workout.dart';

const int _isolates = 6;

void main() {
  tearDown(Mongo.close);

  for (bool isReplicaSet in <bool>[false, true]) {
    for (bool isolateGroups in <bool>[false, true]) {
      test('replica set: $isReplicaSet, groups: $isolateGroups', () async {
        String url = await MongoTestServer.open(
          'isolates',
          isReplicaSet: isReplicaSet,
        );
        CacheStore cache = CacheStore(MongoCacheDriver());
        await cache.putMany(<String, Object?>{
          'old_hits': 1000,
          for (int i = 0; i < Workout.rounds; i++) 'old$i': 'old',
        }, const Duration(milliseconds: 1));
        // each isolate makes the collection index again
        await Mongo.database().collection('cache').dropIndex('expires_at_1');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        List<Object?> results = await Future.wait(<Future<Object?>>[
          for (int i = 0; i < _isolates; i++)
            isolateGroups
                ? _spawnUri(url)
                : Isolate.run(() => Workout.tryRun(url)),
        ]);
        int adds = 0;
        int expired = 0;
        for (Object? result in results) {
          expect(result, isA<List<Object?>>());
          adds += (result! as List<Object?>)[0]! as int;
          expired += (result as List<Object?>)[1]! as int;
        }
        expect(adds, Workout.rounds);
        expect(expired, Workout.rounds);
        int all = _isolates * Workout.rounds;
        expect(
          await cache.many(<String>['hits', 'old_hits', 'sum']),
          <String, dynamic>{'hits': all, 'old_hits': all, 'sum': all},
        );
        expect(
          await Mongo.database().collection('cache').listIndexes(),
          hasLength(2),
        );
      });
    }
  }
}

Future<Object?> _spawnUri(String url) async {
  ReceivePort port = ReceivePort();
  await Isolate.spawnUri(
    File('test/workout.dart').absolute.uri,
    <String>[url],
    port.sendPort,
    onError: port.sendPort,
  );
  return port.first;
}
