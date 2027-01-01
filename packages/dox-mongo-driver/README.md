# dox_mongo_driver

A MongoDB driver in pure Dart. It uses one connection pool for all isolates of a process.

This package is the driver only. For typed models and a query builder, use `dox_mongo`.

The driver connects to one server or to a replica set, MongoDB 7.0 or newer. It does not support sharded clusters.

## Install

```bash
dart pub add dox_mongo_driver
```

## Connect

```dart
import 'package:dox_mongo_driver/dox_mongo_driver.dart';

Future<void> main() async {
  MongoClient client = MongoClient.open(
    'mongodb://app:secret@localhost:27017/blog?authSource=admin',
  );
  MongoCollection<BsonDocument> posts =
      client.database('blog').collection('posts');

  await posts.insertOne(BsonDocument()..setString('title', 'Hello'));
  client.close();
}
```

A password can contain the characters `@`, `:`, `/`, `?`, `#`, `%` or `&`. Percent-encode these characters in the connection string. For example, write `p%40ss` for the password `p@ss`. The function `Uri.encodeComponent` does this for you.

The driver opens connections when it needs them. The option `maxPoolSize` is the limit of the process for the commands on each server. Its default value is 100. Change streams have a second pool with the same limit. The driver stops a connect after 15 seconds, also if `connectTimeoutMS` is longer.

To use TLS, add `tls=true`. If your server has a private certificate authority, also add `tlsCAFile=/path/to/ca.pem`.

## Connect to a replica set

Write the members in the connection string, and the name of the set:

```dart
MongoClient client = MongoClient.open(
  'mongodb://app:secret@db1:27017,db2:27017,db3:27017/blog'
  '?authSource=admin&replicaSet=rs0',
);
```

One member is sufficient, because the driver gets the other members from it. If you write more members, your app can also start when one of them is down.

For a `mongodb+srv://` connection string, the driver gets the members from DNS.

### When the primary stops

The commands wait until the replica set has a new primary. Then the driver continues with the new primary. Your app does not have to open the client again.

If there is no primary after 30 seconds, the command fails with a `MongoConnectionException`. The error shows the state of each server. To change the time, set `serverSelectionTimeoutMS`.

The driver sends a read or a write again one time after a connection error. The server does a repeated write only one time. The driver does not repeat `updateMany`, `deleteMany` and `runCommand` after a connection error. If the server has too much load, the driver waits a short time and tries a maximum of two more times. To stop this, set `retryReads=false` or `retryWrites=false`.

### Read from a secondary

By default, all reads go to the primary. To read from a secondary, add `readPreference=secondaryPreferred`. A secondary can have old data. To read your own writes there, use a session.

## Write

```dart
BsonDocument filter = BsonDocument()..setString('title', 'Hello');
BsonDocument views = BsonDocument()..setInt('views', 1);

await posts.insertMany(<BsonDocument>[
  BsonDocument()..setString('title', 'One'),
  BsonDocument()..setString('title', 'Two'),
]);
await posts.updateOne(filter, BsonDocument()..setDocument(r'$inc', views));
await posts.deleteOne(filter);
```

To send different writes in one call, use `bulkWrite`. Do not change the documents until the call ends.

The driver does not support the write concern `w=0`.

## Read

```dart
BsonDocument? post = await posts.findOne(filter);

await for (BsonDocument post in posts.find(
  BsonDocument(),
  sort: BsonDocument()..setInt('title', 1),
  limit: 20,
)) {
  print(post.getString('title'));
}
```

`find` and `aggregate` give a `MongoCursor`. The cursor is a stream, and it reads the rows in batches. To get all the rows in a list, call `toList()`.

## Get changes as they occur

`watch()` gives a stream with each change in a collection. Use it to update a cache or a live page without a timer. It is possible only on a replica set.

```dart
await for (MongoChange<BsonDocument> change in posts.watch()) {
  print('${change.operationType.name} ${change.documentKey}');
}
```

To get the changes of all collections, call `watch()` on the database or on the client.

An update has only the changed fields. To get the full document also, set `fullDocument`:

```dart
MongoChangeStream<BsonDocument> stream = posts.watch(
  fullDocument: MongoFullDocument.updateLookup,
);
```

