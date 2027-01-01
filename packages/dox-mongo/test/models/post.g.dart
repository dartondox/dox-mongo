// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'post.dart';

// **************************************************************************
// DoxMongoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The queries and `save()` of [Post].
abstract class PostGenerator extends Model<Post> {
  @override
  String get $collection => 'posts';

  @override
  BsonCodec<Post> get $codec => const PostCodec();

  @override
  bool get $timestamps => true;

  @override
  SavedValues $snapshot() {
    Post m = this as Post;
    return _$PostSaved(
      m.title,
      m.views,
      m.categoryId,
      m.author,
      const ListCodec<String>(StringCodec()).copyOrNull(m.tags),
      m.rating,
      m.status,
      m.publishedAt,
      const ListCodec<Comment>(CommentCodec()).copyOrNull(m.comments),
      m.secret,
      m.createdAt,
      m.updatedAt,
    );
  }

  @override
  void $compare(covariant _$PostSaved saved, UpdateChanges<Post> changes) {
    Post m = this as Post;
    changes.check(PostFields.title, m.title, saved.title);
    changes.check(PostFields.views, m.views, saved.views);
    changes.check(PostFields.categoryId, m.categoryId, saved.categoryId);
    changes.check(PostFields.author, m.author, saved.author);
    changes.check(PostFields.tags, m.tags, saved.tags);
    changes.check(PostFields.rating, m.rating, saved.rating);
    changes.check(PostFields.status, m.status, saved.status);
    changes.check(PostFields.publishedAt, m.publishedAt, saved.publishedAt);
    changes.check(PostFields.comments, m.comments, saved.comments);
    changes.check(PostFields.secret, m.secret, saved.secret);
    changes.check(PostFields.createdAt, m.createdAt, saved.createdAt);
    changes.check(PostFields.updatedAt, m.updatedAt, saved.updatedAt);
  }

  @override
  void $copyFrom(
    Post row,
    covariant _$PostSaved saved,
    covariant _$PostSaved rowSaved,
    Set<String>? names,
  ) {
    Post m = this as Post;
    if (names == null || names.contains('title')) {
      m.title = row.title;
      saved.title = rowSaved.title;
    }
    if (names == null || names.contains('views')) {
      m.views = row.views;
      saved.views = rowSaved.views;
    }
    if (names == null || names.contains('category_id')) {
      m.categoryId = row.categoryId;
      saved.categoryId = rowSaved.categoryId;
    }
    if (names == null || names.contains('author')) {
      m.author = row.author;
      saved.author = rowSaved.author;
    }
    if (names == null || names.contains('tags')) {
      m.tags = row.tags;
      saved.tags = rowSaved.tags;
    }
    if (names == null || names.contains('rating')) {
      m.rating = row.rating;
      saved.rating = rowSaved.rating;
    }
    if (names == null || names.contains('status')) {
      m.status = row.status;
      saved.status = rowSaved.status;
    }
    if (names == null || names.contains('published_at')) {
      m.publishedAt = row.publishedAt;
      saved.publishedAt = rowSaved.publishedAt;
    }
    if (names == null || names.contains('comments')) {
      m.comments = row.comments;
      saved.comments = rowSaved.comments;
    }
    if (names == null || names.contains('pw')) {
      m.secret = row.secret;
      saved.secret = rowSaved.secret;
    }
    if (names == null || names.contains('created_at')) {
      m.createdAt = row.createdAt;
      saved.createdAt = rowSaved.createdAt;
    }
    if (names == null || names.contains('updated_at')) {
      m.updatedAt = row.updatedAt;
      saved.updatedAt = rowSaved.updatedAt;
    }
  }

