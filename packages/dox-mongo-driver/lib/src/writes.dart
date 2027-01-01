import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';

/// The command of a write, and the name of its list.
enum WriteKind {
  insert('documents'),
  update('updates'),
  delete('deletes');

  const WriteKind(this.documents);

  final String documents;
}

/// One write of `bulkWrite`. [T] is the type of the documents of the
/// collection.
sealed class MongoWrite<T> {
  const MongoWrite();

  /// For the driver: the command that it goes into.
  WriteKind get kind;

  /// For the driver: it can change more than one document. The server can not
  /// see then if it was done already, so the driver never sends it again.
  bool get isMany => false;

  /// For the driver: writes the item of the command, a whole document.
  void writeTo(BsonWriter out, BsonCodec<T> codec);
}

/// A new document. Without an `_id`, it gets a new `ObjectId`.
final class InsertOne<T> extends MongoWrite<T> {
  const InsertOne(this.document);

  final T document;

  @override
  WriteKind get kind => WriteKind.insert;

  @override
  void writeTo(BsonWriter out, BsonCodec<T> codec) {
    out.startDocument();
    codec.write(out, document);
    out.end();
  }
}

/// What all updates have.
sealed class _Update<T> extends MongoWrite<T> {
  const _Update(
    this.filter, {
    required this.upsert,
    required this.hint,
    required this.collation,
  });

  /// Which documents.
  final BsonWritable filter;

  /// Makes a new document when the [filter] finds none.
  final bool upsert;

  /// The name of the index to use.
  final String? hint;

  /// How texts are compared, eg. `{locale: 'en', strength: 2}` for any case.
  final BsonWritable? collation;

  @override
  WriteKind get kind => WriteKind.update;

  void _write(
    BsonWriter out,
    void Function(BsonWriter out) change, {
    required bool many,
    required bool isReplace,
    List<BsonWritable>? arrayFilters,
  }) {
    out.startDocument();
    Fields.document(out, 'q', filter);
    out.startDocument('u');
    int start = out.len;
    change(out);
    Fields.checkUpdate(out, start, isReplace: isReplace);
    out.end();
    if (many) out.writeBool('multi', true);
    if (upsert) out.writeBool('upsert', true);
    Fields.optionalDocument(out, 'collation', collation);
    Fields.documents(out, 'arrayFilters', arrayFilters);
    if (hint != null) out.writeString('hint', hint!);
    out.end();
  }
}

/// Changes the first document that the [filter] finds.
final class UpdateOne<T> extends _Update<T> {
  const UpdateOne(
    super.filter,
    this.update, {
    super.upsert = false,
    super.hint,
    super.collation,
    this.arrayFilters,
  });

  /// The changes, eg. `{$set: {title: 'Hello'}}`.
  final BsonWritable update;

  /// Which items of an array change, for a name like `tags.$[tag]`.
  final List<BsonWritable>? arrayFilters;

  @override
  void writeTo(BsonWriter out, BsonCodec<T> codec) => _write(
    out,
    update.writeFields,
    many: false,
    isReplace: false,
    arrayFilters: arrayFilters,
  );
}

/// Changes all documents that the [filter] finds.
final class UpdateMany<T> extends _Update<T> {
  const UpdateMany(
    super.filter,
    this.update, {
    super.upsert = false,
    super.hint,
    super.collation,
    this.arrayFilters,
  });

  /// The changes, eg. `{$inc: {views: 1}}`.
  final BsonWritable update;

  /// See [UpdateOne.arrayFilters].
  final List<BsonWritable>? arrayFilters;

  @override
  bool get isMany => true;

  @override
  void writeTo(BsonWriter out, BsonCodec<T> codec) => _write(
    out,
    update.writeFields,
    many: true,
    isReplace: false,
    arrayFilters: arrayFilters,
  );
}

/// Puts [document] in the place of the first one that the [filter] finds. The
/// `_id` stays.
final class ReplaceOne<T> extends _Update<T> {
  const ReplaceOne(
    super.filter,
    this.document, {
    super.upsert = false,
    super.hint,
    super.collation,
  });

  final T document;

  @override
  void writeTo(BsonWriter out, BsonCodec<T> codec) {
    void change(BsonWriter out) => codec.write(out, document);
    _write(out, change, many: false, isReplace: true);
  }
}

/// Deletes the first document that the [filter] finds.
final class DeleteOne<T> extends _Delete<T> {
  const DeleteOne(super.filter, {super.hint, super.collation});

  @override
  void writeTo(BsonWriter out, BsonCodec<T> codec) => _write(out, 1);
}

/// Deletes all documents that the [filter] finds.
final class DeleteMany<T> extends _Delete<T> {
  const DeleteMany(super.filter, {super.hint, super.collation});

  @override
  bool get isMany => true;

  @override
  void writeTo(BsonWriter out, BsonCodec<T> codec) => _write(out, 0);
}

sealed class _Delete<T> extends MongoWrite<T> {
  const _Delete(this.filter, {required this.hint, required this.collation});

  /// Which documents.
  final BsonWritable filter;

  /// The name of the index to use.
  final String? hint;

  /// See [UpdateOne.collation].
  final BsonWritable? collation;

  @override
  WriteKind get kind => WriteKind.delete;

  /// [limit]: 0 for all.
  void _write(BsonWriter out, int limit) {
    out.startDocument();
    Fields.document(out, 'q', filter);
    out.writeInt('limit', limit);
    Fields.optionalDocument(out, 'collation', collation);
    if (hint != null) out.writeString('hint', hint!);
    out.end();
  }
}