When the connection breaks or the primary stops, the stream continues automatically. You get each change one time, in the correct order.

To read the documents first and miss no change, listen to the stream. Then wait for `stream.ready` before you read the documents.

### Continue after a restart

The `resumeToken` shows the position of the stream. Store it after each change, and give it to the next stream:

```dart
String token = stream.resumeToken!.toExtendedJson();

MongoChangeStream<BsonDocument> next = posts.watch(
  startAfter: BsonDocument.fromExtendedJson(token),
);
```

If the codec cannot read a document, the stream ends with an error. The `resumeToken` is then that of the bad change, so the next stream continues after it.

### Connections of the streams

Each stream uses one connection while it waits. The streams have their own pool, so they do not stop your other commands. This pool also has a maximum of `maxPoolSize` connections for each server. If you have more streams than that, the streams take turns. Each turn can take one `maxAwaitTime`, so a change can come many seconds late. Thus, do not open one stream for each user. Open one stream and send its changes to all users. If you must have many streams, increase `maxPoolSize`.

## Use a transaction

The writes in a transaction all occur together, or none of them occurs. A transaction is possible only on a replica set.

```dart
await client.transaction((MongoSession session) async {
  await accounts.updateOne(from, take, session: session);
  await accounts.updateOne(to, give, session: session);
});
```

Give the `session` to each command. A command without the session is not a part of the transaction.

If your function throws an error, the driver aborts the transaction. You then get the same error.

Your function can run more than one time. For example, this occurs when a different transaction changed the same document. Thus, do not send an email or change a variable of your app in the function.

To control each step, use `startTransaction`, `commitTransaction` and `abortTransaction` of a session.

## Read your own writes

In a session, each read sees the writes before it. This is also true for a read from a secondary.

```dart
MongoSession session = client.startSession();
await posts.insertOne(post, session: session);
await posts.findOne(filter, session: session);
await session.end();
```

For this, set `readConcernLevel=majority` and `w=majority` in the connection string. Use a session for one command at a time.

## Use your own classes

A `BsonCodec` reads and writes the objects of your app. The driver then makes no `BsonDocument` for each row.

```dart
final class Post {
  Post(this.title);

  final String title;
}

final class PostCodec implements BsonCodec<Post> {
  const PostCodec();

  @override
  Post read(BsonReader reader) {
    String title = '';
    while (reader.next()) {
      if (reader.name == 'title') title = reader.readString();
    }
    return Post(title);
  }

  @override
  void write(BsonWriter writer, Post value) =>
      writer.writeString('title', value.title);
}
```

```dart
MongoCollection<Post> typed = posts.withCodec(const PostCodec());
await typed.insertOne(Post('Hello'));
```

## Use the pool in other isolates

Send the `handle` of the client to the other isolate. All isolates then share the connections. Keep the first isolate alive, and do not close its client while other isolates use it. Close the client before its isolate ends. If you do not, its pools stay until the process ends.

```dart
MongoClient client = MongoClient.fromHandle(handle);
```

## Errors

Each error of the driver is a `MongoException`. The subclasses show the cause:

| Class | Cause |
| --- | --- |
| `MongoServerException` | The server refused the command. Read `code` and `codeName`. |
| `MongoWriteException` | One or more writes failed. Read `errors` and `result`. |
| `MongoBulkException` | A `bulkWrite` or an `insertMany` stopped after a part of the writes. Read `cause` and `result`. |
| `MongoConnectionException` | The driver cannot connect, or the connection broke. |
| `MongoTimeoutException` | The server did not answer in time. |
| `MongoCancelledException` | Your app stopped the command. |
| `BsonException` | The data is not valid BSON. |

An incorrect argument gives an `ArgumentError`.

```dart
try {
  await posts.insertOne(post);
} on MongoWriteException catch (e) {
  if (e.isDuplicateKey) print('This post exists already.');
}
```

The default time limit for a command is 300 seconds. To change it, set `requestTimeout` in `MongoClient.open`.

To stop a command, give it a `MongoCancelToken` and call `cancel()`. The server stops a read. It does not stop a write. If you cancel the start of a `find`, its cursor can stay open until the server closes it.
