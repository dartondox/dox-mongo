import 'package:dox_mongo/dox_mongo.dart';
import 'package:test/test.dart';

import 'models/author.dart';
import 'models/others.dart';
import 'models/post.dart';
import 'mongo_server.dart';

/// A value of a request is always a value, and never an operator of MongoDB.
void main() {
  setUpAll(() => MongoTestServer.open('injection'));
  tearDownAll(Mongo.close);

  setUp(() async {
    await Mongo.database().collection('posts').drop();
    await Mongo.database().collection('all_types').drop();
  });

  /// What an attacker sends: it would be true for all documents.
  BsonDocument anything() => BsonDocument()..setString(r'$gt', '');

  test('a document with an operator is only equal to itself', () async {
    AllTypes safe = AllTypes()..data = (BsonDocument()..setString('a', 'b'));
    AllTypes same = AllTypes()..data = anything();
    await AllTypes().insertMany(<AllTypes>[safe, same]);
    for (QueryBuilder<AllTypes> query in <QueryBuilder<AllTypes>>[
      AllTypes().where(AllTypesFields.data, anything()),
      AllTypes().count2Is(7).where(AllTypesFields.data, anything()),
    ]) {
      expect((await query.get()).single.id, same.id);
    }
    // the server refuses an operator in a list, and runs nothing
    await expectLater(
      AllTypes().whereIn(AllTypesFields.data, <BsonDocument>[
        anything(),
      ]).delete(),
      throwsA(isA<MongoServerException>()),
    );
    expect(await AllTypes().count(), 2);
    expect(await AllTypes().where(AllTypesFields.data, anything()).delete(), 1);
    expect((await AllTypes().get()).single.id, safe.id);
  });

  test('a document with an operator is set and saved as it is', () async {
    AllTypes row = AllTypes()..data = (BsonDocument()..setInt('a', 1));
    await row.save();
    await AllTypes().where(AllTypesFields.id, row.id!).update(
      <Change<AllTypes>>[AllTypesFields.data.set(anything())],
    );
    expect('${(await AllTypes().find(row.id!))!.data}', r'{"$gt":""}');
    row.data = BsonDocument()
      ..setDocument(r'$inc', BsonDocument()..setInt('count2', 5));
    await row.save();
    AllTypes read = (await AllTypes().find(row.id!))!;
    expect('${read.data}', r'{"$inc":{"count2":5}}');
    expect(read.count2, 7);
  });

  test('push() and pull() take a document as an item', () async {
    Bag bag = Bag()
      ..items = <BsonDocument>[
        BsonDocument()..setInt('n', 1),
        BsonDocument()..setInt('n', 2),
      ];
    await bag.save();
    BsonDocument each = BsonDocument()
      ..setArray(r'$each', BsonArray.ints(<int>[7, 8]));
    await bag.update(<Change<Bag>>[BagFields.items.push(each)]);
    expect(bag.items, hasLength(3));
    expect('${bag.items!.last}', r'{"$each":[7,8]}');
    // as a condition it would remove the items with an n
    BsonDocument condition = BsonDocument()
      ..setDocument('n', BsonDocument()..setInt(r'$gt', 0));
    await bag.update(<Change<Bag>>[BagFields.items.pull(condition)]);
    expect(bag.items, hasLength(3));
    await bag.update(<Change<Bag>>[BagFields.items.pull(each)]);
    expect(bag.items, hasLength(2));
    await bag.update(<Change<Bag>>[
      BagFields.items.pull(BsonDocument()..setInt('n', 1)),
    ]);
    expect('${bag.items}', '[{"n":2}]');
  });

  test('text is text', () async {
    Post post = Post()
      ..title = r'$title'
      ..author = const Author(name: r'{"$ne":null}');
    await post.save();
    expect(await Post().where(PostFields.title, r'{"$ne":""}').count(), 0);
    expect(await Post().where(PostFields.title, r'$title').count(), 1);
    expect(
      await Post().where(PostFields.author.name, r'{"$ne":null}').count(),
      1,
    );
    await post.update(<Change<Post>>[PostFields.title.set(r'$$ROOT')]);
    expect(post.title, r'$$ROOT');
  });
}

extension on QueryBuilder<AllTypes> {
  QueryBuilder<AllTypes> count2Is(int value) =>
      where(AllTypesFields.count2, value);
}
