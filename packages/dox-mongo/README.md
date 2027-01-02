# dox_mongo

MongoDB models for [Dox](https://dartondox.dev). You write a class, and you get typed queries for its fields. If a value has the wrong type, the code does not compile.

It works with MongoDB 7.0 or newer.

## Install

```bash
dart pub add dox_mongo dev:dox_mongo_builder dev:build_runner
```

## Connect

Put the connection string in the `config` folder:

```dart
import 'dart:io';

import 'package:dox_mongo/dox_mongo.dart';

/// All isolates of the process share one pool, so `maxPoolSize` in the URL is
/// the limit of the process.
MongoConfig mongoConfig = MongoConfig(
  url: Platform.environment['MONGO_URL'] ?? 'mongodb://localhost:27017/blog',
);
```

Open the connection in a provider. Dox finds the provider when you run the build.

```dart
/// Dox runs it in each isolate.
class MongoProvider extends DoxProvider {
  @override
  void setup() => Mongo.open(mongoConfig);

  @override
  void shutdown() => Mongo.close();
}
```

To use a second database, call `Mongo.open()` again with a different `name`. Then use `Post().withConnection('name')`. The connection stays on the object: after `post.withConnection('name')`, a `save()` of `post` goes to that database too.

## Write a model

A model is one collection. The file needs a `part` line, because the builder writes code for the class.

```dart
import 'package:dox_mongo/dox_mongo.dart';

part 'post.g.dart';

@MongoModel(collection: 'posts')
class Post extends PostGenerator {
  @Field()
  String? title;

  @Field()
  int? views;

  @Field()
  ObjectId? categoryId; // stored as category_id

  @Field()
  Author? author; // an embedded document

  @Field()
  List<String>? tags;
}

@Embedded()
class Author {
  const Author({required this.name, this.city});
  final String name;
  final String? city;
}
```

Then run the build:

```bash
dart run build_runner build
```

The build makes these classes:

- `PostGenerator` adds `id`, `createdAt` and `updatedAt`.
- `PostFields` has the typed fields for your queries.

A new field with a default, for example `int views = 0`, does not change the old documents. A query for `0` does not find them. Write the value in the old documents one time:

```dart
int filled = await Post()
    .whereNull(PostFields.views)
    .update(<Change<Post>>[PostFields.views.set(0)]);
```

The database has the field names in `snake_case`. To change one name, use `@Field(name: 'other')`. To keep a field out of the JSON, use `@Field(hidden: true)`.

## Save a document

`save()` adds a new document. If the document is in the database, `save()` sends only the changed fields.

```dart
Post post = Post()
  ..title = 'Hello'
  ..author = const Author(name: 'Aye', city: 'Yangon');
await post.save();

post.views = 101;
await post.save(); // sends only views and updated_at
```

An embedded document or a list goes as a whole when it changed.

If another request deleted the document, `save()` throws a `ModelNotFoundException`. Thus you do not lose a change without an error. In a Dox app, the answer is a 404.

To change a document only if it did not change before, add a condition to the model. The result is 0 when the condition is not true.

```dart
int taken = await post
    .where(PostFields.views, 0)
    .update(<Change<Post>>[PostFields.views.set(1)]);
```

## Find documents

```dart
Post? one = await Post().find(post.id!);

List<Post> posts = await Post()
    .where(PostFields.title, 'Hello')
    .whereOp(PostFields.views, Op.gt, 100)
    .where(PostFields.author.city, 'Yangon') // the path "author.city"
    .orderBy(PostFields.createdAt, 'desc')
    .get();

Post? first = await Post().where(PostFields.title, 'Hello').getFirst();

Post().where(PostFields.title, 5); // compile error
```

Each condition also has a form with `or`, for example `orWhere`.

| Method | Finds |
|---|---|
| `where(field, value)` | the same value |
| `whereOp(field, Op.gt, value)` | `eq`, `ne`, `gt`, `gte`, `lt`, `lte` |
| `whereIn(field, values)`, `whereNotIn` | one of the values, none of the values |
| `whereNull(field)`, `whereNotNull` | no value, a value |
| `whereContains(field, value)` | a list with this item |
| `whereGroup(...)` | conditions in parentheses |
| `whereRaw(document)` | a filter of MongoDB |

The type must be the same as in the model. For a `double` field, write `1.0` and not `1`. For an empty list, write its type, for example `<int>[]`.

Two conditions on a list of embedded documents can match two different items of the list.

A value is always data. Thus the input of a request cannot change the query. This is not true for `whereRaw`: do not put a document from a request in it.

### Add conditions in steps

A new `Post()` is one query. Each call adds to it.

```dart
Post query = Post();
if (title != null) query.where(PostFields.title, title);
List<Post> found = await query.get();
```

A model with an `id` is one document. There, `where()` gives a new query and does not change the model. An `update()` or a `delete()` of that query is only for the document of the model. A `get()` or a `count()` is for the full collection.

A `save()` gives a new model its `id`. Then the conditions from before are gone. Make a new `Post()` for the next query.

### Group conditions

```dart
List<Post> either = await Post()
    .whereNotNull(PostFields.author)
    .whereGroup((WhereGroup<Post> group) {
      group
          .where(PostFields.title, 'Hello')
          .orWhereContains(PostFields.tags, 'dart');
    })
    .get();
```

### Show pages

```dart
Pagination<Post> page = await Post().paginate(currentPage: 1, perPage: 10);
```

The JSON of a page has `total`, `per_page`, `last_page`, `current_page` and `data`.

### Read a large result

`get()` puts all documents in a list. `cursor()` gives them one by one, and uses less memory.

```dart
await for (Post post in Post().cursor()) {
  print(post.title);
}
```

### Read only some fields

Write an `@Embedded()` class with the fields that you need. The server sends only those fields. For the id of the document, write `@Field(name: '_id')` on an `ObjectId` field.

```dart
@Embedded()
class PostTitle {
  const PostTitle({required this.title, this.views = 0});
  final String title;
  final int views;
}
```

```dart
List<PostTitle> titles = await Post().getAs(const PostTitleCodec());
```

To return the rows from a controller, use `jsonList()` of the codec. It does not write the hidden fields. For one object, use `json()`.

```dart
Future<List<JsonWritable>> titles(DoxRequest req) async {
  const PostTitleCodec codec = PostTitleCodec();
  return codec.jsonList(await Post().getAs(codec));
}
```

### Find the model of a route

Bind the parameter of the route to the model. If there is no such document, the answer is a 404.

```dart
Route.bind<Post>('post', _post);

static Future<Post?> _post(String id) => Post().findByHex(id);
```

## Change many documents

`update()` changes all documents that the query finds, in one command. It gives the number of changed documents.

```dart
int changed = await Post()
    .where(PostFields.title, 'Hello')
    .update(<Change<Post>>[PostFields.views.set(0)]);
```

The server does `increment`, `push` and `pull`. Thus two requests at the same time do not remove the change of the other.

```dart
int liked = await Post()
    .where(PostFields.title, 'Hello')
    .update(<Change<Post>>[
      PostFields.views.increment(),
      PostFields.tags.push('dart'),
      PostFields.categoryId.unset(),
    ]);
```

`set()` on a field of an embedded document makes that document if it is not there. The new document has only that field. If the class needs more fields, set the full document.

To add a document when the query finds none, use `update(changes, upsert: true)`.

## Delete documents

```dart
await post.delete();
await Post().where(PostFields.title, 'Hello').delete();
```

A query needs a condition before `update()` or `delete()`. Thus you cannot change a full collection by mistake.

### Keep deleted documents

With `softDelete: true`, `delete()` only sets `deleted_at`. Queries then ignore the document.

```dart
@MongoModel(softDelete: true)
class Note extends NoteGenerator {
  @Field()
  String? text;
}
```

```dart
await note.delete(); // sets deleted_at
List<Note> deleted = await Note().onlyTrashed().get();
await note.restore();
```

`withTrash()` finds all documents. `forceDelete()` removes documents from the database, also those that are deleted already.

## Use a transaction

The writes in a transaction all occur together, or none of them occurs. A transaction is possible only on a replica set.

```dart
await Mongo.transaction(() async {
  Post current = await Post().findOrFail(post.id!);
  current.views = current.views! + 10;
  await current.save();
  await (Note()..text = 'Hello got 10 views').save();
});
```

All model queries in the function are a part of the transaction, also the queries in hooks. For a different connection, use `Mongo.transaction(body, connection: 'name')`. For a command of `Mongo.database()`, give it `session: Mongo.session()`.

- If the function throws an error, MongoDB keeps no writes, and you get the same error.
- If a query or an inner transaction fails, the full transaction stops, also when you catch the error.
- Write `await` before each query. A query that starts after the end of the function throws an error.
- Your function can run more than one time. For example, this occurs when a different transaction changed the same document. Thus, do not send an email or change a variable of your app in the function. Use `Mongo.afterCommit()` for that.
- Read a model in the function before you calculate with its values, or use `increment()`. If you read it before the function, a second run adds the 10 views again.

When a transaction stops, the models that it saved or deleted get their old state back. Thus you can save them again.

### Run code after the commit

Use `Mongo.afterCommit()` for work that must occur only if the transaction is successful, for example to send an email:

```dart
await Mongo.transaction(() async {
  Note note = Note()..text = 'Hello is popular';
  await note.save();
  await Mongo.afterCommit(() => sendEmail(note));
});
```

- The callbacks run in sequence after the commit. `Mongo.transaction()` waits for them.
- If the transaction stops, no callback runs. If the function runs again, only the callbacks of the last run apply.
- In an inner transaction, a callback waits for the commit of the outer transaction.
- Queries in a callback are not a part of the transaction.
- If a callback throws an error, the writes stay in the database and the other callbacks run. Then `Mongo.transaction()` throws the first error.
- Out of a transaction, the callback runs immediately.

For a different connection, use `Mongo.afterCommit(callback, connection: 'name')`.

## Get changes as they occur

`watch()` gives a stream with each change in the collection of the model. Use it to update a cache or a live page without a timer. It is possible only on a replica set.

```dart
await for (MongoChange<Post> change in Post().watch()) {
  print('${change.operationType.name} ${change.id}');
  print(change.fullDocument?.title);
}
```

`fullDocument` is the model after an insert or an update. A delete has only the `id`. A soft delete is an update.

When the connection breaks, the stream continues automatically. To continue after a restart of your app, store the `resumeToken` of the stream. Then give it to `watch(startAfter: token)`.

`watch()` has no conditions. Examine each change in the loop.

Each Dox isolate that calls `watch()` gets all changes. The streams use a second pool, which also has a maximum of `maxPoolSize` connections.

## Add indexes

Without an index, MongoDB reads the full collection for a query. Write the indexes in the model:

```dart
@override
List<ModelIndex<Post>> get indexes => <ModelIndex<Post>>[
  ModelIndex<Post>(<IndexKey<Post>>[PostFields.title.asc()], unique: true),
  ModelIndex<Post>(<IndexKey<Post>>[
    PostFields.author.city.asc(),
    PostFields.createdAt.desc(),
  ]),
];
```

Then make them in the database:

```dart
await Post().createIndexes();
```

Call `createIndexes()` one time for each release, before the new version starts. Do not call it in a provider, because a provider runs in each isolate. The call does not remove old indexes.

### Delete old documents automatically

With `expireAfter`, MongoDB deletes each document when its date is too old.

```dart
ModelIndex<Session>(
  <IndexKey<Session>>[SessionFields.lastSeen.asc()],
  expireAfter: const Duration(days: 7),
),
```

## Calculate values

The server calculates `count`, `sum`, `avg`, `min` and `max`. With `groupBy`, you get one result for each value of a field.

```dart
int? views = await Post().sum(PostFields.views);
List<Group<String, int>> cities = await Post()
    .groupBy(PostFields.author.city)
    .count();
```

These methods cannot read a field in a list of embedded documents. For such a field, use `aggregate()` with the stage `$unwind`.

For all other calculations, use `aggregate()` with the stages of MongoDB. The codec sets the type of the rows: a model, an `@Embedded()` class or `BsonDocument`.

```dart
List<BsonDocument> random = await Post()
    .where(PostFields.author.city, 'Yangon')
    .aggregate(<BsonDocument>[
      BsonDocument()
        ..setDocument(r'$sample', BsonDocument()..setInt('size', 1)),
    ], const BsonDocumentCodec());
```

## Run code when a model changes

Override a hook in the model: `onSaving`, `onSaved`, `onCreating`, `onCreated`, `onUpdating`, `onUpdated`, `onDeleting` or `onDeleted`. To stop the change, throw a `CancelModelEvent` in `onSaving`, `onCreating`, `onUpdating` or `onDeleting`.

In a hook, use a new `Post()` to change or delete other documents. The `where()` of the model itself is only for its own document.

Hooks run for one model. They do not run for the `update()` or `delete()` of a query.
