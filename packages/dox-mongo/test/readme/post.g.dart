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
    this.createdAt,
    this.updatedAt,
  );

  String? title;
  int? views;
  ObjectId? categoryId;
  Author? author;
  List<String>? tags;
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
          if (!reader.isNull) m.createdAt = reader.readDateTime();
        case 7:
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
  static const ModelField<Post, DateTime> createdAt =
      ModelField<Post, DateTime>('created_at', const DateTimeCodec());
  static const ModelField<Post, DateTime> updatedAt =
      ModelField<Post, DateTime>('updated_at', const DateTimeCodec());
}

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

/// Reads and writes [PostTitle] as BSON.
final class PostTitleCodec extends EmbeddedCodec<PostTitle> {
  const PostTitleCodec();

  static final BsonFields _names = BsonFields(const <String>['title', 'views']);

  @override
  List<String> get fields => const <String>['title', 'views'];

  @override
  PostTitle read(BsonReader reader) {
    final BsonFields names = _names;
    String? v0;
    int? v1;

    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) v0 = reader.readString();
        case 1:
          if (!reader.isNull) v1 = reader.readInt();

        case BsonFields.end:
          final PostTitle value = PostTitle(
            title: v0 ?? EmbeddedCodec.missing('PostTitle', 'title'),
            views: v1 ?? 0,
          );
          return value;
      }
    }
  }

  @override
  void write(BsonWriter writer, PostTitle value) {
    writer.writeString('title', value.title);
    writer.writeInt('views', value.views);
  }

  @override
  void writeJson(JsonWriter writer, PostTitle value) {
    writer.startObject();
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

/// The queries and `save()` of [Note].
abstract class NoteGenerator extends Model<Note> with SoftDeletes<Note> {
  @override
  String get $collection => 'note';

  @override
  BsonCodec<Note> get $codec => const NoteCodec();

  @override
  bool get $timestamps => true;

  @override
  SavedValues $snapshot() {
    Note m = this as Note;
    return _$NoteSaved(m.text, m.createdAt, m.updatedAt, m.deletedAt);
  }

  @override
  void $compare(covariant _$NoteSaved saved, UpdateChanges<Note> changes) {
    Note m = this as Note;
    changes.check(NoteFields.text, m.text, saved.text);
    changes.check(NoteFields.createdAt, m.createdAt, saved.createdAt);
    changes.check(NoteFields.updatedAt, m.updatedAt, saved.updatedAt);
    changes.check(NoteFields.deletedAt, m.deletedAt, saved.deletedAt);
  }

  @override
  void $copyFrom(
    Note row,
    covariant _$NoteSaved saved,
    covariant _$NoteSaved rowSaved,
    Set<String>? names,
  ) {
    Note m = this as Note;
    if (names == null || names.contains('text')) {
      m.text = row.text;
      saved.text = rowSaved.text;
    }
    if (names == null || names.contains('created_at')) {
      m.createdAt = row.createdAt;
      saved.createdAt = rowSaved.createdAt;
    }
    if (names == null || names.contains('updated_at')) {
      m.updatedAt = row.updatedAt;
      saved.updatedAt = rowSaved.updatedAt;
    }
    if (names == null || names.contains('deleted_at')) {
      m.deletedAt = row.deletedAt;
      saved.deletedAt = rowSaved.deletedAt;
    }
  }

  @override
  void writeJson(JsonWriter writer) {
    Note m = this as Note;
    writer.startObject();
    writer.key('id');
    if (m.id case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('text');
    writer.string(m.text);
    writer.key('created_at');
    writer.dateTime(m.createdAt);
    writer.key('updated_at');
    writer.dateTime(m.updatedAt);
    writer.key('deleted_at');
    writer.dateTime(m.deletedAt);
    writer.endObject();
  }
}

/// The values of a [Note] in the database.
final class _$NoteSaved extends SavedValues {
  _$NoteSaved(this.text, this.createdAt, this.updatedAt, this.deletedAt);

  String? text;
  DateTime? createdAt;
  DateTime? updatedAt;
  DateTime? deletedAt;
}

/// Reads and writes [Note] as BSON.
final class NoteCodec implements BsonCodec<Note> {
  const NoteCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'text',
    'created_at',
    'updated_at',
    'deleted_at',
  ]);

  @override
  Note read(BsonReader reader) {
    final BsonFields names = _names;
    final Note m = Note();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull) m.text = reader.readString();
        case 2:
          if (!reader.isNull) m.createdAt = reader.readDateTime();
        case 3:
          if (!reader.isNull) m.updatedAt = reader.readDateTime();
        case 4:
          if (!reader.isNull) m.deletedAt = reader.readDateTime();

        case BsonFields.end:
          m.$markSaved();
          return m;
      }
    }
  }

  @override
  void write(BsonWriter writer, Note value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    if (value.text case String v) writer.writeString('text', v);
    if (value.createdAt case DateTime v) writer.writeDateTime('created_at', v);
    if (value.updatedAt case DateTime v) writer.writeDateTime('updated_at', v);
    if (value.deletedAt case DateTime v) writer.writeDateTime('deleted_at', v);
  }
}

