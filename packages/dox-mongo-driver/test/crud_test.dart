import 'dart:typed_data';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';

/// A class of an app, as the generated code reads and writes it.
final class Post {
  Post(this.title, this.views, {this.id});

  ObjectId? id;
  String title;
  int views;
}

final class PostCodec implements BsonCodec<Post> {
  const PostCodec();

  static final BsonFields _fields = BsonFields(<String>[
    '_id',
    'title',
    'views',
  ]);

  @override
  Post read(BsonReader reader) {
    Post post = Post('', 0);
    while (true) {
      switch (reader.nextField(_fields)) {
        case 0:
          post.id = reader.readObjectId();
        case 1:
          post.title = reader.readString();
        case 2:
          post.views = reader.readInt();
        case BsonFields.end:
          return post;
      }
    }
  }

  @override
  void write(BsonWriter writer, Post value) {
    ObjectId? id = value.id;
    if (id != null) writer.writeObjectId('_id', id);
    writer
      ..writeString('title', value.title)
      ..writeInt('views', value.views);
  }
}

/// A filter with no document, as a query builder has it.
final class MoreViews implements BsonWritable {
  const MoreViews(this.views);

  final int views;

  @override
  void writeFields(BsonWriter writer) => writer
    ..startDocument('views')
    ..writeInt(r'$gt', views)
    ..end();
}

Matcher throwsServer(int code) => throwsA(
  isA<MongoServerException>().having(
    (MongoServerException e) => e.code,
    'code',
    code,
  ),
);

Future<List<String>> jsonOf(MongoCursor<BsonDocument> cursor) async => <String>[
  for (BsonDocument row in await cursor.toList()) '$row',
];

