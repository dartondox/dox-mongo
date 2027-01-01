import 'dart:async';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:test/test.dart';

import 'models/others.dart';
import 'models/post.dart';
import 'mongo_server.dart';

/// The next event, with a time limit.
Future<MongoChange<M>> next<M>(StreamIterator<MongoChange<M>> changes) async {
  expect(await changes.moveNext().timeout(const Duration(seconds: 10)), isTrue);
  return changes.current;
}

void main() {
  late String url;

  setUpAll(
    () async => url = await MongoTestServer.open('watch', isReplicaSet: true),
  );
  tearDownAll(Mongo.close);

  test('the events of a model', () async {
    MongoChangeStream<Post> stream = Post().watch();
    StreamIterator<MongoChange<Post>> changes =
        StreamIterator<MongoChange<Post>>(stream);
    Future<MongoChange<Post>> first = next(changes);
    await stream.ready;
    Post post = Post()
      ..title = 'Hello'
      ..views = 1;
    await post.save();
    MongoChange<Post> change = await first;
    expect(change.operationType, MongoOperationType.insert);
    expect(change.id, post.id);
    expect(change.fullDocument!.title, 'Hello');
    expect(change.fullDocument!.exists, isTrue);

    post.views = 2;
    await post.save();
    change = await next(changes);
    expect(change.operationType, MongoOperationType.update);
    expect(change.fullDocument!.title, 'Hello');
    expect(change.fullDocument!.views, 2);
    expect(change.updateDescription!.updatedFields.getInt('views'), 2);

    await post.delete();
    change = await next(changes);
    expect(change.operationType, MongoOperationType.delete);
    expect(change.fullDocument, isNull);
    expect(change.id, post.id);

    // as an app that starts again
    BsonDocument token = BsonDocument.fromExtendedJson(
      stream.resumeToken!.toExtendedJson(),
    );
    await changes.cancel();
    await (Post()..title = 'Later').save();
    changes = StreamIterator<MongoChange<Post>>(
      Post().watch(startAfter: token),
    );
    expect((await next(changes)).fullDocument!.title, 'Later');
    await changes.cancel();
  });

  test('a document that the model can not read', () async {
    MongoChangeStream<Post> stream = Post().watch();
    StreamSubscription<MongoChange<Post>> listener = stream.listen(null);
    await stream.ready;
    BsonDocument token = stream.resumeToken!;
    await listener.cancel();
    await Mongo.database().collection('posts').insertMany(<BsonDocument>[
      for (String views in <String>['1', '"bad"', '3'])
        BsonDocument.fromExtendedJson('{"title":"v","views":$views}'),
    ]);
    stream = Post().watch(startAfter: token);
    StreamIterator<MongoChange<Post>> changes =
        StreamIterator<MongoChange<Post>>(stream);
    expect((await next(changes)).fullDocument!.views, 1);
    await expectLater(changes.moveNext(), throwsA(isA<MongoException>()));
    changes = StreamIterator<MongoChange<Post>>(
      Post().watch(startAfter: stream.resumeToken),
    );
    expect((await next(changes)).fullDocument!.views, 3);
    await changes.cancel();
  });

  test('a soft delete is an update, and only the changes', () async {
    MongoChangeStream<Note> stream = Note().watch(fullDocument: null);
    StreamIterator<MongoChange<Note>> changes =
        StreamIterator<MongoChange<Note>>(stream);
    Future<MongoChange<Note>> first = next(changes);
    await stream.ready;
    Note note = Note()..text = 'a';
    await note.save();
    await first;
    await note.delete();
    MongoChange<Note> change = await next(changes);
    expect(change.operationType, MongoOperationType.update);
    expect(change.fullDocument, isNull);
    expect(
      change.updateDescription!.updatedFields.contains('deleted_at'),
      isTrue,
    );
    await changes.cancel();
  });

  test('a model of another connection keeps it', () async {
    Mongo.open(MongoConfig(url: url, name: 'other', database: 'watch2'));
    Post other = Post()..withConnection('other');
    MongoChangeStream<Post> stream = other.watch();
    Future<MongoChange<Post>> first = stream.first;
    await stream.ready;
    await (Post()
          ..withConnection('other')
          ..title = 'There')
        .save();
    Post read = (await first).fullDocument!;
    read.title = 'Changed';
    await read.save();
    expect(
      (await Post().withConnection('other').find(read.id!))!.title,
      'Changed',
    );
  });

  test('no conditions, and not in a transaction', () async {
    for (QueryBuilder<Note> query in <QueryBuilder<Note>>[
      Note().where(NoteFields.text, 'a'),
      Note().limit(1),
      Note().offset(1),
      Note().orderBy(NoteFields.text),
      Note().onlyTrashed(),
    ]) {
      expect(query.watch, throwsStateError);
    }
    await expectLater(
      Mongo.transaction(() async => Note().watch()),
      throwsStateError,
    );
  });

  test('Mongo.close() ends it', () async {
    MongoChangeStream<Post> stream = Post().watch();
    Future<void> end = stream.drain<void>();
    await stream.ready;
    Stopwatch time = Stopwatch()..start();
    Mongo.close();
    await end;
    expect(time.elapsedMilliseconds, lessThan(500));
  });
}