  @override
  void writeJson(JsonWriter writer) {
    Post m = this as Post;
    writer.startObject();
    writer.key('id');
    if (m.id case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('title');
    writer.string(m.title);
    writer.key('views');
    writer.integer(m.views);
    writer.key('category_id');
    if (m.categoryId case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('author');
    if (m.author case Author v) {
      const AuthorCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('tags');
    if (m.tags case List<String> v) {
      const ListCodec<String>(StringCodec()).writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('rating');
    writer.value(m.rating);
    writer.key('status');
    const EnumCodec<Status>(Status.values).writeJson(writer, m.status);
    writer.key('published_at');
    writer.dateTime(m.publishedAt);
    writer.key('comments');
    if (m.comments case List<Comment> v) {
      const ListCodec<Comment>(CommentCodec()).writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('created_at');
    writer.dateTime(m.createdAt);
    writer.key('updated_at');
    writer.dateTime(m.updatedAt);
    writer.endObject();
  }
}

/// The values of a [Post] in the database.
final class _$PostSaved extends SavedValues {
  _$PostSaved(
    this.title,
    this.views,
    this.categoryId,
    this.author,
    this.tags,
    this.rating,
    this.status,
    this.publishedAt,
    this.comments,
    this.secret,
    this.createdAt,
    this.updatedAt,
  );

  String? title;
  int? views;
  ObjectId? categoryId;
  Author? author;
  List<String>? tags;
  double? rating;
  Status status;
  DateTime? publishedAt;
  List<Comment>? comments;
  String? secret;
  DateTime? createdAt;
  DateTime? updatedAt;
}

/// Reads and writes [Post] as BSON.
final class PostCodec implements BsonCodec<Post> {
  const PostCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'title',
    'views',
    'category_id',
    'author',
    'tags',
    'rating',
    'status',
    'published_at',
    'comments',
    'pw',
    'created_at',
    'updated_at',
  ]);

  @override
  Post read(BsonReader reader) {
    final BsonFields names = _names;
    final Post m = Post();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull) m.title = reader.readString();
        case 2:
          if (!reader.isNull) m.views = reader.readInt();
        case 3:
          if (!reader.isNull) m.categoryId = reader.readObjectId();
        case 4:
          if (!reader.isNull) m.author = const AuthorCodec().readValue(reader);
        case 5:
          if (!reader.isNull)
            m.tags = const ListCodec<String>(StringCodec()).readValue(reader);
        case 6:
          if (!reader.isNull) m.rating = reader.readDouble();
        case 7:
          if (!reader.isNull)
            m.status = const EnumCodec<Status>(Status.values).readValue(reader);
        case 8:
          if (!reader.isNull) m.publishedAt = reader.readDateTime();
        case 9:
          if (!reader.isNull)
            m.comments = const ListCodec<Comment>(CommentCodec())
                .readValue(reader);
        case 10:
          if (!reader.isNull) m.secret = reader.readString();
        case 11:
          if (!reader.isNull) m.createdAt = reader.readDateTime();
        case 12:
          if (!reader.isNull) m.updatedAt = reader.readDateTime();

        case BsonFields.end:
          m.$markSaved();
          return m;
      }
    }
  }

  @override
  void write(BsonWriter writer, Post value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    if (value.title case String v) writer.writeString('title', v);
    if (value.views case int v) writer.writeInt('views', v);
    if (value.categoryId case ObjectId v)
      writer.writeObjectId('category_id', v);
    if (value.author case Author v)
      const AuthorCodec().writeValue(writer, 'author', v);
    if (value.tags case List<String> v)
      const ListCodec<String>(StringCodec()).writeValue(writer, 'tags', v);
    if (value.rating case double v) writer.writeDouble('rating', v);
    const EnumCodec<Status>(Status.values)
        .writeValue(writer, 'status', value.status);
    if (value.publishedAt case DateTime v)
      writer.writeDateTime('published_at', v);
    if (value.comments case List<Comment> v)
      const ListCodec<Comment>(CommentCodec())
          .writeValue(writer, 'comments', v);
    if (value.secret case String v) writer.writeString('pw', v);
    if (value.createdAt case DateTime v) writer.writeDateTime('created_at', v);
    if (value.updatedAt case DateTime v) writer.writeDateTime('updated_at', v);
  }
}

/// The fields of [Post] for queries, changes and indexes.
abstract final class PostFields {
  static const ModelField<Post, ObjectId> id = ModelField<Post, ObjectId>(
    '_id',
    const ObjectIdCodec(),
  );
  static const ModelField<Post, String> title = ModelField<Post, String>(
    'title',
    const StringCodec(),
  );
  static const ModelField<Post, int> views = ModelField<Post, int>(
    'views',
    const IntCodec(),
  );
  static const ModelField<Post, ObjectId> categoryId =
      ModelField<Post, ObjectId>('category_id', const ObjectIdCodec());
  static const AuthorFields<Post> author = AuthorFields<Post>('author');
  static const ModelField<Post, List<String>> tags =
      ModelField<Post, List<String>>(
        'tags',
        const ListCodec<String>(StringCodec()),
      );
  static const ModelField<Post, double> rating = ModelField<Post, double>(
    'rating',
    const DoubleCodec(),
  );
  static const ModelField<Post, Status> status = ModelField<Post, Status>(
    'status',
    const EnumCodec<Status>(Status.values),
  );
  static const ModelField<Post, DateTime> publishedAt =
      ModelField<Post, DateTime>('published_at', const DateTimeCodec());
  static const CommentListFields<Post> comments = CommentListFields<Post>(
    'comments',
  );
  static const ModelField<Post, String> secret = ModelField<Post, String>(
    'pw',
    const StringCodec(),
  );
  static const ModelField<Post, DateTime> createdAt =
      ModelField<Post, DateTime>('created_at', const DateTimeCodec());
  static const ModelField<Post, DateTime> updatedAt =
      ModelField<Post, DateTime>('updated_at', const DateTimeCodec());
}