void main() {
  late MongoClient client;
  late MongoDatabase db;
  late MongoCollection<BsonDocument> posts;
  Doc all = Doc('{}');

  setUpAll(() async {
    MongoTestServer server = await MongoTestServer.start();
    client = MongoClient.open(server.url());
    expect(client.defaultDatabase, 'test');
    db = client.database('crud');
  });

  setUp(() async {
    posts = db.collection('posts');
    await posts.drop();
    await posts.insertMany(<BsonDocument>[
      Doc('{"_id":1,"title":"a","views":10,"tags":["x","y"]}'),
      Doc('{"_id":2,"title":"B","views":20,"tags":["y"]}'),
      Doc('{"_id":3,"title":"c","views":30,"tags":[]}'),
    ]);
  });

  tearDownAll(() => client.close());

  group('find', () {
    test('filter, projection, sort, skip and limit', () async {
      expect(
        await jsonOf(
          posts.find(
            Doc(r'{"views":{"$gte":10}}'),
            projection: Doc('{"title":1,"_id":0}'),
            sort: Doc('{"views":-1}'),
            skip: 1,
            limit: 1,
          ),
        ),
        <String>['{"title":"B"}'],
      );
      expect(await posts.find(Doc('{"_id":9}')).toList(), isEmpty);
    });

    test('hint, collation, maxTime and comment', () async {
      await posts.createIndexes(<MongoIndex>[
        MongoIndex(Doc('{"title":1}'), name: 'by_title'),
      ]);
      expect(
        await posts
            .find(
              Doc('{"title":"b"}'),
              collation: Doc('{"locale":"en","strength":2}'),
              maxTime: const Duration(seconds: 5),
              comment: 'a test',
            )
            .length,
        1,
      );
      expect(await posts.find(all, hint: 'by_title').length, 3);
      await expectLater(
        posts.find(all, hint: 'no_such_index').toList(),
        throwsServer(2),
      );
    });

    test('findOne', () async {
      expect('${await posts.findOne(Doc('{"_id":2}'))}', contains('"B"'));
      expect(await posts.findOne(Doc('{"_id":9}')), isNull);
      expect(
        '${await posts.findOne(all, sort: Doc('{"_id":-1}'), skip: 1, projection: Doc('{"_id":1}'))}',
        '{"_id":2}',
      );
      // a collection that is not there
      expect(await db.collection('nothing').findOne(all), isNull);
    });

    test('a negative number', () {
      expect(() => posts.find(all, limit: -1), throwsArgumentError);
      expect(() => posts.find(all, skip: -1), throwsArgumentError);
      expect(() => posts.find(all, batchSize: -1), throwsArgumentError);
    });
  });

  test('aggregate, also into another collection', () async {
    expect(
      await jsonOf(
        posts.aggregate(<BsonWritable>[
          Doc(r'{"$match":{"_id":{"$lt":3}}}'),
          Doc(r'{"$group":{"_id":null,"sum":{"$sum":"$views"}}}'),
        ]),
      ),
      <String>['{"_id":null,"sum":30}'],
    );
    expect(
      await posts.aggregate(<BsonWritable>[Doc(r'{"$out":"copy"}')]).toList(),
      isEmpty,
    );
    expect(await db.collection('copy').countDocuments(all), 3);
    expect(
      await jsonOf(
        db.aggregate(<BsonWritable>[Doc(r'{"$documents":[{"a":1}]}')]),
      ),
      <String>['{"a":1}'],
    );
  });

  test('counts and distinct', () async {
    expect(await posts.countDocuments(Doc('{"tags":"y"}')), 2);
    expect(await posts.countDocuments(all, skip: 1, limit: 1), 1);
    expect(await posts.countDocuments(Doc('{"_id":9}')), 0);
    expect(await posts.estimatedDocumentCount(), 3);
    expect(await db.collection('nothing').estimatedDocumentCount(), 0);
    expect(await posts.distinct('tags', all), <BsonValue>[
      const BsonString('x'),
      const BsonString('y'),
    ]);
  });

  group('insert', () {
    test('a document with no _id gets one, as the first field', () async {
      Doc document = Doc('{"title":"d"}');
      MongoInsertResult result = await posts.insertOne(document);
      expect(result.insertedId, isA<ObjectId>());
      expect(document.contains('_id'), isFalse);
      BsonDocument? saved = await posts.findOne(Doc('{"title":"d"}'));
      expect(saved!.names, <String>['_id', 'title']);
      expect(saved['_id'], result.insertedId);
      // also an empty one, and one whose _id is not the first
      await posts.insertOne(BsonDocument());
      MongoInsertResult last = await posts.insertOne(Doc('{"a":1,"_id":"k"}'));
      expect(last.insertedId, const BsonString('k'));
    });

    test('many, and an error in the middle', () async {
      MongoInsertManyResult result = await posts.insertMany(<BsonDocument>[
        Doc('{"_id":4}'),
        Doc('{"_id":5}'),
      ]);
      expect(result.insertedCount, 2);
      expect(result.insertedIds, <BsonValue>[BsonInt32(4), BsonInt32(5)]);

      List<BsonDocument> bad = <BsonDocument>[
        Doc('{"_id":6}'),
        Doc('{"_id":1}'),
        Doc('{"_id":7}'),
        Doc('{"_id":2}'),
      ];
      MongoWriteException e = await _failure(posts.insertMany(bad));
      expect(e.isDuplicateKey, isTrue);
      expect(e.code, 11000);
      expect(e.errors.single.index, 1);
      expect(e.result.insertedIds, <BsonValue>[BsonInt32(6)]);
      expect(await posts.countDocuments(Doc('{"_id":7}')), 0);

      await posts.deleteOne(Doc('{"_id":6}'));
      e = await _failure(posts.insertMany(bad, ordered: false));
      expect(
        <int>[for (MongoWriteError error in e.errors) error.index],
        <int>[1, 3],
      );
      expect(e.result.insertedIds, <BsonValue>[BsonInt32(6), BsonInt32(7)]);
    });

    test('no document at all', () async {
      await expectLater(
        posts.insertMany(<BsonDocument>[]),
        throwsArgumentError,
      );
    });
  });

  group('update', () {
    test('one, many and upsert', () async {
      MongoUpdateResult one = await posts.updateOne(
        Doc('{"_id":1}'),
        Doc(r'{"$set":{"views":11}}'),
      );
      expect(
        (one.matchedCount, one.modifiedCount, one.upsertedId),
        (1, 1, null),
      );
      MongoUpdateResult many = await posts.updateMany(
        all,
        Doc(r'{"$set":{"views":11}}'),
        comment: 'x',
      );
      expect((many.matchedCount, many.modifiedCount), (3, 2));
      MongoUpdateResult upsert = await posts.updateOne(
        Doc('{"_id":9}'),
        Doc(r'{"$set":{"views":1}}'),
        upsert: true,
      );
      expect((upsert.matchedCount, upsert.modifiedCount), (0, 0));
      expect(upsert.upsertedId, BsonInt32(9));
    });

    test('items of an array, and a collation', () async {
      await posts.updateOne(
        Doc('{"title":"A"}'),
        Doc(r'{"$set":{"tags.$[t]":"z"}}'),
        arrayFilters: <BsonWritable>[Doc('{"t":"y"}')],
        collation: Doc('{"locale":"en","strength":2}'),
      );
      expect(
        '${(await posts.findOne(Doc('{"_id":1}')))!['tags']}',
        '["x","z"]',
      );
    });

    test('a whole document in an update would lose the other fields', () async {
      for (Doc bad in <Doc>[Doc('{"views":1}'), all]) {
        await expectLater(
          () async => posts.updateOne(Doc('{"_id":1}'), bad),
          throwsArgumentError,
        );
        await expectLater(
          () async => posts.findOneAndUpdate(Doc('{"_id":1}'), bad),
          throwsArgumentError,
        );
      }
      Doc operator = Doc(r'{"$set":{"views":1}}');
      await expectLater(
        () async => posts.replaceOne(Doc('{"_id":1}'), operator),
        throwsArgumentError,
      );
      await expectLater(
        () async => posts.findOneAndReplace(Doc('{"_id":1}'), operator),
        throwsArgumentError,
      );
    });

    test('replace', () async {
      await posts.replaceOne(Doc('{"_id":1}'), Doc('{"title":"new"}'));
      expect(
        '${await posts.findOne(Doc('{"_id":1}'))}',
        '{"_id":1,"title":"new"}',
      );
      await posts.replaceOne(Doc('{"_id":1}'), all);
      expect('${await posts.findOne(Doc('{"_id":1}'))}', '{"_id":1}');
    });
  });

  test('delete', () async {
    expect((await posts.deleteOne(all)).deletedCount, 1);
    expect((await posts.deleteMany(all)).deletedCount, 2);
    expect((await posts.deleteMany(all)).deletedCount, 0);
  });

  test('find and change in one step', () async {
    Doc one = Doc('{"_id":1}');
    BsonDocument? before = await posts.findOneAndUpdate(
      one,
      Doc(r'{"$inc":{"views":1}}'),
      projection: Doc('{"views":1}'),
    );
    expect('$before', '{"_id":1,"views":10}');
    BsonDocument? after = await posts.findOneAndUpdate(
      all,
      Doc(r'{"$inc":{"views":1}}'),
      sort: Doc('{"_id":1}'),
      returnNew: true,
    );
    expect(after!.getInt('views'), 12);
    expect(
      await posts.findOneAndUpdate(Doc('{"_id":8}'), Doc(r'{"$set":{"a":1}}')),
      isNull,
    );
    expect(
      '${await posts.findOneAndReplace(Doc('{"_id":8}'), Doc('{"b":1}'), upsert: true, returnNew: true)}',
      '{"_id":8,"b":1}',
    );
    expect(
      '${await posts.findOneAndDelete(Doc('{"_id":8}'))}',
      contains('"b"'),
    );
    expect(await posts.findOneAndDelete(Doc('{"_id":8}')), isNull);
  });

  group('bulkWrite', () {
    List<MongoWrite<BsonDocument>> writes() => <MongoWrite<BsonDocument>>[
      InsertOne<BsonDocument>(Doc('{"_id":4,"views":1}')),
      UpdateOne<BsonDocument>(Doc('{"_id":1}'), Doc(r'{"$set":{"views":1}}')),
      DeleteOne<BsonDocument>(Doc('{"_id":2}')),
      InsertOne<BsonDocument>(Doc('{"_id":5,"views":1}')),
      UpdateMany<BsonDocument>(
        Doc('{"views":1}'),
        Doc(r'{"$set":{"views":2}}'),
      ),
      ReplaceOne<BsonDocument>(Doc('{"_id":6}'), Doc('{"r":1}'), upsert: true),
      DeleteMany<BsonDocument>(Doc('{"_id":{"\$gte":5}}')),
    ];

    test('in order', () async {
      MongoBulkResult result = await posts.bulkWrite(writes());
      expect(result.insertedIds, <BsonValue>[BsonInt32(4), BsonInt32(5)]);
      expect((result.matchedCount, result.modifiedCount), (4, 4));
      expect(result.deletedCount, 3);
      expect(result.upserts.single.index, 5);
      expect(result.upserts.single.id, BsonInt32(6));
    });

    test('in any order, the places are those of the list', () async {
      List<MongoWrite<BsonDocument>> mixed = <MongoWrite<BsonDocument>>[
        DeleteOne<BsonDocument>(Doc('{"_id":2}')),
        InsertOne<BsonDocument>(Doc('{"_id":1}')),
        ReplaceOne<BsonDocument>(
          Doc('{"_id":7}'),
          Doc('{"r":1}'),
          upsert: true,
        ),
        InsertOne<BsonDocument>(Doc('{"_id":8}')),
        InsertOne<BsonDocument>(Doc('{"_id":3}')),
      ];
      MongoWriteException e = await _failure(
        posts.bulkWrite(mixed, ordered: false),
      );
      expect(
        <int>[for (MongoWriteError error in e.errors) error.index],
        <int>[1, 4],
      );
      expect(e.result.insertedIds, <BsonValue>[BsonInt32(8)]);
      expect(e.result.upserts.single.index, 2);
      expect(e.result.deletedCount, 1);
    });

    test('the first error ends it', () async {
      MongoWriteException e = await _failure(
        posts.bulkWrite(<MongoWrite<BsonDocument>>[
          DeleteOne<BsonDocument>(Doc('{"_id":3}')),
          InsertOne<BsonDocument>(Doc('{"_id":1}')),
          DeleteOne<BsonDocument>(Doc('{"_id":2}')),
        ]),
      );
      expect(e.errors.single.index, 1);
      expect(e.result.deletedCount, 1);
      expect(await posts.countDocuments(all), 2);
    });
  });

  test('objects of the app, with no document in between', () async {
    MongoCollection<Post> typed = db
        .collection('typed')
        .withCodec(const PostCodec());
    await typed.drop();
    MongoInsertResult result = await typed.insertOne(Post('a', 1));
    await typed.insertMany(<Post>[Post('b', 2), Post('c', 3)]);
    Post? first = await typed.findOne(const MoreViews(0));
    expect(first!.id, result.insertedId);
    List<Post> found = await typed.find(const MoreViews(1)).toList();
    expect(<String>[for (Post post in found) post.title], <String>['b', 'c']);
    first.title = 'z';
    await typed.replaceOne(
      BsonDocument()..setObjectId('_id', first.id!),
      first,
    );
    Post? last = await typed.findOneAndUpdate(
      Doc('{"title":"z"}'),
      Doc(r'{"$inc":{"views":5}}'),
      returnNew: true,
    );
    expect(last!.views, 6);
  });

  test('indexes', () async {
    expect(
      await posts.createIndexes(<MongoIndex>[
        MongoIndex(Doc('{"title":1,"views":-1}'), unique: true),
        MongoIndex(Doc('{"body":"text"}')),
        MongoIndex(
          Doc('{"at":1}'),
          name: 'ttl',
          sparse: true,
          expireAfter: const Duration(hours: 1),
        ),
        MongoIndex(
          Doc('{"x":1}'),
          partialFilter: Doc(r'{"x":{"$gt":1}}'),
          collation: Doc('{"locale":"en"}'),
        ),
      ]),
      <String>['title_1_views_-1', 'body_text', 'ttl', 'x_1'],
    );
    List<BsonDocument> indexes = await posts.listIndexes();
    expect(
      <String>[for (BsonDocument index in indexes) index.getString('name')],
      <String>['_id_', 'title_1_views_-1', 'body_text', 'ttl', 'x_1'],
    );
    expect(indexes[1].getBool('unique'), isTrue);
    expect(indexes[3].getInt('expireAfterSeconds'), 3600);
    await expectLater(
      posts.insertOne(Doc('{"title":"a","views":10}')),
      throwsServer(11000),
    );
    await posts.dropIndex('ttl');
    await expectLater(posts.dropIndex('ttl'), throwsServer(27));
    await expectLater(posts.dropIndex('*'), throwsArgumentError);
    expect(await posts.listIndexes(), hasLength(4));
    expect(await db.collection('nothing').listIndexes(), isEmpty);
  });

  test('collections', () async {
    await db.collection('small').drop();
    await db.createCollection(
      'small',
      options: Doc('{"capped":true,"size":4096}'),
    );
    await expectLater(
      db.createCollection('small', options: Doc('{"capped":true,"size":1}')),
      throwsServer(48),
    );
    List<MongoCollectionInfo> infos = await db.listCollections(
      filter: Doc('{"name":"small"}'),
    );
    expect(infos.single.name, 'small');
    expect(infos.single.type, 'collection');
    expect(infos.single.options.getBool('capped'), isTrue);
    await db.collection('small').drop();
    await db.collection('small').drop();
    expect(await db.listCollections(filter: Doc('{"name":"small"}')), isEmpty);
  });

  test('runCommand', () async {
    Doc command = Doc('{"ping":1}');
    expect((await db.runCommand(command)).getDouble('ok'), 1);
    expect(command.names, <String>['ping']);
    await expectLater(db.runCommand(Doc('{"nothing":1}')), throwsServer(59));
    await expectLater(db.runCommand(all), throwsArgumentError);
  });

  test('every type comes back as it was', () async {
    BsonDocument types = BsonDocument(<(String, BsonValue)>[
      ('_id', const BsonString('types')),
      ('double', const BsonDouble(-1.5)),
      ('nan', const BsonDouble(double.nan)),
      ('string', const BsonString('héllo 😀 \u0000 end')),
      ('document', Doc(r'{"a":{"b":{}}}')),
      ('array', BsonArray(<BsonValue>[BsonInt32(1), BsonArray(), all])),
      ('binary', BsonBinary(Uint8List.fromList(<int>[0, 255]))),
      ('uuid', BsonBinary.uuid('73ffd264-44b3-4c69-90e8-e7d1dfc035d4')),
      ('undefined', const BsonUndefined()),
      ('objectId', ObjectId()),
      ('bool', const BsonBool(true)),
      ('time', BsonDateTime(DateTime.utc(1969, 1, 2, 3, 4, 5, 6))),
      ('far', const BsonDateTime.fromMilliseconds(0x7fffffffffffffff)),
      ('null', const BsonNull()),
      ('regex', BsonRegex('a.*', 'im')),
      ('pointer', BsonDbPointer('a.b', ObjectId())),
      ('code', const BsonCode('f()')),
      ('symbol', const BsonSymbol('s')),
      ('scope', BsonCodeWithScope('g()', Doc('{"x":1}'))),
      ('int32', BsonInt32(-0x80000000)),
      ('timestamp', BsonTimestamp(4000000000, 1)),
      ('int64', const BsonInt64(5)),
      ('decimal', Decimal128.parse('-1.50E+10')),
      ('min', const BsonMinKey()),
      ('max', const BsonMaxKey()),
    ]);
    await posts.insertOne(types);
    BsonDocument? back = await posts.findOne(Doc('{"_id":"types"}'));
    expect(back!.toBytes(), types.toBytes());
  });
}

Future<MongoWriteException> _failure(Future<Object?> work) async {
  try {
    await work;
  } on MongoWriteException catch (e) {
    return e;
  }
  throw StateError('it did not fail');
}
