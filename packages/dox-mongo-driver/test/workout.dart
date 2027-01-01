import 'dart:isolate';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

import 'mongo_server.dart';

/// All features in a short form, for a test in many isolates. It is also an
/// app, which `Isolate.spawnUri` starts in an isolate group of its own.
Future<void> main(List<String> arguments, SendPort to) async =>
    to.send(await Workout.tryRun(int.parse(arguments[0]), arguments[1]));

abstract final class Workout {
  /// What [tryRun] gives for a good run.
  static const String good = 'good';

  /// Gives the error as text.
  static Future<String> tryRun(int handle, String name) async {
    MongoClient client = MongoClient.fromHandle(handle);
    try {
      await _run(client.database('workout'), name);
      return good;
    } on Object catch (error, stack) {
      return '$error\n$stack';
    } finally {
      client.close();
    }
  }

  static Future<void> _run(MongoDatabase db, String name) async {
    MongoCollection<BsonDocument> rows = db.collection(name);
    Doc all = Doc('{}');
    Doc one = Doc('{"_id":1}');
    Doc more = Doc(r'{"$inc":{"n":1}}');
    await rows.drop();
    await db.createCollection(name);
    await rows.insertMany(<BsonDocument>[
      for (int i = 0; i < 1000; i++)
        BsonDocument()
          ..setInt('_id', i)
          ..setInt('n', 0)
          ..setString('text', '$name $i'),
    ]);
    await rows.insertOne(Doc('{"_id":1000,"n":0}'));
    for (int round = 0; round < 3; round++) {
      List<BsonDocument> list = await rows.find(all, batchSize: 300).toList();
      _same(list.length, 1001);
      _same(list[1].getString('text'), '$name 1');
      int count = 0;
      await for (BsonDocument _ in rows.find(all, batchSize: 50)) {
        if (++count == 120) break;
      }
      List<BsonDocument?> found = await Future.wait(<Future<BsonDocument?>>[
        for (int i = 0; i < 40; i++)
          rows.findOne(BsonDocument()..setInt('_id', i)),
      ]);
      for (int i = 0; i < 40; i++) {
        _same(found[i]!.getString('text'), '$name $i');
      }
    }
    _same((await rows.updateOne(one, more)).modifiedCount, 1);
    _same((await rows.updateMany(all, more)).modifiedCount, 1001);
    _same((await rows.findOneAndUpdate(one, more))!.getInt('n'), 2);
    await rows.replaceOne(one, Doc('{"n":9}'));
    await rows.findOneAndReplace(one, Doc('{"n":10}'));
    _same((await rows.findOneAndDelete(one))!.getInt('n'), 10);
    await rows.bulkWrite(<MongoWrite<BsonDocument>>[
      InsertOne<BsonDocument>(Doc('{"_id":1}')),
      DeleteOne<BsonDocument>(Doc('{"_id":2}')),
    ]);
    _same((await rows.deleteOne(one)).deletedCount, 1);
    _same((await rows.deleteMany(Doc('{"_id":3}'))).deletedCount, 1);
    _same(await rows.countDocuments(all), 998);
    _same(await rows.estimatedDocumentCount(), 998);
    _same((await rows.distinct('n', all)).length, 1);
    _same(
      (await rows.aggregate(<BsonWritable>[
        Doc(r'{"$count":"n"}'),
      ]).toList()).single.getInt('n'),
      998,
    );
    await rows.createIndexes(<MongoIndex>[MongoIndex(Doc('{"n":1}'))]);
    await rows.dropIndex('n_1');
    _same((await rows.listIndexes()).length, 1);
    try {
      await rows.insertOne(Doc('{"_id":5}'));
      throw StateError('no error for a duplicate key');
    } on MongoWriteException catch (e) {
      _same(e.isDuplicateKey, true);
    }
    _same(
      (await db.listCollections(
        filter: BsonDocument()..setString('name', name),
      )).length,
      1,
    );
    await rows.drop();
  }

  static void _same(Object? got, Object? wanted) {
    if (got != wanted) throw StateError('got $got, not $wanted');
  }
}
