part of 'bson.dart';

/// Something that writes itself as BSON: a filter, an update, a sort.
///
/// A [BsonDocument] is one. A query builder can be one too, and then its
/// fields go straight into the message to the server, with no document in
/// between.
abstract interface class BsonWritable {
  /// Writes the fields into the document that is open in [writer]. It does not
  /// open or close that document.
  void writeFields(BsonWriter writer);
}

/// Reads and writes the documents of a collection as objects of type [T], with
/// no [BsonDocument] in between.
///
/// ```dart
/// final class PostCodec implements BsonCodec<Post> {
///   const PostCodec();
///
///   static final BsonFields _fields = BsonFields(<String>['_id', 'title']);
///
///   @override
///   Post read(BsonReader reader) {
///     Post post = Post();
///     while (true) {
///       switch (reader.nextField(_fields)) {
///         case 0:
///           post.id = reader.readObjectId();
///         case 1:
///           post.title = reader.readString();
///         case BsonFields.end:
///           return post;
///       }
///     }
///   }
///
///   @override
///   void write(BsonWriter writer, Post value) {
///     writer.writeObjectId('_id', value.id);
///     writer.writeString('title', value.title);
///   }
/// }
/// ```
abstract interface class BsonCodec<T> {
  /// Reads the fields of the document that [reader] is in, to its end.
  T read(BsonReader reader);

  /// Writes the fields of [value] into the document that is open in [writer].
  /// It does not open or close that document.
  void write(BsonWriter writer, T value);
}

/// For data with no model: a row is a [BsonDocument].
final class BsonDocumentCodec implements BsonCodec<BsonDocument> {
  const BsonDocumentCodec();

  @override
  BsonDocument read(BsonReader reader) => reader._rest();

  @override
  void write(BsonWriter writer, BsonDocument value) =>
      value.writeFields(writer);
}
