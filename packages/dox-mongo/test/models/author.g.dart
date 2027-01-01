// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'author.dart';

// **************************************************************************
// DoxMongoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// Reads and writes [Author] as BSON.
final class AuthorCodec extends EmbeddedCodec<Author> {
  const AuthorCodec();

  static final BsonFields _names = BsonFields(const <String>['name', 'city']);

  @override
  List<String> get fields => const <String>['name', 'city'];

  @override
  Author read(BsonReader reader) {
    final BsonFields names = _names;
    String? v0;
    String? v1;

    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) v0 = reader.readString();
        case 1:
          if (!reader.isNull) v1 = reader.readString();

        case BsonFields.end:
          final Author value = Author(
            name: v0 ?? EmbeddedCodec.missing('Author', 'name'),
            city: v1,
          );
          return value;
      }
    }
  }

  @override
  void write(BsonWriter writer, Author value) {
    writer.writeString('name', value.name);
    if (value.city case String v) writer.writeString('city', v);
  }

  @override
  void writeJson(JsonWriter writer, Author value) {
    writer.startObject();
    writer.key('name');
    writer.string(value.name);
    writer.key('city');
    writer.string(value.city);
    writer.endObject();
  }
}

mixin _$AuthorPaths<M> {
  String get $path;
  bool get $hasItems;

  ModelField<M, String> get name =>
      ModelField<M, String>('${$path}.name', const StringCodec(), $hasItems);
  ModelField<M, String> get city =>
      ModelField<M, String>('${$path}.city', const StringCodec(), $hasItems);
}

/// The fields of a [Author] in the model [M].
final class AuthorFields<M>
    extends ModelFieldOf<M, Author, Author Function(Author)>
    with _$AuthorPaths<M> {
  const AuthorFields(String path, [bool isInList = false])
    : super(path, const AuthorCodec(), isInList);
}

/// The fields of the items of a list of [Author] in the model [M].
final class AuthorListFields<M>
    extends ModelFieldOf<M, List<Author>, List<Author> Function(List<Author>)>
    with _$AuthorPaths<M> {
  const AuthorListFields(String path, [bool isInList = false])
    : super(path, const ListCodec<Author>(AuthorCodec()), isInList);

  @override
  bool get $hasItems => true;
}

/// Reads and writes [Comment] as BSON.
final class CommentCodec extends EmbeddedCodec<Comment> {
  const CommentCodec();

  static final BsonFields _names = BsonFields(const <String>[
    'text',
    'likes',
    'by',
    'replies',
  ]);

  @override
  List<String> get fields => const <String>['text', 'likes', 'by', 'replies'];

  @override
  Comment read(BsonReader reader) {
    final BsonFields names = _names;
    String? v0;
    int? v1;
    Author? v2;
    List<Comment>? v3;

    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) v0 = reader.readString();
        case 1:
          if (!reader.isNull) v1 = reader.readInt();
        case 2:
          if (!reader.isNull) v2 = const AuthorCodec().readValue(reader);
        case 3:
          if (!reader.isNull)
            v3 = const ListCodec<Comment>(CommentCodec()).readValue(reader);

        case BsonFields.end:
          final Comment value = Comment(
            v0 ?? EmbeddedCodec.missing('Comment', 'text'),
            likes: v1 ?? 0,
          );
          if (v2 != null) value.by = v2;
          if (v3 != null) value.replies = v3;
          return value;
      }
    }
  }

  @override
  void write(BsonWriter writer, Comment value) {
    writer.writeString('text', value.text);
    writer.writeInt('likes', value.likes);
    if (value.by case Author v) const AuthorCodec().writeValue(writer, 'by', v);
    if (value.replies case List<Comment> v)
      const ListCodec<Comment>(CommentCodec()).writeValue(writer, 'replies', v);
  }

  @override
  void writeJson(JsonWriter writer, Comment value) {
    writer.startObject();
    writer.key('text');
    writer.string(value.text);
    writer.key('likes');
    writer.integer(value.likes);
    writer.key('by');
    if (value.by case Author v) {
      const AuthorCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('replies');
    if (value.replies case List<Comment> v) {
      const ListCodec<Comment>(CommentCodec()).writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.endObject();
  }

  @override
  Comment copy(Comment value) => Comment(value.text, likes: value.likes)
    ..by = value.by
    ..replies = const ListCodec<Comment>(CommentCodec())
        .copyOrNull(value.replies);
}

mixin _$CommentPaths<M> {
  String get $path;
  bool get $hasItems;

  ModelField<M, String> get text =>
      ModelField<M, String>('${$path}.text', const StringCodec(), $hasItems);
  ModelField<M, int> get likes =>
      ModelField<M, int>('${$path}.likes', const IntCodec(), $hasItems);
  AuthorFields<M> get by => AuthorFields<M>('${$path}.by', $hasItems);
  CommentListFields<M> get replies =>
      CommentListFields<M>('${$path}.replies', $hasItems);
}

/// The fields of a [Comment] in the model [M].
final class CommentFields<M>
    extends ModelFieldOf<M, Comment, Comment Function(Comment)>
    with _$CommentPaths<M> {
  const CommentFields(String path, [bool isInList = false])
    : super(path, const CommentCodec(), isInList);
}

/// The fields of the items of a list of [Comment] in the model [M].
final class CommentListFields<M>
    extends
        ModelFieldOf<M, List<Comment>, List<Comment> Function(List<Comment>)>
    with _$CommentPaths<M> {
  const CommentListFields(String path, [bool isInList = false])
    : super(path, const ListCodec<Comment>(CommentCodec()), isInList);

  @override
  bool get $hasItems => true;
}
