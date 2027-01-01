/// Makes a class a model: one document of a collection.
///
/// `dox_mongo_builder` writes the class `PostGenerator` for a class `Post`. It
/// also writes `PostFields`, the fields for the queries, and `PostCodec`.
///
/// ```dart
/// part 'post.g.dart';
///
/// @MongoModel(collection: 'posts')
/// class Post extends PostGenerator {
///   @Field()
///   String? title;
/// }
/// ```
final class MongoModel {
  const MongoModel({
    this.collection,
    this.timestamps = true,
    this.softDelete = false,
  });

  /// The name of the collection. The default is the class name in snake case:
  /// `BlogPost` is in `blog_post`.
  final String? collection;

  /// Keeps the times of the first and the last save in `created_at` and
  /// `updated_at`.
  final bool timestamps;

  /// `delete()` keeps the document and sets `deleted_at`. Queries then leave it
  /// out, and `restore()` brings it back.
  final bool softDelete;
}

/// Makes a class a document inside another one, or a row of `getAs()` and
/// `aggregate()`.
///
/// All its public fields are stored. It needs a constructor that takes them by
/// name or position. A field that is not in the constructor must not be final.
///
/// ```dart
/// @Embedded()
/// class Author {
///   const Author({required this.name, this.city});
///   final String name;
///   final String? city;
/// }
/// ```
final class Embedded {
  const Embedded();
}

/// A field of a model that is stored. In an `@Embedded()` class it is only
/// needed for the options.
final class Field {
  const Field({this.name, this.hidden = false});

  /// The name in the database and in JSON. The default is the name of the field
  /// in snake case: `categoryId` is `category_id`.
  final String? name;

  /// Leaves the field out of JSON, eg. a password. It is stored as usual.
  final bool hidden;
}
