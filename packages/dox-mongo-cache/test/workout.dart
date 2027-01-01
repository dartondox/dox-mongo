import 'dart:isolate';

import 'package:dox_cache/dox_cache.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';

/// The races of many isolates. It is also an app, which `Isolate.spawnUri`
/// starts in an isolate group of its own, as `isolateGroups: true` does.
Future<void> main(List<String> arguments, SendPort to) async =>
    to.send(await Workout.tryRun(arguments.single));

abstract final class Workout {
  static const int rounds = 30;

  /// What one isolate won, as numbers that go between isolate groups:
  /// `[adds, adds of an expired key]`. An error is a text.
  static Future<Object> tryRun(String url) async {
    Mongo.open(MongoConfig(url: url));
    try {
      return await _run(CacheStore(MongoCacheDriver()));
    } on Object catch (error, stack) {
      return '$error\n$stack';
    } finally {
      Mongo.close();
    }
  }

  static Future<List<int>> _run(CacheStore cache) async {
    int adds = 0;
    int expired = 0;
    for (int i = 0; i < rounds; i++) {
      if (await cache.add('add$i', i, const Duration(days: 1))) adds++;
      if (await cache.add('old$i', i, const Duration(days: 1))) expired++;
      await cache.increment('hits');
      await cache.increment('old_hits');
      // a read and a write in two steps: only the lock makes it right
      await cache.lock('sum', const Duration(seconds: 30)).block<void>(
        const Duration(seconds: 60),
        () async {
          int sum = await cache.get('sum') as int? ?? 0;
          await cache.put('sum', sum + 1, const Duration(days: 1));
        },
      );
    }
    return <int>[adds, expired];
  }
}
