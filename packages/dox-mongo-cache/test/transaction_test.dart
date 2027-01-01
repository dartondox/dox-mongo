import 'package:dox_cache/dox_cache.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';

/// Cache calls in a `Mongo.transaction()` of the app are not a part of it.
void main() {
  // with one connection, a call that waits for another one never ends
  setUpAll(() async {
    String url = await MongoTestServer.open('transactions', isReplicaSet: true);
    Mongo.open(MongoConfig(url: '$url?maxPoolSize=1'));
    await Mongo.database().createCollection('orders');
  });
  tearDownAll(Mongo.close);

  test('a rollback keeps the cache, and others see it at once', () async {
    CacheStore cache = CacheStore(MongoCacheDriver());
    CacheStore other = CacheStore(MongoCacheDriver());
    MongoCollection<BsonDocument> orders = Mongo.database().collection(
      'orders',
    );
    const Duration minute = Duration(minutes: 1);
    await expectLater(
      Mongo.transaction(() async {
        await orders.insertOne(BsonDocument(), session: Mongo.session());
        // the first call makes the collection and the index
        CacheLock lock = cache.lock('job', minute);
        expect(await lock.get(), isTrue);
        expect(await other.lock('job', minute).get(), isFalse);
        expect(await cache.add('limit', 0, minute), isTrue);
        // a duplicate key does not abort the transaction
        expect(await cache.add('limit', 0, minute), isFalse);
        expect(await cache.increment('limit'), 1);
        expect(await other.increment('limit'), 2);
        await cache.put('a', 'b', minute);
        expect(await cache.get('a'), 'b');
        await orders.insertOne(BsonDocument(), session: Mongo.session());
        throw StateError('rollback');
      }),
      throwsStateError,
    );
    expect(await orders.countDocuments(BsonDocument()), 0);
    expect(await other.get('a'), 'b');
    expect(await other.get('limit'), 2);
    expect(await other.lock('job', minute).get(), isFalse);

    await Mongo.transaction(() async {
      await orders.insertOne(BsonDocument(), session: Mongo.session());
      expect(await cache.add('limit', 0, minute), isFalse);
    });
    expect(await orders.countDocuments(BsonDocument()), 1);
  });
}
