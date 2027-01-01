import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';

/// An index for `createIndexes`.
final class MongoIndex implements BsonWritable {
  /// [name]: the default comes from the [keys], eg. `email_1`.
  MongoIndex(
    this.keys, {
    String? name,
    this.unique = false,
    this.sparse = false,
    this.expireAfter,
    this.partialFilter,
    this.collation,
  }) : name = name ?? _nameOf(keys);

  /// The fields and their order, eg. `{email: 1}` or `{created_at: -1}`.
  final BsonDocument keys;
  final String name;

  /// No two documents can have the same value.
  final bool unique;

  /// Only the documents that have the field.
  final bool sparse;

  /// The server deletes a document this long after the time in the field. Exact
  /// to the second.
  final Duration? expireAfter;

  /// Only the documents that this filter finds.
  final BsonWritable? partialFilter;

  /// How texts are compared.
  final BsonWritable? collation;

  static String _nameOf(BsonDocument keys) => <String>[
    for (String field in keys.names) ...<String>[field, '${keys[field]}'],
  ].join('_');

  @override
  void writeFields(BsonWriter writer) {
    Fields.document(writer, 'key', keys);
    writer.writeString('name', name);
    if (unique) writer.writeBool('unique', true);
    if (sparse) writer.writeBool('sparse', true);
    Duration? expireAfter = this.expireAfter;
    if (expireAfter != null) {
      writer.writeInt('expireAfterSeconds', expireAfter.inSeconds);
    }
    Fields.optionalDocument(writer, 'partialFilterExpression', partialFilter);
    Fields.optionalDocument(writer, 'collation', collation);
  }
}