/// The fields of [Note] for queries, changes and indexes.
abstract final class NoteFields {
  static const ModelField<Note, ObjectId> id = ModelField<Note, ObjectId>(
    '_id',
    const ObjectIdCodec(),
  );
  static const ModelField<Note, String> text = ModelField<Note, String>(
    'text',
    const StringCodec(),
  );
  static const ModelField<Note, DateTime> createdAt =
      ModelField<Note, DateTime>('created_at', const DateTimeCodec());
  static const ModelField<Note, DateTime> updatedAt =
      ModelField<Note, DateTime>('updated_at', const DateTimeCodec());
  static const ModelField<Note, DateTime> deletedAt =
      ModelField<Note, DateTime>('deleted_at', const DateTimeCodec());
}

/// The queries and `save()` of [Session].
abstract class SessionGenerator extends Model<Session> {
  @override
  String get $collection => 'session';

  @override
  BsonCodec<Session> get $codec => const SessionCodec();

  @override
  bool get $timestamps => true;

  @override
  SavedValues $snapshot() {
    Session m = this as Session;
    return _$SessionSaved(m.lastSeen, m.createdAt, m.updatedAt);
  }

  @override
  void $compare(
    covariant _$SessionSaved saved,
    UpdateChanges<Session> changes,
  ) {
    Session m = this as Session;
    changes.check(SessionFields.lastSeen, m.lastSeen, saved.lastSeen);
    changes.check(SessionFields.createdAt, m.createdAt, saved.createdAt);
    changes.check(SessionFields.updatedAt, m.updatedAt, saved.updatedAt);
  }

  @override
  void $copyFrom(
    Session row,
    covariant _$SessionSaved saved,
    covariant _$SessionSaved rowSaved,
    Set<String>? names,
  ) {
    Session m = this as Session;
    if (names == null || names.contains('last_seen')) {
      m.lastSeen = row.lastSeen;
      saved.lastSeen = rowSaved.lastSeen;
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
    Session m = this as Session;
    writer.startObject();
    writer.key('id');
    if (m.id case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('last_seen');
    writer.dateTime(m.lastSeen);
    writer.key('created_at');
    writer.dateTime(m.createdAt);
    writer.key('updated_at');
    writer.dateTime(m.updatedAt);
    writer.endObject();
  }
}

/// The values of a [Session] in the database.
final class _$SessionSaved extends SavedValues {
  _$SessionSaved(this.lastSeen, this.createdAt, this.updatedAt);

  DateTime? lastSeen;
  DateTime? createdAt;
  DateTime? updatedAt;
}

/// Reads and writes [Session] as BSON.
final class SessionCodec implements BsonCodec<Session> {
  const SessionCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'last_seen',
    'created_at',
    'updated_at',
  ]);

  @override
  Session read(BsonReader reader) {
    final BsonFields names = _names;
    final Session m = Session();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull) m.lastSeen = reader.readDateTime();
        case 2:
          if (!reader.isNull) m.createdAt = reader.readDateTime();
        case 3:
          if (!reader.isNull) m.updatedAt = reader.readDateTime();

        case BsonFields.end:
          m.$markSaved();
          return m;
      }
    }
  }

  @override
  void write(BsonWriter writer, Session value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    if (value.lastSeen case DateTime v) writer.writeDateTime('last_seen', v);
    if (value.createdAt case DateTime v) writer.writeDateTime('created_at', v);
    if (value.updatedAt case DateTime v) writer.writeDateTime('updated_at', v);
  }
}

/// The fields of [Session] for queries, changes and indexes.
abstract final class SessionFields {
  static const ModelField<Session, ObjectId> id = ModelField<Session, ObjectId>(
    '_id',
    const ObjectIdCodec(),
  );
  static const ModelField<Session, DateTime> lastSeen =
      ModelField<Session, DateTime>('last_seen', const DateTimeCodec());
  static const ModelField<Session, DateTime> createdAt =
      ModelField<Session, DateTime>('created_at', const DateTimeCodec());
  static const ModelField<Session, DateTime> updatedAt =
      ModelField<Session, DateTime>('updated_at', const DateTimeCodec());
}
