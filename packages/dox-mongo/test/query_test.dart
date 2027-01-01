import 'dart:convert';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:test/test.dart';

import 'models/author.dart';
import 'models/others.dart';
import 'models/post.dart';
import 'mongo_server.dart';

void main() {
  late String url;

  setUpAll(() async => url = await MongoTestServer.open('query'));
  tearDownAll(Mongo.close);

  setUp(() async {
    await Mongo.database().collection('posts').drop();
    await Mongo.database().collection('note').drop();
    await Post().insertMany(<Post>[
      Post()
        ..title = 'a'
        ..views = 1
        ..rating = 1.5
        ..tags = <String>['x', 'y']
        ..author = const Author(name: 'Aye', city: 'Yangon'),
      Post()
        ..title = 'b'
        ..views = 2
        ..rating = 2
        ..status = Status.live
        ..tags = <String>['x']
        ..author = const Author(name: 'Su', city: 'Bago')
        ..comments = <Comment>[
          Comment('first')..by = const Author(name: 'Min'),
          Comment('second', likes: 4),
        ],
      Post()
        ..title = 'c'
        ..views = 3
        ..status = Status.live
        ..author = const Author(name: 'Su'),
      Post()..title = 'd',
    ]);
  });

  Future<String> titles(QueryBuilder<Post> query) async => <String>[
    for (Post post in await query.orderBy(PostFields.title).get()) post.title!,
  ].join();

  group('where', () {
    test('equal', () async {
      expect(await titles(Post().where(PostFields.title, 'b')), 'b');
      expect(await titles(Post().where(PostFields.status, Status.live)), 'bc');
      expect(await titles(Post().where(PostFields.author.city, 'Bago')), 'b');
      expect(
        await titles(Post().where(PostFields.author, const Author(name: 'Su'))),
        'c',
      );
      expect(
        await titles(Post().where(PostFields.tags, <String>['x', 'y'])),
        'a',
      );
      // a path through a list
      expect(
        await titles(Post().where(PostFields.comments.text, 'second')),
        'b',
      );
      expect(
        await titles(Post().where(PostFields.comments.by.name, 'Min')),
        'b',
      );
      expect(await titles(Post()), 'abcd');
    });

    test('compare', () async {
      QueryBuilder<Post> views(Op op) =>
          Post().whereOp(PostFields.views, op, 2);
      expect(await titles(views(Op.eq)), 'b');
      expect(await titles(views(Op.ne)), 'acd');
      expect(await titles(views(Op.gt)), 'c');
      expect(await titles(views(Op.gte)), 'bc');
      expect(await titles(views(Op.lt)), 'a');
      expect(await titles(views(Op.lte)), 'ab');
      expect(
        await titles(views(Op.gt).whereOp(PostFields.views, Op.lt, 3)),
        '',
      );
    });

    test('in, null and contains', () async {
      expect(await titles(Post().whereIn(PostFields.views, <int>[1, 3])), 'ac');
      expect(await titles(Post().whereIn(PostFields.views, <int>[])), '');
      expect(
        await titles(Post().whereNotIn(PostFields.views, <int>[1, 3])),
        'bd',
      );
      expect(await titles(Post().whereNull(PostFields.views)), 'd');
      expect(await titles(Post().whereNotNull(PostFields.views)), 'abc');
      expect(await titles(Post().whereContains(PostFields.tags, 'x')), 'ab');
    });

    test('or: "and" comes first, as in SQL', () async {
      expect(
        await titles(
          Post()
              .where(PostFields.title, 'a')
              .where(PostFields.views, 99)
              .orWhere(PostFields.title, 'b')
              .where(PostFields.views, 2)
              .orWhereNull(PostFields.views),
        ),
        'bd',
      );
      expect(
        await titles(
          Post()
              .where(PostFields.title, 'a')
              .orWhereOp(PostFields.views, Op.gt, 2)
              .orWhereIn(PostFields.title, <String>['d']),
        ),
        'acd',
      );
      expect(
        await titles(
          Post().where(PostFields.title, 'none').orWhereNotIn(
            PostFields.title,
            <String>['a', 'b'],
          ),
        ),
        'cd',
      );
      expect(
        await titles(
          Post()
              .where(PostFields.title, 'none')
              .orWhereNotNull(PostFields.rating)
              .orWhereContains(PostFields.tags, 'x')
              .orWhereRaw(BsonDocument()..setInt('views', 3)),
        ),
        'abc',
      );
    });

    test('groups', () async {
      void lowOrNone(WhereGroup<Post> group) =>
          group.where(PostFields.views, 1).orWhereNull(PostFields.views);
      void nothing(WhereGroup<Post> group) {}
      expect(
        await titles(Post().where(PostFields.title, 'a').whereGroup(lowOrNone)),
        'a',
      );
      expect(
        await titles(Post().where(PostFields.title, 'b').whereGroup(lowOrNone)),
        '',
      );
      expect(
        await titles(
          Post().where(PostFields.title, 'b').orWhereGroup(lowOrNone),
        ),
        'abd',
      );
      expect(await titles(Post().whereGroup(nothing)), 'abcd');
      // an empty group is no condition
      await expectLater(Post().whereGroup(nothing).delete(), throwsStateError);
    });

    test('raw', () async {
      expect(
        await titles(
          Post().whereRaw(
            BsonDocument()..setDocument(
              'title',
              BsonDocument()..setString(r'$regex', '^[bc]'),
            ),
          ),
        ),
        'bc',
      );
    });
  });

  test('order, limit and offset', () async {
    Future<String> inOrder(QueryBuilder<Post> query) async =>
        <String>[for (Post post in await query.get()) post.title!].join();
    expect(
      await inOrder(
        Post()
            .orderBy(PostFields.status, 'desc')
            .orderBy(PostFields.views, 'DESC')
            .orderBy(PostFields.views),
      ),
      'cbad',
    );
    expect(await inOrder(Post().orderByDesc(PostFields.title)), 'dcba');
    expect(
      await inOrder(Post().orderBy(PostFields.title).offset(1).limit(2)),
      'bc',
    );
    expect(() => Post().orderBy(PostFields.title, 'x'), throwsArgumentError);
    expect(() => Post().limit(-1), throwsRangeError);
  });

  test('limit(0) gives no rows', () async {
    expect(await Post().limit(0).get(), isEmpty);
    expect(await Post().limit(0).cursor().toList(), isEmpty);
    expect(await Post().limit(0).getAs(const PostTitleCodec()), isEmpty);
    expect(
      await Post()
          .limit(0)
          .aggregate(<BsonDocument>[], const BsonDocumentCodec()),
      isEmpty,
    );
    await expectLater(
      Post().where(PostFields.title, 'a').limit(0).delete(),
      throwsStateError,
    );
  });

  test('a cursor that is open at Mongo.close() ends with an error', () async {
    Mongo.open(MongoConfig(url: url));
    int count = 0;
    await expectLater(() async {
      await for (Post _ in Post().cursor(chunkSize: 2)) {
        if (++count == 1) Mongo.open(MongoConfig(url: url));
      }
    }(), throwsA(isA<MongoException>()));
    expect(count, lessThan(4));
  });

  group('a query in steps is the same as a chained one', () {
    test('where', () async {
      Post query = Post();
      query.where(PostFields.status, Status.live);
      QueryBuilder<Post> chained() =>
          Post().where(PostFields.status, Status.live);
      expect(await query.count(), 2);
      expect(await chained().count(), 2);
      expect(await query.get(), hasLength(2));
      expect((await query.getFirst())!.status, Status.live);
      expect(await query.cursor().length, 2);
      expect(await query.getAs(const PostTitleCodec()), hasLength(2));
      expect(await query.hasRows(), isTrue);
      expect(await query.sum(PostFields.views), 5);
      expect(await query.min(PostFields.views), 2);
      expect((await query.groupBy(PostFields.status).count()).single.value, 2);
      expect(
        await query.aggregate(<BsonDocument>[], const BsonDocumentCodec()),
        hasLength(2),
      );
      Post draft = (await Post().where(PostFields.title, 'a').getFirst())!;
      expect(await query.find(draft.id!), isNull);
      Pagination<Post> page = await query.paginate(currentPage: 1, perPage: 1);
      expect(page.total, 2);
      query.where(PostFields.title, 'b');
      expect(await titles(query), 'b');
      expect(await titles(chained().where(PostFields.title, 'b')), 'b');
    });

    test('the other conditions', () async {
      Post query = Post();
      query.whereIn(PostFields.title, <String>['a', 'b']);
      query.whereGroup((WhereGroup<Post> group) {
        group.where(PostFields.views, 2);
      });
      query.orWhere(PostFields.title, 'd');
      query.orWhereNull(PostFields.author);
      expect(await titles(query), 'bd');
    });

    test('orderBy, limit and offset', () async {
      Post query = Post();
      query.orderBy(PostFields.title, 'desc');
      query.limit(2);
      query.offset(1);
      List<Post> chained = await Post()
          .orderBy(PostFields.title, 'desc')
          .limit(2)
          .offset(1)
          .get();
      for (List<Post> rows in <List<Post>>[await query.get(), chained]) {
        expect(rows.map((Post post) => post.title), <String>['c', 'b']);
      }
      expect((await query.getFirst())!.title, 'c');
      await expectLater(query.delete(), throwsStateError);
    });

    test('withTrash and onlyTrashed', () async {
      await Note().insertMany(<Note>[
        for (int i = 0; i < 3; i++) Note()..rank = i,
      ]);
      await Note().where(NoteFields.rank, 0).delete();
      Note all = Note();
      all.withTrash();
      expect(await all.get(), hasLength(3));
      expect(await all.count(), 3);
      Note deleted = Note();
      deleted.onlyTrashed();
      deleted.whereNotNull(NoteFields.rank);
      expect(await deleted.count(), 1);
      expect(await deleted.restore(), 1);
      expect(await Note().count(), 3);
    });

    test('update and delete', () async {
      Post query = Post();
      query.where(PostFields.status, Status.live);
      expect(await query.update(<Change<Post>>[PostFields.views.set(7)]), 2);
      expect(await Post().where(PostFields.views, 7).count(), 2);
      expect(await query.delete(), 2);
      expect(await titles(Post()), 'ad');
      query = Post();
      query.where(PostFields.title, 'a');
      expect(await query.forceDelete(), 1);
      expect(await titles(Post()), 'd');
    });
  });

  test('getFirst, find and the others for one', () async {
    Post first = (await Post().orderByDesc(PostFields.title).getFirst())!;
    expect(first.title, 'd');
    expect(await Post().where(PostFields.title, 'z').getFirst(), isNull);
    expect((await Post().find(first.id!))!.title, 'd');
    expect(await Post().where(PostFields.title, 'a').find(first.id!), isNull);
    expect((await Post().findByHex('${first.id}'))!.title, 'd');
    expect(await Post().findByHex('not an id'), isNull);
    expect((await Post().findOrFail(first.id!)).title, 'd');
    ObjectId none = ObjectId();
    await expectLater(
      Post().findOrFail(none),
      throwsA(
        isA<ModelNotFoundException>()
            .having((ModelNotFoundException e) => e.code, 'code', 404)
            .having(
              (ModelNotFoundException e) => '$e',
              'text',
              contains('$none'),
            )
            .having(
              (ModelNotFoundException e) => '${e.toResponse()}',
              'the answer',
              isNot(contains('$none')),
            ),
      ),
    );
    await expectLater(
      Post().where(PostFields.title, 'z').firstOrFail(),
      throwsA(isA<ModelNotFoundException>()),
    );
  });

  test('count and hasRows', () async {
    expect(await Post().count(), 4);
    expect(await Post().where(PostFields.status, Status.live).count(), 2);
    expect(await Post().where(PostFields.title, 'a').hasRows(), isTrue);
    expect(await Post().where(PostFields.title, 'z').hasRows(), isFalse);
    expect(await Post().where(PostFields.title, 'z').hasNoRows(), isTrue);
  });

  test(
    'an upsert of a soft delete model makes a document that is found',
    () async {
      List<Change<Note>> changes = <Change<Note>>[NoteFields.rank.set(1)];
      for (int i = 0; i < 2; i++) {
        await Note()
            .where(NoteFields.text, 'upsert')
            .update(changes, upsert: true);
      }
      Note note = await Note().where(NoteFields.text, 'upsert').firstOrFail();
      expect(note.deletedAt, isNull);
      expect(await note.delete(), 1);
      expect(await Note().where(NoteFields.text, 'upsert').count(), 0);
      await Note().withTrash().where(NoteFields.text, 'upsert').forceDelete();
    },
  );

  test('getAs() reads only some fields', () async {
    List<PostTitle> rows = await Post()
        .whereNotNull(PostFields.views)
        .orderBy(PostFields.views)
        .getAs(const PostTitleCodec());
    expect(rows.map((PostTitle row) => '${row.title}${row.views}'), <String>[
      'a1',
      'b2',
      'c3',
    ]);
    expect((await Post().getAs(const PostTitleCodec())).last.views, 0);
    await Post().where(PostFields.title, 'a').update(<Change<Post>>[
      PostFields.title.unset(),
    ]);
    await expectLater(
      Post().getAs(const PostTitleCodec()),
      throwsA(
        isA<MongoException>().having(
          (MongoException e) => e.message,
          'message',
          contains('"title" is missing or null, and PostTitle needs it'),
        ),
      ),
    );
  });

  test('the rows of getAs() as JSON, with no hidden fields', () async {
    const PostSecretCodec codec = PostSecretCodec();
    await Post().where(PostFields.title, 'a').update(<Change<Post>>[
      PostFields.secret.set('x'),
    ]);
    List<PostSecret> rows = await Post()
        .where(PostFields.title, 'a')
        .getAs(codec);
    expect(rows.single.secret, 'x');
    expect(
      jsonEncode(codec.jsonList(rows)),
      '[{"title":"a","author":{"name":"Aye","city":"Yangon"}}]',
    );
    expect(
      jsonEncode(codec.json(rows.single)),
      '{"title":"a","author":{"name":"Aye","city":"Yangon"}}',
    );
  });

  test('cursor()', () async {
    await Note().insertMany(<Note>[
      for (int i = 0; i < 500; i++) Note()..rank = i,
    ]);
    int count = 0;
    await for (Note note
        in Note().orderBy(NoteFields.rank).cursor(chunkSize: 50)) {
      expect(note.rank, count++);
      if (count == 120) break;
    }
    expect(count, 120);
    expect(await Note().cursor(chunkSize: 7).length, 500);
  });

  test('paginate()', () async {
    Pagination<Post> page = await Post()
        .orderBy(PostFields.title)
        .paginate(currentPage: 2, perPage: 3);
    expect(page.total, 4);
    expect(page.lastPage, 2);
    expect(page.currentPage, 2);
    expect(page.data.single.title, 'd');
    Map<Object?, Object?> json =
        jsonDecode(jsonEncode(page)) as Map<Object?, Object?>;
    expect(json.keys, <String>[
      'total',
      'per_page',
      'last_page',
      'current_page',
      'data',
    ]);
    expect((json['data']! as List<Object?>).single, containsPair('title', 'd'));
    expect((await Post().paginate(currentPage: -5, perPage: 1)).currentPage, 1);
    expect(
      (await Post()
              .where(PostFields.title, 'z')
              .paginate(currentPage: 1, perPage: 1))
          .lastPage,
      0,
    );
    Pagination<Post> far = await Post().paginate(
      currentPage: 0x7fffffffffffffff,
      perPage: 100,
    );
    expect(far.data, isEmpty);
    expect(far.total, 4);
    await expectLater(
      Post().paginate(currentPage: 1, perPage: 0),
      throwsArgumentError,
    );
  });

  group('update', () {
    Future<Post> read(String title) =>
        Post().where(PostFields.title, title).firstOrFail();

    test('all kinds of changes', () async {
      Post before = await read('b');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      int count = await Post().where(PostFields.title, 'b').update(
        <Change<Post>>[
          PostFields.views.increment(),
          PostFields.rating.increment(-0.5),
          PostFields.tags.push('z'),
          PostFields.comments.pull(Comment('second', likes: 4)),
          PostFields.author.city.unset(),
          PostFields.status.set(Status.draft),
        ],
      );
      expect(count, 1);
      Post post = await read('b');
      expect(post.views, 3);
      expect(post.rating, 1.5);
      expect(post.tags, <String>['x', 'z']);
      expect(post.comments!.single.text, 'first');
      expect(post.author!.city, isNull);
      expect(post.author!.name, 'Su');
      expect(post.status, Status.draft);
      expect(post.updatedAt!.isAfter(before.updatedAt!), isTrue);
      expect(post.createdAt, before.createdAt);
    });

    test('many, none, and no changes', () async {
      List<Change<Post>> change = <Change<Post>>[PostFields.views.set(0)];
      expect(
        await Post().where(PostFields.status, Status.live).update(change),
        2,
      );
      expect(await Post().where(PostFields.title, 'z').update(change), 0);
      expect(
        await Post().where(PostFields.title, 'a').update(<Change<Post>>[]),
        0,
      );
    });

    test('upsert', () async {
      QueryBuilder<Post> query() => Post()
          .where(PostFields.title, 'new')
          .where(PostFields.author.name, 'Min');
      List<Change<Post>> change = <Change<Post>>[
        PostFields.views.increment(),
        PostFields.status.set(Status.live),
      ];
      expect(await query().update(change, upsert: true), 1);
      expect(await query().update(change, upsert: true), 1);
      Post post = await read('new');
      expect(post.views, 2);
      expect(post.author!.name, 'Min');
      expect(post.createdAt, isNotNull);
      expect(await Post().count(), 5);
    });

    test('a write of a query needs a condition, and no limit', () async {
      List<Change<Post>> change = <Change<Post>>[PostFields.views.set(0)];
      await expectLater(Post().update(change), throwsStateError);
      await expectLater(Post().delete(), throwsStateError);
      await expectLater(
        Post().where(PostFields.title, 'a').limit(1).delete(),
        throwsStateError,
      );
      expect(await Post().whereRaw(BsonDocument()).delete(), 4);
    });
  });

  test('delete()', () async {
    expect(await Post().where(PostFields.status, Status.live).delete(), 2);
    expect(await titles(Post()), 'ad');
  });

  test('soft deletes', () async {
    await Note().insertMany(<Note>[
      for (int i = 0; i < 4; i++) Note()..rank = i,
    ]);
    Note note = await Note().where(NoteFields.rank, 0).firstOrFail();
    expect(await note.delete(), 1);
    expect(note.trashed(), isTrue);
    expect(note.exists, isTrue);
    expect(note.isDirty(), isFalse);
    expect(await Note().whereOp(NoteFields.rank, Op.gt, 2).delete(), 1);
    expect(await Note().count(), 2);
    expect(await Note().find(note.id!), isNull);
    expect(await Note().withTrash().count(), 4);
    expect(await Note().onlyTrashed().count(), 2);
    // "or" does not go around the soft deletes
    expect(
      await Note()
          .where(NoteFields.rank, 1)
          .orWhere(NoteFields.rank, 0)
          .count(),
      1,
    );
    expect((await Note().withTrash().find(note.id!))!.trashed(), isTrue);
    expect(await note.restore(), 1);
    expect(note.trashed(), isFalse);
    expect(await Note().where(NoteFields.rank, 3).restore(), 1);
    expect(await Note().count(), 4);
    expect(await note.forceDelete(), 1);
    await Note().where(NoteFields.rank, 1).delete();
    expect(
      await Note()
          .onlyTrashed()
          .whereNotNull(NoteFields.deletedAt)
          .forceDelete(),
      1,
    );
    expect(await Note().withTrash().count(), 2);
    expect(() => Post().onlyTrashed(), throwsStateError);
    await expectLater(
      Post().where(PostFields.title, 'a').restore(),
      throwsStateError,
    );
  });

  test('restore() of a query changes only what is deleted', () async {
    await Note().insertMany(<Note>[
      for (int i = 0; i < 4; i++) Note()..rank = i,
    ]);
    await Note().whereOp(NoteFields.rank, Op.lt, 2).delete();
    Note live = await Note().where(NoteFields.rank, 3).firstOrFail();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    // only what is deleted changes, also updated_at
    expect(await Note().withTrash().whereNotNull(NoteFields.rank).restore(), 2);
    expect((await Note().find(live.id!))!.updatedAt, live.updatedAt);
  });

  group('the query stays as it is after', () {
    late QueryBuilder<Note> query;

    setUp(() async {
      await Note().insertMany(<Note>[
        for (int i = 0; i < 3; i++) Note()..rank = i,
      ]);
      await Note().where(NoteFields.rank, 0).delete();
      query = Note().whereNotNull(NoteFields.rank);
    });

    test('paginate()', () async {
      await query.paginate(currentPage: 2, perPage: 1);
      expect(await query.get(), hasLength(2));
    });

    test('restore()', () async {
      expect(await query.restore(), 1);
      expect(await query.count(), 3);
    });

    test('forceDelete()', () async {
      expect(await query.forceDelete(), 3);
      await Note().insertMany(<Note>[Note()..rank = 1, Note()..rank = 2]);
      await Note().where(NoteFields.rank, 1).delete();
      expect(await query.count(), 1);
    });
  });

  test('forceDelete() of a query also removes what is deleted', () async {
    await Note().insertMany(<Note>[
      for (int i = 0; i < 4; i++) Note()..rank = i,
    ]);
    await Note().where(NoteFields.rank, 0).delete();
    expect(
      await Note()
          .onlyTrashed()
          .whereOp(NoteFields.rank, Op.lt, 2)
          .forceDelete(),
      1,
    );
    await Note().where(NoteFields.rank, 1).delete();
    expect(await Note().whereOp(NoteFields.rank, Op.lt, 3).forceDelete(), 2);
    expect(await Note().withTrash().count(), 1);
  });

  group('aggregation', () {
    test('of all documents', () async {
      expect(await Post().sum(PostFields.views), 6);
      expect(await Post().sum(PostFields.rating), 3.5);
      expect(await Post().avg(PostFields.views), 2);
      expect(await Post().min(PostFields.title), 'a');
      expect(await Post().max(PostFields.views), 3);
      expect(
        await Post().max(PostFields.createdAt),
        (await Post().getFirst())!.createdAt,
      );
      QueryBuilder<Post> none() => Post().where(PostFields.title, 'z');
      expect(await none().sum(PostFields.views), isNull);
      expect(await none().avg(PostFields.views), isNull);
      expect(await none().max(PostFields.views), isNull);
      expect(
        await Post().where(PostFields.title, 'd').avg(PostFields.rating),
        isNull,
      );
    });

    test('of groups', () async {
      String text<K, V>(List<Group<K, V>> groups) => <String>[
        for (Group<K, V> group in groups) '${group.key}=${group.value}',
      ].join(' ');
      expect(
        text(await Post().groupBy(PostFields.status).count()),
        'Status.draft=2 Status.live=2',
      );
      GroupedQuery<Post, String> names() =>
          Post().groupBy(PostFields.author.name);
      expect(text(await names().count()), 'null=1 Aye=1 Su=2');
      expect(text(await names().sum(PostFields.views)), 'null=0 Aye=1 Su=5');
      expect(
        text(await names().sum(PostFields.rating)),
        'null=0.0 Aye=1.5 Su=2.0',
      );
      expect(
        text(await names().avg(PostFields.views)),
        'null=null Aye=1.0 Su=2.5',
      );
      expect(text(await names().min(PostFields.views)), 'null=null Aye=1 Su=2');
      expect(text(await names().max(PostFields.title)), 'null=d Aye=a Su=c');
      expect(
        text(
          await Post()
              .where(PostFields.title, 'b')
              .groupBy(PostFields.status)
              .count(),
        ),
        'Status.live=1',
      );
    });

    test('a field in the items of a list is a clear error', () {
      Matcher error(String path) => throwsA(
        isA<ArgumentError>().having(
          (ArgumentError e) => '${e.message}',
          'message',
          allOf(contains('"$path"'), contains(r'aggregate() with a $unwind')),
        ),
      );
      expect(
        () => Post().sum(PostFields.comments.likes),
        error('comments.likes'),
      );
      expect(
        () => Post().avg(PostFields.comments.replies.likes),
        error('comments.replies.likes'),
      );
      expect(
        () => Post().min(PostFields.comments.likes),
        error('comments.likes'),
      );
      expect(
        () => Post().max(PostFields.comments.by.name),
        error('comments.by.name'),
      );
      expect(
        () => Post().groupBy(PostFields.comments.text),
        error('comments.text'),
      );
      expect(
        () => Post().groupBy(PostFields.title).sum(PostFields.comments.likes),
        error('comments.likes'),
      );
    });

    test('a list and an embedded document as a whole', () async {
      expect((await Post().groupBy(PostFields.tags).count()).length, 3);
      expect(await Post().max(PostFields.author.name), 'Su');
    });

    test('a model with no _id can not be saved', () async {
      Post post = (await Post().limit(1).aggregate(<BsonDocument>[
        BsonDocument()
          ..setDocument(r'$project', BsonDocument()..setInt('_id', 0)),
      ], const PostCodec())).single;
      Matcher error = throwsA(
        isA<StateError>().having(
          (StateError e) => e.message,
          'message',
          contains('read with no _id'),
        ),
      );
      post.title = 'new';
      await expectLater(post.save(), error);
      await expectLater(post.delete(), error);
      post.id = ObjectId();
      await expectLater(post.save(), error);
    });

    test('a pipeline, with each kind of rows', () async {
      BsonDocument views = BsonDocument()
        ..setDocument(r'$match', BsonDocument()..setInt('views', 3));
      List<Post> posts = await Post()
          .where(PostFields.status, Status.live)
          .aggregate(<BsonDocument>[views], const PostCodec());
      expect(posts.single.title, 'c');
      expect(posts.single.exists, isTrue);
      List<BsonDocument> documents = await Post()
          .orderByDesc(PostFields.title)
          .offset(1)
          .limit(2)
          .aggregate(<BsonDocument>[], const BsonDocumentCodec());
      expect(
        documents.map((BsonDocument each) => each.getString('title')),
        <String>['c', 'b'],
      );
      List<Author> authors = await Post()
          .whereNotNull(PostFields.author)
          .orderBy(PostFields.title)
          .aggregate(<BsonDocument>[
            BsonDocument()..setDocument(
              r'$replaceRoot',
              BsonDocument()..setString('newRoot', r'$author'),
            ),
          ], const AuthorCodec());
      expect(authors.map((Author each) => each.name), <String>[
        'Aye',
        'Su',
        'Su',
      ]);
    });
  });

  test('indexes', () async {
    await Post().where(PostFields.title, 'd').delete();
    List<String> names = <String>[
      'title_1',
      'author.city_1_created_at_-1',
      'old_posts',
    ];
    expect(await Post().createIndexes(), names);
    // a second call changes nothing
    expect(await Post().createIndexes(), names);
    List<BsonDocument> all = await Mongo.database()
        .collection('posts')
        .listIndexes();
    expect(all, hasLength(4));
    expect(all[1].getBool('unique'), isTrue);
    expect(
      '${all[1].getDocument('partialFilterExpression')}',
      r'{"status":{"$eq":"live"}}',
    );
    expect('${all[2].getDocument('key')}', '{"author.city":1,"created_at":-1}');
    expect(all[3].getInt('expireAfterSeconds'), 30 * 24 * 3600);
    expect(await Note().createIndexes(), isEmpty);
  });

  group('connections', () {
    test('with a name, also for the models that a query reads', () async {
      Mongo.open(MongoConfig(url: url, name: 'archive', database: 'query2'));
      await Mongo.database('archive').collection('posts').drop();
      Post post = Post()
        ..title = 'old'
        ..withConnection('archive');
      await post.save();
      expect(await Post().where(PostFields.title, 'old').count(), 0);
      Post read = (await Post().withConnection('archive').find(post.id!))!;
      read.title = 'older';
      await read.save();
      await read.refresh();
      expect(
        await Post().withConnection('archive').max(PostFields.title),
        'older',
      );
      expect(await read.delete(), 1);
      expect(await Post().withConnection('archive').count(), 0);
    });

    test('insertMany() keeps the name in the models', () async {
      Mongo.open(MongoConfig(url: url, name: 'archive', database: 'query2'));
      await Mongo.database('archive').collection('posts').drop();
      QueryBuilder<Post> archive() => Post().withConnection('archive');
      Post post = Post()..title = 'old';
      await (Post()..withConnection('archive')).insertMany(<Post>[post]);
      post.title = 'older';
      await post.save();
      expect((await archive().find(post.id!))!.title, 'older');
      // and back to the default one
      Post other = Post()..withConnection('archive');
      await Post().insertMany(<Post>[other]);
      expect(await other.delete(), 1);
    });

    test('aggregate() keeps the name in the models', () async {
      Mongo.open(MongoConfig(url: url, name: 'archive', database: 'query2'));
      await Mongo.database('archive').collection('posts').drop();
      QueryBuilder<Post> archive() => Post().withConnection('archive');
      Post post = Post()..withConnection('archive');
      await post.save();
      Post read = (await archive().aggregate(
        <BsonDocument>[],
        const PostCodec(),
      )).single..title = 'new';
      await read.save();
      expect((await archive().find(post.id!))!.title, 'new');
    });

    test('one that is not open, and a URL with no database', () async {
      expect(
        () => Post().withConnection('none').get(),
        throwsA(
          isA<StateError>().having(
            (StateError e) => e.message,
            'message',
            contains('"none" is not open: call Mongo.open() first'),
          ),
        ),
      );
      expect(
        () => Mongo.open(const MongoConfig(url: 'mongodb://localhost:27017')),
        throwsA(
          isA<MongoException>().having(
            (MongoException e) => e.message,
            'message',
            contains('no database'),
          ),
        ),
      );
    });
  });
}
