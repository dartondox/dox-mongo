import 'dart:convert';

import 'package:dox_cache/dox_cache.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'support/cache_contract.dart';
import 'support/driver_harness.dart';

/// A clock that only moves when told. It starts far in the future, so that the
/// server itself never deletes an item of a test.
class FakeClock extends CacheClock {
  DateTime _now = DateTime.utc(2100);

  @override
  DateTime now() => _now;

  void advance(Duration duration) => _now = _now.add(duration);
}

/// A fake encrypter: base64 of the key and the text.
class TestEncrypter implements CacheEncrypter {
  const TestEncrypter();

  @override
  String encrypt(String text) => base64Encode(utf8.encode('k|$text'));

  @override
  String decrypt(String text) {
    String plain = utf8.decode(base64Decode(text));
    if (!plain.startsWith('k|')) throw const FormatException('wrong key');
    return plain.substring(2);
  }
}

class MongoHarness implements DriverHarness {
  MongoHarness(this.encrypter);

  final CacheEncrypter? encrypter;
  FakeClock clock = FakeClock();

  @override
  String get name => encrypter == null ? 'mongo' : 'mongo, encrypted';

  @override
  bool get supportsLocks => true;

  @override
  Future<CacheDriver> create() async {
    clock = FakeClock();
    await clear();
    return MongoCacheDriver(clock: clock, encrypter: encrypter);
  }

  @override
  Future<void> advance(Duration duration) async => clock.advance(duration);

  @override
  Future<void> close() async {}
}

MongoCollection<BsonDocument> documents() =>
    Mongo.database().collection('cache');

Future<void> clear() async => documents().deleteMany(BsonDocument());

Future<int> count() => documents().countDocuments(BsonDocument());

void main() {
  // one server alone has no sessions and no retries of a write
  for (bool isReplicaSet in <bool>[false, true]) {
    group(isReplicaSet ? 'replica set |' : 'one server |', () {
      setUpAll(() => MongoTestServer.open('cache', isReplicaSet: isReplicaSet));
      tearDownAll(Mongo.close);
      tests();
    });
  }
}

