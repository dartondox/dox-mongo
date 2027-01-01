import 'package:dox_mongo_driver/bson.dart';

/// What `insertOne` did.
final class MongoInsertResult {
  const MongoInsertResult(this.insertedId);

  /// The `_id` of the new document. An [ObjectId] when the document had none.
  final BsonValue insertedId;
}

/// What `insertMany` did.
final class MongoInsertManyResult {
  const MongoInsertManyResult(this.insertedIds);

  /// The `_id` of each new document, in the order of the call.
  final List<BsonValue> insertedIds;

  int get insertedCount => insertedIds.length;
}

/// What an update or a replace did.
final class MongoUpdateResult {
  const MongoUpdateResult({
    required this.matchedCount,
    required this.modifiedCount,
    this.upsertedId,
  });

  /// How many documents the filter found.
  final int matchedCount;

  /// How many of them have other values now.
  final int modifiedCount;

  /// The `_id` of the new document, when `upsert` made one.
  final BsonValue? upsertedId;
}

/// What a delete did.
final class MongoDeleteResult {
  const MongoDeleteResult(this.deletedCount);

  final int deletedCount;
}

/// What a list of writes did.
final class MongoBulkResult {
  const MongoBulkResult({
    this.insertedIds = const <BsonValue>[],
    this.matchedCount = 0,
    this.modifiedCount = 0,
    this.deletedCount = 0,
    this.upserts = const <MongoUpsert>[],
  });

  /// The `_id` of each new document, in the order of the call. Not those of
  /// [upserts].
  final List<BsonValue> insertedIds;

  int get insertedCount => insertedIds.length;

  /// How many documents the filters of the updates found.
  final int matchedCount;

  /// How many of them have other values now.
  final int modifiedCount;
  final int deletedCount;

  /// The updates that found nothing, and made a new document.
  final List<MongoUpsert> upserts;
}

/// A new document of an update with `upsert: true`.
final class MongoUpsert {
  const MongoUpsert(this.index, this.id);

  /// The place of the update in the list of the call.
  final int index;

  /// The `_id` of the new document.
  final BsonValue id;
}
