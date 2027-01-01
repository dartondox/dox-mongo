# dox_mongo_driver

A MongoDB driver in pure Dart. It uses one connection pool for all isolates of a process.

This package is the driver only. For typed models and a query builder, use `dox_mongo`.

The driver is not complete. It connects to one server, MongoDB 7.0 or newer. Replica sets, `mongodb+srv://` and transactions do not work yet.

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

The driver opens connections when it needs them. The option `maxPoolSize` is the limit for the process. Its default value is 100. The driver stops a connect after 15 seconds, also if `connectTimeoutMS` is longer.

To use TLS, add `tls=true`. If your server has a private certificate authority, also add `tlsCAFile=/path/to/ca.pem`.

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

Send the `handle` of the client to the other isolate. All isolates then share the connections.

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