void tests() {
  runCacheContract(MongoHarness(null));
  runCacheContract(MongoHarness(const TestEncrypter()));

  group('driver |', () {
    late FakeClock clock;
    late MongoCacheDriver driver;

    setUp(() async {
      await clear();
      clock = FakeClock();
      driver = MongoCacheDriver(clock: clock);
    });

    test('a document has the prefixed key, JSON text and a date', () async {
      await driver.put('a', <String, dynamic>{'b': 1}, Duration(seconds: 10));
      BsonDocument document = (await documents().findOne(BsonDocument()))!;
      expect(document.names, <String>['_id', 'value', 'expires_at']);
      expect(document.getString('_id'), 'dox_cache:a');
      expect(document.getString('value'), '{"b":1}');
      expect(
        document.getDateTime('expires_at'),
        clock.now().add(Duration(seconds: 10)),
      );
      await driver.put('a', 5, null);
      document = (await documents().findOne(BsonDocument()))!;
      expect(document.names, <String>['_id', 'value']);
      expect(document.getInt('value'), 5);
      expect(await driver.getRaw('a'), '5');
    });

    test('the first write with a ttl makes the index', () async {
      await documents().drop();
      MongoCacheDriver fresh = MongoCacheDriver(clock: clock);
      await fresh.put('a', 1, null);
      expect(await documents().listIndexes(), hasLength(1));
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 10; i++) fresh.put('$i', 1, Duration(days: 1)),
      ]);
      BsonDocument index = (await documents().listIndexes()).last;
      expect('${index.getDocument('key')}', '{"expires_at":1}');
      expect(index.getInt('expireAfterSeconds'), 0);
    });

    test('a failed index goes to the caller, the next write tries', () async {
      await documents().drop();
      await documents().createIndexes(<MongoIndex>[
        MongoIndex(BsonDocument()..setInt('expires_at', 1)),
      ]);
      MongoCacheDriver fresh = MongoCacheDriver(clock: clock);
      Duration day = Duration(days: 1);
      await expectLater(
        fresh.put('a', 1, day),
        throwsA(isA<MongoServerException>()),
      );
      await documents().dropIndex('expires_at_1');
      await fresh.put('a', 1, day);
      expect(await documents().listIndexes(), hasLength(2));
    });

    test('an index of the app that deletes expired items is fine', () async {
      BsonDocument keys = BsonDocument()..setInt('expires_at', 1);
      for (String? name in <String?>[null, 'mine']) {
        await documents().drop();
        await documents().createIndexes(<MongoIndex>[
          // not sparse with the usual name, or the same with another name:
          // the server refuses ours for both
          MongoIndex(
            keys,
            name: name,
            sparse: name != null,
            expireAfter: Duration(hours: 1),
          ),
        ]);
        MongoCacheDriver fresh = MongoCacheDriver(clock: clock);
        await fresh.put('a', 1, Duration(days: 1));
        expect(await fresh.touch('a', Duration(days: 2)), isTrue);
        expect(await documents().listIndexes(), hasLength(2));
      }
      await documents().drop();
    });

    test('the error of a duplicate key does not show the key', () async {
      // with this index, a second item with the same value never works
      await documents().createIndexes(<MongoIndex>[
        MongoIndex(BsonDocument()..setInt('value', 1), unique: true),
      ]);
      addTearDown(documents().drop);
      await driver.put('first', 1, null);
      Matcher error = throwsA(
        isA<MongoException>().having(
          (MongoException e) => '$e',
          'text',
          allOf(contains('duplicate key'), isNot(contains('secret'))),
        ),
      );
      await expectLater(driver.put('secret', 1, null), error);
      await expectLater(driver.increment('secret', 1), error);
    });

    test('a value over 16 MB is a clear error', () async {
      Matcher error = throwsA(
        isA<ArgumentError>().having(
          (ArgumentError e) => '${e.message}',
          'message',
          allOf(contains('16 MB'), isNot(contains('secret'))),
        ),
      );
      String big = 'x' * (16 * 1024 * 1024);
      await expectLater(driver.put('secret', big, null), error);
      await expectLater(driver.add('secret', big, null), error);
      await expectLater(
        driver.putMany(<String, Object?>{'secret': big}, null),
        error,
      );
      // 3 bytes for each character
      await expectLater(driver.put('secret', '高' * 5600000, null), error);
      expect(await count(), 0);
      // the biggest value: two quotes, the key and the room for the fields
      int room = 16 * 1024 * 1024 - 64 - 3 * 'dox_cache:secret'.length - 2;
      await driver.put('secret', 'x' * room, Duration(days: 1));
      expect(await driver.get('secret'), 'x' * room);
      expect(await driver.add('secret', 'x' * room, null), isFalse);
      await expectLater(driver.put('secret', 'x' * (room + 1), null), error);
    });

    test('two callers write, add and count a new key at once', () async {
      MongoCacheDriver other = MongoCacheDriver(clock: clock);
      for (int round = 0; round < 40; round++) {
        await Future.wait(<Future<void>>[
          for (int i = 0; i < 12; i++)
            (i.isEven ? driver : other).putMany(<String, Object?>{
              'p$round': i,
              'q$round': i,
            }, null),
        ]);
        List<int> counts = await Future.wait(<Future<int>>[
          for (int i = 0; i < 12; i++)
            (i.isEven ? driver : other).increment('i$round', 1),
        ]);
        expect(counts.toSet(), <int>{for (int i = 1; i <= 12; i++) i});
      }
    });

    test('increment and pull at once lose nothing', () async {
      int pulled = 0;
      for (int round = 0; round < 40; round++) {
        List<Object?> results = await Future.wait(<Future<Object?>>[
          for (int i = 0; i < 12; i++)
            i.isEven ? driver.increment('ip', 1) : driver.pull('ip'),
        ]);
        for (int i = 1; i < 12; i += 2) {
          pulled += results[i] as int? ?? 0;
        }
      }
      expect(pulled + (await driver.get('ip') as int? ?? 0), 40 * 6);
    });

    test('add and pull at once: each value goes to one caller', () async {
      int added = 0;
      int pulled = 0;
      for (int round = 0; round < 40; round++) {
        List<Object?> results = await Future.wait(<Future<Object?>>[
          for (int i = 0; i < 12; i++)
            i.isEven ? driver.add('ap', i, null) : driver.pull('ap'),
        ]);
        for (int i = 0; i < 12; i++) {
          if (i.isEven && results[i] == true) added++;
          if (i.isOdd && results[i] != null) pulled++;
        }
      }
      expect(added, pulled + (await driver.has('ap') ? 1 : 0));
    });

    test('parallel increments of an expired key all count', () async {
      await driver.put('hits', 100, Duration(seconds: 1));
      clock.advance(Duration(seconds: 2));
      List<int> results = await Future.wait(<Future<int>>[
        for (int i = 0; i < 20; i++) driver.increment('hits', 1),
      ]);
      expect(results.toSet(), hasLength(20));
      expect(await driver.get('hits'), 20);
    });

    test('flush with a non-ASCII prefix, and in another case', () async {
      List<MongoCacheDriver> stores = <MongoCacheDriver>[
        for (String prefix in <String>['a_b', 'A_B', 'é', 'e', '日本', '日'])
          MongoCacheDriver(prefix: prefix, clock: clock),
      ];
      for (MongoCacheDriver store in stores) {
        await store.put('keep', store.prefix, null);
      }
      for (int i = 0; i < stores.length; i += 2) {
        await stores[i].flush();
      }
      expect(await count(), 3);
      for (int i = 1; i < stores.length; i += 2) {
        expect(await stores[i].get('keep'), stores[i].prefix);
      }
    });

    test('encrypt: values are secret, a plain int stays plain', () async {
      MongoCacheDriver secret = MongoCacheDriver(
        clock: clock,
        encrypter: const TestEncrypter(),
      );
      await secret.put('user', <String, dynamic>{'name': 'ann'}, null);
      await secret.put('hits', 3, null);
      List<BsonDocument> all = await documents()
          .find(BsonDocument(), sort: BsonDocument()..setInt('_id', 1))
          .toList();
      expect(all.first.getInt('value'), 3);
      expect(
        all.last.getString('value'),
        const TestEncrypter().encrypt('{"name":"ann"}'),
      );
      expect(await secret.get('user'), <String, dynamic>{'name': 'ann'});
      // not encrypted with this key: a miss
      await driver.put('user', 'plain', null);
      expect(await secret.get('user'), isNull);
      expect(await secret.has('user'), isFalse);
    });

    test('a store of CacheManager reads all options', () async {
      CacheManager manager = CacheManager(
        const CacheConfig(
          defaultStore: 'mongo',
          encrypter: TestEncrypter(),
          stores: <String, Map<String, dynamic>>{
            'mongo': <String, dynamic>{'driver': 'mongo'},
            'other': <String, dynamic>{
              'driver': 'mongo',
              'collection': 'other_cache',
              'connection': 'second',
              'prefix': 'app',
              'encrypt': true,
            },
          },
        ),
      );
      manager.extend(
        'mongo',
        MongoCacheDriverFactory(manager.config.encrypter),
      );
      await manager.store().put('a', 'b');
      expect(await manager.store().get('a'), 'b');
      MongoCacheDriver other =
          manager.store('other').driver as MongoCacheDriver;
      expect(other.collection, 'other_cache');
      expect(other.connection, 'second');
      expect(other.prefix, 'app:');
      expect(other.encrypter, isNotNull);
      await expectLater(other.get('a'), throwsStateError);
      // the connection belongs to the app
      await manager.close();
      expect(await driver.get('a'), 'b');
    });

    test('keys A and a are two entries', () async {
      await driver.put('A', 1, null);
      await driver.put('a', 2, null);
      expect(await driver.get('A'), 1);
      expect(await driver.get('a'), 2);
      expect(await driver.add('a', 3, null), isFalse);
      expect(await count(), 2);
    });

    test('flush with an empty prefix throws', () async {
      MongoCacheDriver empty = MongoCacheDriver(prefix: '');
      await empty.put('a', 1, null);
      await expectLater(empty.flush(), throwsStateError);
      expect(await empty.get('a'), 1);
    });

    test('release of an expired lock is false', () async {
      CacheLock lock = driver.lock('job', Duration(seconds: 1));
      expect(await lock.get(), isTrue);
      clock.advance(Duration(seconds: 2));
      expect(await lock.release(), isFalse);
      expect(await driver.lock('job', Duration(seconds: 1)).get(), isTrue);
    });

    test('a lock owner in another case can not release', () async {
      CacheLock lock = driver.lock('job', Duration(seconds: 5), 'abc');
      expect(await lock.get(), isTrue);
      CacheLock other = driver.lock('job', Duration(seconds: 5), 'ABC');
      expect(await other.release(), isFalse);
      expect(await lock.release(), isTrue);
    });

    test('many with more keys than one batch has', () async {
      List<String> keys = <String>[for (int i = 0; i < 1200; i++) 'k$i'];
      await driver.putMany(<String, Object?>{'k3': 3, 'k1100': 1100}, null);
      Map<String, dynamic> values = await driver.many(keys);
      expect(values, hasLength(1200));
      expect(values['k3'], 3);
      expect(values['k1100'], 1100);
      expect(values['k5'], isNull);
    });

    test('many with the same key twice', () async {
      await driver.put('a', 1, null);
      expect(await driver.many(<String>['a', 'a', 'b']), <String, dynamic>{
        'a': 1,
        'b': null,
      });
    });

    test('putMany writes all values', () async {
      await driver.putMany(<String, Object?>{
        'a': 1,
        'b': 'two',
      }, Duration(seconds: 1));
      expect(await driver.get('b'), 'two');
      clock.advance(Duration(seconds: 2));
      expect(await driver.get('a'), isNull);
    });

    test('add replaces an expired document', () async {
      await driver.put('once', 'old', Duration(seconds: 1));
      clock.advance(Duration(seconds: 2));
      expect(await driver.add('once', 'new', null), isTrue);
      expect(await driver.get('once'), 'new');
      expect(await count(), 1);
    });

    test('parallel add of an expired document: only one wins', () async {
      await driver.put('once', 'old', Duration(seconds: 1));
      clock.advance(Duration(seconds: 2));
      List<bool> results = await Future.wait(<Future<bool>>[
        for (int i = 0; i < 10; i++) driver.add('once', i, null),
      ]);
      expect(results.where(_isTrue), hasLength(1));
      int winner = results.indexOf(true);
      expect(await driver.get('once'), winner);
    });

    test('two lock owners race: only one gets the lock', () async {
      MongoCacheDriver other = MongoCacheDriver(clock: clock);
      List<CacheLock> locks = <CacheLock>[
        for (int i = 0; i < 10; i++)
          (i.isEven ? driver : other).lock('job', Duration(seconds: 5)),
      ];
      List<bool> taken = await Future.wait(<Future<bool>>[
        for (CacheLock lock in locks) lock.get(),
      ]);
      expect(taken.where(_isTrue), hasLength(1));
      CacheLock winner = locks[taken.indexOf(true)];
      for (CacheLock lock in locks) {
        if (lock != winner) expect(await lock.release(), isFalse);
      }
      expect(await winner.release(), isTrue);
    });

    test('an expired lock is taken over by one owner only', () async {
      CacheLock first = driver.lock('job', Duration(seconds: 1));
      expect(await first.get(), isTrue);
      clock.advance(Duration(seconds: 2));
      List<CacheLock> locks = <CacheLock>[
        for (int i = 0; i < 10; i++) driver.lock('job', Duration(seconds: 5)),
      ];
      List<bool> taken = await Future.wait(<Future<bool>>[
        for (CacheLock lock in locks) lock.get(),
      ]);
      expect(taken.where(_isTrue), hasLength(1));
      // the old owner can not free the lock of the new owner
      expect(await first.release(), isFalse);
    });

    test('parallel increments all count', () async {
      await Future.wait(<Future<int>>[
        for (int i = 0; i < 20; i++) driver.increment('hits', 1),
      ]);
      expect(await driver.get('hits'), 20);
    });

    test('increment of an expired key starts at 0 with no ttl', () async {
      await driver.put('hits', 5, Duration(seconds: 1));
      clock.advance(Duration(seconds: 2));
      expect(await driver.increment('hits', 1), 1);
      clock.advance(Duration(days: 1));
      expect(await driver.get('hits'), 1);
    });

    test('increment of a live key keeps its ttl', () async {
      await driver.put('hits', 5, Duration(seconds: 10));
      expect(await driver.increment('hits', 2), 7);
      expect(await driver.increment('hits', -9), -2);
      clock.advance(Duration(seconds: 9));
      expect(await driver.get('hits'), -2);
      clock.advance(Duration(seconds: 2));
      expect(await driver.get('hits'), isNull);
    });

    test('increment of a missing key starts at 0 with no ttl', () async {
      expect(await driver.increment('hits', -3), -3);
      clock.advance(Duration(days: 1));
      expect(await driver.get('hits'), -3);
    });

    test('increment keeps big ints exact', () async {
      int big = 9007199254740993; // 2^53 + 1, not exact as a double
      await driver.put('big', big, null);
      expect(await driver.increment('big', 1), big + 1);
      expect(await driver.get('big'), big + 1);
    });

    test('increment of a value that is not an int throws', () async {
      for (Object? value in <Object?>[
        '5',
        '-5',
        1.5,
        true,
        null,
        <int>[1],
      ]) {
        await driver.put('v', value, null);
        await expectLater(driver.increment('v', 1), throwsStateError);
        expect(await driver.get('v'), value);
        expect(await driver.has('v'), value != null);
      }
    });

    test('increment with an encrypter', () async {
      MongoCacheDriver secret = MongoCacheDriver(
        clock: clock,
        encrypter: const TestEncrypter(),
      );
      await secret.put('text', 'abc', null);
      await expectLater(secret.increment('text', 1), throwsStateError);
      expect(await secret.get('text'), 'abc');
      await secret.put('hits', 7, Duration(seconds: 10));
      expect(await secret.increment('hits', 1), 8);
      expect(await secret.get('hits'), 8);
    });

    test('increment past the 64-bit limit throws, keeps the value', () async {
      int max = 0x7FFFFFFFFFFFFFFF;
      int min = -max - 1;
      await driver.put('max', max, null);
      await expectLater(driver.increment('max', 1), throwsA(anything));
      expect(await driver.get('max'), max);
      await driver.put('min', min, null);
      await expectLater(driver.increment('min', -1), throwsA(anything));
      expect(await driver.get('min'), min);
      // up to the limit is fine
      await driver.put('near', max - 1, null);
      expect(await driver.increment('near', 1), max);
    });

    test('increment of an expired value that is not an int', () async {
      await driver.put('v', 'text', Duration(seconds: 1));
      clock.advance(Duration(seconds: 2));
      expect(await driver.increment('v', 4), 4);
      expect(await count(), 1);
    });

    test('add does not touch a live document', () async {
      await driver.put('a', 'old', Duration(seconds: 10));
      expect(await driver.add('a', 'new', null), isFalse);
      clock.advance(Duration(seconds: 11));
      expect(await driver.get('a'), isNull);
    });

    test('pull of an expired document gives null and leaves it', () async {
      await driver.put('a', 1, Duration(seconds: 1));
      clock.advance(Duration(seconds: 2));
      expect(await driver.pull('a'), isNull);
      expect(await count(), 1);
      expect(await driver.pull('missing'), isNull);
    });

    test('touch of a missing or expired key is false', () async {
      expect(await driver.touch('none', Duration(seconds: 5)), isFalse);
      await driver.put('a', 1, Duration(seconds: 1));
      clock.advance(Duration(seconds: 2));
      expect(await driver.touch('a', Duration(seconds: 5)), isFalse);
      expect(await driver.get('a'), isNull);
    });

    test('touch that sets the same expiry time is true', () async {
      await driver.put('forever', 1, null);
      expect(await driver.touch('forever', null), isTrue);
      await driver.put('a', 1, Duration(seconds: 5));
      expect(await driver.touch('a', Duration(seconds: 5)), isTrue);
      expect(await driver.touch('a', null), isTrue);
      clock.advance(Duration(days: 1));
      expect(await driver.get('a'), 1);
    });

    test('flush deletes only documents of this prefix', () async {
      MongoCacheDriver like = MongoCacheDriver(prefix: 'doxXcache:');
      MongoCacheDriver longer = MongoCacheDriver(prefix: 'dox_cache2');
      await driver.put('a', 1, null);
      await like.put('a', 2, null);
      await longer.put('a', 3, null);
      await driver.flush();
      expect(await driver.get('a'), isNull);
      expect(await like.get('a'), 2);
      expect(await longer.get('a'), 3);
    });
  });
}

bool _isTrue(bool value) => value;
