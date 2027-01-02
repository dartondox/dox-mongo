# dox_mongo_cache

A MongoDB store for [dox_cache](https://pub.dev/packages/dox_cache). It keeps cache items, locks and sessions in a collection of your database. All servers that use the same database share them.

It uses the [dox_mongo](https://pub.dev/packages/dox_mongo) connection of your app. It works on one server and on a replica set.

## Install

```bash
dart pub add dox_mongo_cache dox_mongo
```

## Set up the store

Register the driver in the provider that opens the MongoDB connection. The [dox_mongo README](https://pub.dev/packages/dox_mongo) shows how to write `mongoConfig`:

```dart
import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';

class MongoProvider extends DoxProvider {
  @override
  void setup() {
    Mongo.open(mongoConfig);
    Dox().cache.extend(
      'mongo',
      MongoCacheDriverFactory(Dox().cache.config.encrypter),
    );
  }

  @override
  void shutdown() => Mongo.close();
}
```

Then add the store to the cache config of your app:

```dart
CacheConfig cache = CacheConfig(
  defaultStore: 'mongo',
  stores: <String, Map<String, dynamic>>{
    'mongo': <String, dynamic>{'driver': 'mongo'},
  },
);
```

A migration is not necessary. The store makes the collection and its index.

### If the connection string has a `readPreference`

With a `readPreference`, a read can go to a server that does not have the last write. Then a new session can be missing, and items of a flushed tag can come back. Open a second connection without this option for the cache:

```dart
Mongo.open(mongoConfig);
Mongo.open(
  const MongoConfig(
    name: 'cache',
    url: 'mongodb://db1,db2,db3/blog?replicaSet=rs0',
  ),
);
```

Give its name to the store:

```dart
'mongo': <String, dynamic>{'driver': 'mongo', 'connection': 'cache'},
```

## Use the cache

```dart
await Cache().put('name', 'Aye', duration: const Duration(minutes: 5));
String? name = await Cache().get('name');

int visits = await Cache().increment('visits');

List<dynamic> posts = await Cache().remember(
  'posts',
  const Duration(minutes: 5),
  loadPosts,
);
```

Use tags to remove a group of items:

```dart
await Cache().tag('users').put('u1', 'Aye');
await Cache().tag('users').flush();
```

## Use a lock

Only one caller on all servers can hold a lock. The lock ends after its time, also if the server stops.

```dart
CacheLock lock = Cache().lock('report', const Duration(seconds: 30));
if (await lock.get()) {
  try {
    await makeReport();
  } finally {
    await lock.release();
  }
}
```

## Keep sessions in MongoDB

Set the store in your `AppConfig`:

```dart
session: SessionConfig(driver: 'cache', store: 'mongo'),
```

## Limit requests on all servers

With the `store` option, all servers use the same count:

```dart
RateLimit(max: 60, per: const Duration(minutes: 1), store: 'mongo')
```

## Options

```dart
'mongo': <String, dynamic>{
  'driver': 'mongo',
  'collection': 'cache',
  'connection': 'default',
  'prefix': 'app:',
  'encrypt': true,
},
```

| Option | Function | Default |
|---|---|---|
| `collection` | The name of the collection | `cache` |
| `connection` | The `name` of a `MongoConfig` | `default` |
| `prefix` | The start of each key. Use a different prefix for each app. | `dox_cache:` |
| `encrypt` | Encrypts the values with the key of the app. Integers stay plain, because the server counts with them. | `false` |

## Data in the collection

| Field | Content |
|---|---|
| `_id` | The prefix and the key |
| `value` | The value as JSON text, or a number for an integer |
| `expires_at` | The end of the item. An item without this field does not expire. |

MongoDB deletes expired items automatically. One item can have a maximum of 16 MB.

The end of an item comes from the clock of your server. Keep the clocks of your servers in sync, for example with NTP.

## Transactions

Cache calls in `Mongo.transaction()` are not a part of the transaction. Other servers see a lock or a count immediately. If the transaction stops, the cache keeps its changes.