/// Reads and writes [PostTitle] as BSON.
final class PostTitleCodec extends EmbeddedCodec<PostTitle> {
  const PostTitleCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'title',
    'views',
  ]);

  @override
  List<String> get fields => const <String>['_id', 'title', 'views'];

  @override
  PostTitle read(BsonReader reader) {
    final BsonFields names = _names;
    ObjectId? v0;
    String? v1;
    int? v2;

    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) v0 = reader.readObjectId();
        case 1:
          if (!reader.isNull) v1 = reader.readString();
        case 2:
          if (!reader.isNull) v2 = reader.readInt();

        case BsonFields.end:
          final PostTitle value = PostTitle(
            id: v0 ?? EmbeddedCodec.missing('PostTitle', '_id'),
            title: v1 ?? EmbeddedCodec.missing('PostTitle', 'title'),
            views: v2 ?? 0,
          );
          return value;
      }
    }
  }

  @override
  void write(BsonWriter writer, PostTitle value) {
    writer.writeObjectId('_id', value.id);
    writer.writeString('title', value.title);
    writer.writeInt('views', value.views);
  }

  @override
  void writeJson(JsonWriter writer, PostTitle value) {
    writer.startObject();
    writer.key('id');
    const ObjectIdCodec().writeJson(writer, value.id);
    writer.key('title');
    writer.string(value.title);
    writer.key('views');
    writer.integer(value.views);
    writer.endObject();
  }
}

mixin _$PostTitlePaths<M> {
  String get $path;
  bool get $hasItems;

  ModelField<M, ObjectId> get id =>
      ModelField<M, ObjectId>('${$path}._id', const ObjectIdCodec(), $hasItems);
  ModelField<M, String> get title =>
      ModelField<M, String>('${$path}.title', const StringCodec(), $hasItems);
  ModelField<M, int> get views =>
      ModelField<M, int>('${$path}.views', const IntCodec(), $hasItems);
}

/// The fields of a [PostTitle] in the model [M].
final class PostTitleFields<M>
    extends ModelFieldOf<M, PostTitle, PostTitle Function(PostTitle)>
    with _$PostTitlePaths<M> {
  const PostTitleFields(String path, [bool isInList = false])
    : super(path, const PostTitleCodec(), isInList);
}

/// The fields of the items of a list of [PostTitle] in the model [M].
final class PostTitleListFields<M>
    extends
        ModelFieldOf<
          M,
          List<PostTitle>,
          List<PostTitle> Function(List<PostTitle>)
        >
    with _$PostTitlePaths<M> {
  const PostTitleListFields(String path, [bool isInList = false])
    : super(path, const ListCodec<PostTitle>(PostTitleCodec()), isInList);

  @override
  bool get $hasItems => true;
}

/// Reads and writes [PostSecret] as BSON.
final class PostSecretCodec extends EmbeddedCodec<PostSecret> {
  const PostSecretCodec();

  static final BsonFields _names = BsonFields(const <String>[
    'title',
    'author',
    'pw',
  ]);

  @override
  List<String> get fields => const <String>['title', 'author', 'pw'];

  @override
  PostSecret read(BsonReader reader) {
    final BsonFields names = _names;
    String? v0;
    Author? v1;
    String? v2;

    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) v0 = reader.readString();
        case 1:
          if (!reader.isNull) v1 = const AuthorCodec().readValue(reader);
        case 2:
          if (!reader.isNull) v2 = reader.readString();

        case BsonFields.end:
          final PostSecret value = PostSecret(
            title: v0,
            writer: v1,
            secret: v2,
          );
          return value;
      }
    }
  }

  @override
  void write(BsonWriter writer, PostSecret value) {
    if (value.title case String v) writer.writeString('title', v);
    if (value.writer case Author v)
      const AuthorCodec().writeValue(writer, 'author', v);
    if (value.secret case String v) writer.writeString('pw', v);
  }

  @override
  void writeJson(JsonWriter writer, PostSecret value) {
    writer.startObject();
    writer.key('title');
    writer.string(value.title);
    writer.key('author');
    if (value.writer case Author v) {
      const AuthorCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.endObject();
  }
}

mixin _$PostSecretPaths<M> {
  String get $path;
  bool get $hasItems;

  ModelField<M, String> get title =>
      ModelField<M, String>('${$path}.title', const StringCodec(), $hasItems);
  AuthorFields<M> get writer => AuthorFields<M>('${$path}.author', $hasItems);
  ModelField<M, String> get secret =>
      ModelField<M, String>('${$path}.pw', const StringCodec(), $hasItems);
}

/// The fields of a [PostSecret] in the model [M].
final class PostSecretFields<M>
    extends ModelFieldOf<M, PostSecret, PostSecret Function(PostSecret)>
    with _$PostSecretPaths<M> {
  const PostSecretFields(String path, [bool isInList = false])
    : super(path, const PostSecretCodec(), isInList);
}

/// The fields of the items of a list of [PostSecret] in the model [M].
final class PostSecretListFields<M>
    extends
        ModelFieldOf<
          M,
          List<PostSecret>,
          List<PostSecret> Function(List<PostSecret>)
        >
    with _$PostSecretPaths<M> {
  const PostSecretListFields(String path, [bool isInList = false])
    : super(path, const ListCodec<PostSecret>(PostSecretCodec()), isInList);

  @override
  bool get $hasItems => true;
}
