import 'package:dox_cache/dox_cache.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';

void main() {
  setUpAll(() => MongoTestServer.open('expiry'));
  tearDownAll(Mongo.close);

  test('the server deletes expired items by itself', () async {
    BsonDocument command(int seconds) => BsonDocument()
      ..setInt('setParameter', 1)
      ..setInt('ttlMonitorSleepSecs', seconds);
    await Mongo.client().database('admin').runCommand(command(1));
    addTearDown(() => Mongo.client().database('admin').runCommand(command(60)));
    CacheStore cache = CacheStore(MongoCacheDriver());
    const Duration short = Duration(milliseconds: 100);
    await cache.put('old', 1, short);
    await cache.lock('old', short).get();
    await cache.put('later', 1, const Duration(days: 1));
    await cache.forever('forever', 1);
    MongoCollection<BsonDocument> items = Mongo.database().collection('cache');
    Stopwatch time = Stopwatch()..start();
    while (await items.countDocuments(BsonDocument()) > 2) {
      expect(time.elapsed.inSeconds, lessThan(20));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(await cache.has('later'), isTrue);
    expect(await cache.has('forever'), isTrue);
  });
}
