import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:test/test.dart';

import 'models/author.dart';
import 'models/others.dart';
import 'models/post.dart';
import 'mongo_server.dart';

/// The document as it is in the database.
Future<BsonDocument> raw(String collection, ObjectId id) async =>
    (await Mongo.database()
        .collection(collection)
        .findOne(BsonDocument()..setObjectId('_id', id)))!;

void main() {
  setUpAll(() => MongoTestServer.open('save'));
  tearDownAll(Mongo.close);

  test('save() inserts, and find() reads the same', () async {
    Post post = Post()
      ..title = 'Hello'
      ..author = const Author(name: 'Aye', city: 'Yangon')
      ..tags = <String>['a', 'b']
      ..rating = 4.5
      ..secret = 'x'
      ..note = 'not stored'
      ..comments = <Comment>[
        Comment('nice', likes: 2)
          ..replies = <Comment>[Comment('thanks')..by = post0],
      ];
    expect(post.exists, isFalse);
    expect(await post.save(), isTrue);
    expect(post.exists, isTrue);
    expect(post.isDirty(), isFalse);

    BsonDocument row = await raw('posts', post.id!);
    expect(row.names, <String>[
      '_id',
      'title',
      'author',
      'tags',
      'rating',
      'status',
      'comments',
      'pw',
      'created_at',
      'updated_at',
    ]);
    expect(row.getString('status'), 'draft');
    expect(row.getDocument('author').names, <String>['name', 'city']);

    Post one = (await Post().find(post.id!))!;
    expect(one.title, 'Hello');
    expect(one.views, isNull);
    expect(one.author!.city, 'Yangon');
    expect(one.tags, <String>['a', 'b']);
    expect(one.rating, 4.5);
    expect(one.secret, 'x');
    expect(one.note, isNull);
    expect(one.comments!.single.likes, 2);
    expect(one.comments!.single.replies!.single.by!.name, 'Su');
    expect(one.createdAt, post.createdAt);
    expect(one.createdAt!.isUtc, isTrue);
    expect(one.isDirty(), isFalse);
  });

  test('all other types', () async {
    AllTypes row = AllTypes()
      ..isGood = false
      ..price = Decimal128.parse('1.10')
      ..bytes = Uint8List.fromList(<int>[1, 2])
      ..data = (BsonDocument()..setString(r'$gt', 'x'))
      ..times = <DateTime>[DateTime.utc(2027)]
      ..matrix = <List<int>>[
        <int>[1],
        <int>[],
      ]
      ..writer = const Author(name: 'Aye');
    await row.save();
    expect(row.createdAt, isNull);
    AllTypes one = (await AllTypes().find(row.id!))!;
    expect(one.isGood, isFalse);
    expect('${one.price}', '1.10');
    expect(one.bytes, <int>[1, 2]);
    expect(one.data!.getString(r'$gt'), 'x');
    expect(one.times, <DateTime>[DateTime.utc(2027)]);
    expect(one.matrix, <List<int>>[
      <int>[1],
      <int>[],
    ]);
    expect(one.writer!.city, isNull);
    expect(one.count2, 7);
    expect(one.isDirty(), isFalse);
    // each one changes in place
    one.bytes![0] = 9;
    expect(one.isDirty(), isTrue);
    one.bytes![0] = 1;
    expect(one.isDirty(), isFalse);
    one.data!.setString('more', '');
    expect(one.isDirty(), isTrue);
    await one.save();
    one.matrix![1].add(5);
    await one.save();
    expect((await AllTypes().find(row.id!))!.matrix![1], <int>[5]);
    expect((await raw('all_types', row.id!)).contains('updated_at'), isFalse);
    expect(jsonDecode(jsonEncode(one)), <String, Object?>{
      'id': '${row.id}',
      'is_good': false,
      'price': '1.10',
      'bytes': <int>[1, 2],
      'data': <String, Object?>{r'$gt': 'x', 'more': ''},
      'times': <String>['2027-01-01T00:00:00.000Z'],
      'matrix': <List<int>>[
        <int>[1],
        <int>[5],
      ],
      'writer': <String, Object?>{'name': 'Aye', 'city': null},
      'count2': 7,
    });
  });

  group('save() sends only what changed', () {
    late Post post;

    setUp(() async {
      post = Post()
        ..title = 'a'
        ..views = 1
        ..tags = <String>['x']
        ..author = const Author(name: 'Aye', city: 'Yangon')
        ..comments = <Comment>[Comment('one')];
      await post.save();
      post = (await Post().find(post.id!))!;
    });

    /// Changes [name] behind the back of [post]: a save that sends it too
    /// would write over this.
    Future<void> other(String name, BsonValue value) => Mongo.database()
        .collection('posts')
        .updateOne(
          BsonDocument()..setObjectId('_id', post.id!),
          BsonDocument()
            ..setDocument(r'$set', BsonDocument()..set(name, value)),
        );

    test('one field', () async {
      await other('title', const BsonString('from another request'));
      post.views = 2;
      DateTime before = post.updatedAt!;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await post.save();
      expect(post.updatedAt!.isAfter(before), isTrue);
      BsonDocument row = await raw('posts', post.id!);
      expect(row.getString('title'), 'from another request');
      expect(row.getInt('views'), 2);
      expect(row.getDateTime('updated_at'), post.updatedAt);
    });

    test('nothing: no write, and the same updated_at', () async {
      DateTime before = post.updatedAt!;
      await other('updated_at', BsonDateTime(DateTime.utc(2000)));
      post
        ..tags = <String>['x']
        ..author = const Author(name: 'Aye', city: 'Yangon');
      await post.save();
      expect(post.updatedAt, before);
      BsonDocument row = await raw('posts', post.id!);
      expect(row.getDateTime('updated_at'), DateTime.utc(2000));
    });

    test('a list and a document that changed in place', () async {
      await other('views', BsonInt32(50));
      post.tags!.add('y');
      post.comments!.first.likes = 8;
      await post.save();
      BsonDocument row = await raw('posts', post.id!);
      expect(row.getInt('views'), 50);
      expect('${row.getArray('tags')}', '["x","y"]');
      Post read = (await Post().find(post.id!))!;
      expect(read.comments!.first.likes, 8);
      // the saved values are new ones too
      post.tags!.add('z');
      expect(post.isDirty(), isTrue);
    });

    test('an embedded document goes as a whole', () async {
      await other('author.city', const BsonString('Bago'));
      post.author = const Author(name: 'Su');
      await post.save();
      expect(
        '${(await raw('posts', post.id!)).getDocument('author')}',
        '{"name":"Su"}',
      );
    });

    test('null removes the field', () async {
      post.title = null;
      await post.save();
      expect((await raw('posts', post.id!)).contains('title'), isFalse);
      expect((await Post().find(post.id!))!.title, isNull);
    });

    test('a time of the app stays', () async {
      post.updatedAt = DateTime.utc(2001);
      await post.save();
      expect((await Post().find(post.id!))!.updatedAt, DateTime.utc(2001));
    });

    test('a failed save leaves the model as it was', () async {
      await Post().createIndexes();
      await (Post()
            ..title = 'taken'
            ..status = Status.live)
          .save();
      DateTime before = post.updatedAt!;
      post
        ..title = 'taken'
        ..status = Status.live;
      await expectLater(
        post.save(),
        throwsA(
          isA<MongoWriteException>().having(
            (MongoWriteException e) => e.isDuplicateKey,
            'isDuplicateKey',
            isTrue,
          ),
        ),
      );
      expect(post.isDirty(), isTrue);
      expect(post.updatedAt, before);
    });

    test('refresh() reads all again', () async {
      await other('title', const BsonString('new'));
      post.views = 99;
      expect(await post.refresh(), same(post));
      expect(post.title, 'new');
      expect(post.views, 1);
      expect(post.isDirty(), isFalse);
      await post.delete();
      await expectLater(post.refresh(), throwsA(isA<ModelNotFoundException>()));
    });

    test('update() of a model changes the document and the object', () async {
      await other('views', BsonInt32(10));
      post.title = 'not saved yet';
      int count = await post.update(<Change<Post>>[
        PostFields.views.increment(5),
        PostFields.author.city.set('Bago'),
        PostFields.tags.push('y'),
      ]);
      expect(count, 1);
      expect(post.views, 15);
      expect(post.author!.city, 'Bago');
      expect(post.tags, <String>['x', 'y']);
      expect(post.title, 'not saved yet');
      expect((await raw('posts', post.id!)).getString('title'), 'a');
      await post.save();
      expect(
        (await raw('posts', post.id!)).getString('title'),
        'not saved yet',
      );
      expect(
        () => post.update(<Change<Post>>[], upsert: true),
        throwsArgumentError,
      );
    });
  });

  test('a model with an id of the app is a new one', () async {
    ObjectId id = ObjectId();
    Post post = Post()..id = id;
    await post.save();
    expect(post.id, id);
    expect((await Post().find(id))!.exists, isTrue);
  });

  test('delete() of a model', () async {
    Post post = Post();
    await post.save();
    Post other = Post();
    await other.save();
    expect(await post.delete(), 1);
    expect(post.exists, isFalse);
    expect(await post.delete(), 0);
    expect(await Post().find(post.id!), isNull);
    expect(await Post().find(other.id!), isNotNull);
    // and back
    await post.save();
    expect(await Post().find(post.id!), isNotNull);
  });

  test('insertMany()', () async {
    List<Note> notes = <Note>[for (int i = 0; i < 2500; i++) Note()..rank = i];
    await Note().insertMany(notes);
    expect(notes.every((Note note) => note.exists && !note.isDirty()), isTrue);
    expect(await Note().count(), 2500);
    expect(notes.first.createdAt, isNotNull);
    await Note().insertMany(<Note>[]);
  });

  test('insertMany() that fails in part', () async {
    Note old = Note();
    await old.save();
    List<Note> notes = <Note>[
      Note()..rank = 1,
      Note()..rank = 2,
      Note()..id = old.id,
      Note()..rank = 4,
    ];
    await expectLater(
      Note().insertMany(notes),
      throwsA(isA<MongoWriteException>()),
    );
    expect(
      <bool>[for (Note note in notes) note.exists],
      <bool>[true, true, false, false],
    );
    notes.first.rank = 10;
    await notes.first.save();
    expect((await Note().find(notes.first.id!))!.rank, 10);
  });

  test('insertMany() with an error in its second command', () async {
    // one command has at most 100,000 documents
    List<Note> notes = <Note>[
      for (int i = 0; i < 100000; i++) Note(),
      Note()..text = 'x' * (17 << 20),
    ];
    await expectLater(
      Note().insertMany(notes),
      throwsA(isA<MongoBulkException>()),
    );
    expect(notes[0].exists, isTrue);
    expect(notes[99999].exists, isTrue);
    expect(notes.last.exists, isFalse);
  });

  group('a document without the fields that have a default', () {
    late Counter counter;
    late MongoCollection<BsonDocument> rows;
    late BsonDocument byId;

    setUp(() async {
      ObjectId id = ObjectId();
      rows = Mongo.database().collection('counter');
      byId = BsonDocument()..setObjectId('_id', id);
      await rows.insertOne(BsonDocument()..setObjectId('_id', id));
      counter = (await Counter().find(id))!;
    });

    test('save() does not write over the changes of others', () async {
      await Counter().where(CounterFields.id, counter.id!).update(
        <Change<Counter>>[
          CounterFields.views.increment(5),
          CounterFields.tags.push('x'),
          CounterFields.isOpen.set(false),
        ],
      );
      counter.title = 'new';
      await counter.save();
      Counter read = (await Counter().find(counter.id!))!;
      expect(read.title, 'new');
      expect(read.views, 5);
      expect(read.tags, <String>['x']);
      expect(read.isOpen, isFalse);
    });

    test('find() and save() send nothing', () async {
      expect(counter.views, 0);
      expect(counter.isDirty(), isFalse);
      await counter.save();
      expect((await rows.findOne(byId))!.names, <String>['_id']);
    });
  });

  test('save() of a document that is gone', () async {
    Post post = Post()..title = 'a';
    await post.save();
    await Post().where(PostFields.id, post.id!).delete();
    DateTime before = post.updatedAt!;
    post.title = 'b';
    await expectLater(
      post.save(),
      throwsA(
        isA<ModelNotFoundException>().having(
          (ModelNotFoundException e) => e.id,
          'id',
          '${post.id}',
        ),
      ),
    );
    expect(post.isDirty(), isTrue);
    expect(post.updatedAt, before);
  });

  test('a saved model with another id, or none', () async {
    Post other = Post()..title = 'other';
    await other.save();
    for (ObjectId? id in <ObjectId?>[null, other.id]) {
      Post post = Post()..title = 'a';
      await post.save();
      post = (await Post().find(post.id!))!
        ..title = 'b'
        ..id = id;
      Matcher error = throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          contains('The id of a saved model can not change'),
        ),
      );
      await expectLater(post.save(), error);
      await expectLater(
        post.update(<Change<Post>>[PostFields.views.set(1)]),
        error,
      );
      await expectLater(post.delete(), error);
      await expectLater(post.forceDelete(), error);
      await expectLater(post.restore(), error);
      await expectLater(post.refresh(), error);
    }
    expect((await Post().find(other.id!))!.title, 'other');
  });

  test('a saved model is no query any more', () async {
    Post other = Post()..title = 'the only other';
    await other.save();
    for (bool isMany in <bool>[false, true]) {
      Post post = Post();
      post
        ..where(PostFields.title, 'the only other')
        ..limit(1);
      expect((await post.getFirst())!.id, other.id);
      post.title = 'mine';
      await (isMany ? Post().insertMany(<Post>[post]) : post.save());
      expect(await post.count(), greaterThan(1));
      post.title = 'new';
      await post.save();
      expect((await Post().find(post.id!))!.title, 'new');
      expect(await post.delete(), 1);
      expect(await Post().find(post.id!), isNull);
      expect(await Post().find(other.id!), isNotNull);
    }
    // the id of the app too
    Post byId = Post()..where(PostFields.title, 'the only other');
    byId.id = ObjectId();
    expect(await byId.delete(), 0);
    expect(await Post().find(other.id!), isNotNull);
  });

  test('a query of a model that has no id any more changes nothing', () async {
    Post post = Post()..title = 'gone';
    await post.save();
    Post other = Post()..title = 'gone';
    await other.save();
    QueryBuilder<Post> query = post.where(PostFields.title, 'gone');
    await post.delete();
    post.id = null;
    await expectLater(query.delete(), throwsStateError);
    expect(await Post().find(other.id!), isNotNull);
  });

  test('a saved model has no conditions of its own', () async {
    Post post = Post()..views = 1;
    await post.save();
    expect(await post.where(PostFields.views, 9).hasRows(), isFalse);
    await expectLater(
      post.where(PostFields.views, 9).update(<Change<Post>>[
        PostFields.views.set(2),
      ], upsert: true),
      throwsArgumentError,
    );
    post
      ..where(PostFields.views, 9)
      ..orderBy(PostFields.views)
      ..limit(0)
      ..offset(5)
      ..withTrash();
    expect(await post.update(<Change<Post>>[PostFields.views.increment()]), 1);
    expect(await post.count(), greaterThan(0));
    expect(await post.delete(), 1);
    expect(await Post().find(post.id!), isNull);
  });

  test('a query of a model keeps its conditions and connection', () async {
    Post post = Post()..views = 1;
    await post.save();
    QueryBuilder<Post> query = post.where(PostFields.views, 1);
    List<Change<Post>> change = <Change<Post>>[PostFields.views.increment()];
    expect(await query.update(change), 1);
    expect(await query.update(change), 0);
    expect(post.views, 2);
    await expectLater(post.limit(1).delete(), throwsStateError);
    Note note = Note();
    await note.save();
    expect(await note.onlyTrashed().forceDelete(), 0);
    expect(note.exists, isTrue);
  });

  test('conditions on a model count', () async {
    Post post = Post()
      ..title = 'a'
      ..views = 1;
    await post.save();
    List<Change<Post>> change = <Change<Post>>[PostFields.views.increment()];
    expect(await post.where(PostFields.views, 9).update(change), 0);
    expect(post.views, 1);
    expect(await post.where(PostFields.views, 1).update(change), 1);
    expect(post.views, 2);
    expect(await post.update(change), 1);

    expect(await post.where(PostFields.views, 9).delete(), 0);
    expect(post.exists, isTrue);
    expect(await post.where(PostFields.views, 9).forceDelete(), 0);
    expect(await Post().find(post.id!), isNotNull);
    // "or" does not go around the id
    Post other = Post()..views = 3;
    await other.save();
    expect(
      await post
          .where(PostFields.views, 9)
          .orWhere(PostFields.views, 3)
          .delete(),
      1,
    );
    expect(await Post().find(post.id!), isNull);
    expect(await Post().find(other.id!), isNotNull);

    Note note = Note()..rank = 1;
    await note.save();
    expect(await note.where(NoteFields.rank, 9).delete(), 0);
    expect(note.trashed(), isFalse);
    await note.delete();
    expect(await note.where(NoteFields.rank, 9).restore(), 0);
    expect(note.trashed(), isTrue);
    expect(await note.where(NoteFields.rank, 1).restore(), 1);

    Hooked hooked = Hooked()..name = 'a';
    await hooked.save();
    hooked.events.clear();
    expect(await hooked.where(HookedFields.name, 'b').delete(), 0);
    expect(hooked.events, <String>['deleting']);
  });

  test('a hook of a new model with queries', () async {
    List<String?> names = <String?>[];
    for (int i = 0; i < 4; i++) {
      Hooked model = Hooked()
        ..name = 'slug'
        ..hasNumber = true;
      expect(await model.save(), isTrue);
      names.add(model.name);
    }
    expect(names, <String>['slug', 'slug-1', 'slug-2', 'slug-3']);

    Hooked taken = Hooked()
      ..name = 'slug'
      ..isUnique = true;
    expect(await taken.save(), isFalse);
    expect(taken.exists, isFalse);
    // it is not the document that the hook found
    expect(await taken.delete(), 0);
    taken.name = 'slug-1';
    expect(await taken.save(), isFalse);
    expect(await Hooked().where(HookedFields.name, 'slug').count(), 1);
    taken.name = 'free';
    expect(await taken.save(), isTrue);
    expect(await Hooked().find(taken.id!), isNotNull);
  });

  test('a saved model with no id keeps no id after a save', () async {
    Hooked model = Hooked()..name = 'no id';
    await model.save();
    model.id = null;
    await expectLater(model.save(), throwsStateError);
    expect(model.id, isNull);
  });

  test('the "where" of an index with more than conditions', () async {
    for (QueryBuilder<Hooked> where in <QueryBuilder<Hooked>>[
      Hooked().where(HookedFields.name, 'a').limit(1),
      Hooked().orderBy(HookedFields.name),
    ]) {
      await expectLater(
        () async => _IndexedHooked(where).createIndexes(),
        throwsArgumentError,
      );
    }
  });

  test('hooks', () async {
    Hooked model = Hooked()..name = ' a ';
    await model.save();
    model.name = 'b';
    await model.save();
    await model.delete();
    expect(model.events, <String>[
      ...<String>['saving', 'creating', 'created', 'saved'],
      ...<String>['saving', 'updating', 'updated', 'saved'],
      ...<String>['deleting', 'deleted'],
    ]);
    Hooked stopped = Hooked()..name = 'stop';
    expect(await stopped.save(), isFalse);
    expect(stopped.exists, isFalse);
    await stopped.saveQuietly();
    expect(stopped.exists, isTrue);
    Hooked kept = Hooked()..name = 'keep';
    await kept.save();
    expect(await kept.delete(), 0);
    expect(await Hooked().find(kept.id!), isNotNull);
    expect((await Hooked().find(model.id!)), isNull);
  });

  test('a value of another type in the database is a clear error', () async {
    ObjectId id = ObjectId();
    await Mongo.database()
        .collection('posts')
        .insertOne(
          BsonDocument()
            ..setObjectId('_id', id)
            ..setInt('title', 5),
        );
    await expectLater(
      Post().find(id),
      throwsA(
        isA<MongoException>().having(
          (MongoException e) => e.message,
          'message',
          contains('"title" is not a string'),
        ),
      ),
    );
    await Post().where(PostFields.id, id).update(<Change<Post>>[
      PostFields.title.unset(),
    ]);
    await Mongo.database()
        .collection('posts')
        .updateOne(
          BsonDocument()..setObjectId('_id', id),
          Update.set('status', const BsonString('gone')),
        );
    await expectLater(
      Post().find(id),
      throwsA(
        isA<MongoException>().having(
          (MongoException e) => e.message,
          'message',
          contains('"status" is not a value of Status'),
        ),
      ),
    );
  });
}

const Author post0 = Author(name: 'Su');

abstract final class Update {
  static BsonDocument set(String name, BsonValue value) =>
      BsonDocument()..setDocument(r'$set', BsonDocument()..set(name, value));
}

final class _IndexedHooked extends Hooked {
  _IndexedHooked(this._where);
  final QueryBuilder<Hooked> _where;

  @override
  List<ModelIndex<Hooked>> get indexes => <ModelIndex<Hooked>>[
    ModelIndex<Hooked>(<IndexKey<Hooked>>[
      HookedFields.name.asc(),
    ], where: _where),
  ];
}
