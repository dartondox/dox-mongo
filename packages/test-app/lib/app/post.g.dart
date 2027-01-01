// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'post.dart';

// **************************************************************************
// DoxDtoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The checks, the converter and the JSON Schema of [CreatePostDto].
const DtoSchema<CreatePostDto> $CreatePostDtoDto = _$CreatePostDtoDto();

class _$CreatePostDtoDto extends DtoSchema<CreatePostDto>
    implements JsonObjectWriter, JsonObjectReader {
  const _$CreatePostDtoDto();

  static const Map<String, String> _messages = <String, String>{};

  static final JsonKeys _jsonKeys = JsonKeys(const <String>['title', 'author']);
  static final JsonRun _titleKey = JsonRun('{"title":');
  static final JsonRun _authorKey = JsonRun(',"author":');
  static final JsonRun _end = JsonRun('}');

  @override
  Type get type => CreatePostDto;

  @override
  String get name => 'CreatePostDto';

  @override
  bool get usesRequiredWhen => false;

  @override
  CreatePostDto? convert(Object? input, DtoState state, List<Object> path) {
    if (input is! Map) {
      state.notObject(input, path, _messages);
      return null;
    }
    int issuesBefore = state.issues.length;
    // title: String
    Object? title = state.string(
      state.read(input, 'title'),
      path,
      'title',
      _messages,
    );
    if (title == null || title is Undefined)
      state.required(path, 'title', _messages);
    // author: String?
    Object? author = state.string(
      state.read(input, 'author'),
      path,
      'author',
      _messages,
    );
    if (state.issues.length != issuesBefore && !state.allErrors) return null;
    if (title is String) {
      if (!(title.runes.length >= 3)) {
        state.fail(
          path,
          'title',
          IssueCodes.minLength,
          DefaultMessages.minLength,
          title,
          params: const <String, Object?>{'min': 3},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return CreatePostDto(
      title: title as String,
      author: author is Undefined ? null : author as String?,
    );
  }

  @override
  CreatePostDto? readObject(JsonBodyReader $reader, DtoState state) {
    String? title;
    Object? author = undefined;
    int $p = $reader.here;
    int $last = 0;
    inOrder:
    {
      if ($reader.wordAt($p) == 0x3a22656c74697422 &&
          $reader.wordAt($p + 1) == 0x203a22656c746974) {
        $p += 9;
      } else if ($reader.wordAt($p) == 0x3a22656c74697422) {
        $p += 8;
      } else {
        break inOrder;
      }
      if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
        title = $reader.textAt($p + 1);
        $p = $reader.to;
      } else {
        $reader.here = $p;
        title = _read0($reader, state);
        $p = $reader.here;
      }
      $last = 1;
      {
        int $key = $p;
        if ($reader.wordAt($p) == 0x726f68747561222c &&
            $reader.wordAt($p + 2) == 0x3a22726f68747561) {
          $p += 10;
        } else if ($reader.wordAt($p) == 0x6f6874756122202c &&
            $reader.wordAt($p + 4) == 0x203a22726f687475) {
          $p += 12;
        }
        if ($p != $key) {
          if ($reader.byteAt($p) == 0x22 && $reader.byteAt($p + 1) != 0x22) {
            author = $reader.textAt($p + 1);
            $p = $reader.to;
          } else {
            $reader.here = $p;
            author = _read1($reader, state);
            $p = $reader.here;
          }
          $last = 2;
        }
      }
      if ($reader.byteAt($p) != 0x7d) break inOrder;
      $reader.here = $p + 1;
      return _make($reader, state, title, author);
    }
    return _readRest($reader, state, $last, $p, title, author);
  }

  /// Reads the other keys, in any order. [$last] is the index
  /// of the key before [$p] plus 1.
  static CreatePostDto? _readRest(
    JsonBodyReader $reader,
    DtoState state,
    int $last,
    int $p,
    String? title,
    Object? author,
  ) {
    _$CreatePostDtoDraft $o = _$CreatePostDtoDraft()
      ..title = title
      ..author = author;
    JsonKeys $keys = _jsonKeys;
    $p = $last == 0 ? $reader.firstAt($p) : $reader.nextAt($p);
    loop:
    while ($p != 0) {
      switch ($keys.after($last)) {
        case 0:
          if ($reader.wordAt($p) == 0x3a22656c74697422) {
            int $at = $reader.spaceAt($p + 8);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.title = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 1;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
        case 1:
          if ($reader.wordAt($p) == 0x22726f6874756122 &&
              $reader.wordAt($p + 1) == 0x3a22726f68747561) {
            int $at = $reader.spaceAt($p + 9);
            if ($reader.byteAt($at) == 0x22 &&
                $reader.byteAt($at + 1) != 0x22) {
              $o.author = $reader.textAt($at + 1);
              $p = $reader.to;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            } else {
              $reader.here = $at;
              $o.author = _read1($reader, state);
              $p = $reader.here;
              $last = 2;
              $p = $reader.nextAt($p);
              if ($p == 0) break loop;
              continue loop;
            }
          }
      }
      int $key = $reader.otherKey($keys, $last, $p);
      switch ($key) {
        case 0:
          $o.title = _read0($reader, state);
        case 1:
          $o.author = _read1($reader, state);
        default:
          $reader.skip();
      }
      if ($key >= 0) $last = $key + 1;
      $p = $reader.nextAt($reader.here);
    }
    return _make($reader, state, $o.title, $o.author);
  }

  static String _read0(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? title;
    title = state.string($reader.string(), path, 'title', _messages);
    if (title == null || title is Undefined) $reader.giveUp();

    return title as String;
  }

  static Object? _read1(JsonBodyReader $reader, DtoState state) {
    const List<Object> path = <Object>[];
    Object? author;
    author = state.string($reader.string(), path, 'author', _messages);

    return author;
  }

  @pragma('vm:prefer-inline')
  static CreatePostDto? _make(
    JsonBodyReader $reader,
    DtoState state,
    Object? title,
    Object? author,
  ) {
    const List<Object> path = <Object>[];
    if (title == null) $reader.giveUp();
    $reader.end();
    int issuesBefore = state.issues.length;
    if (title is String) {
      if (!(title.runes.length >= 3)) {
        state.fail(
          path,
          'title',
          IssueCodes.minLength,
          DefaultMessages.minLength,
          title,
          params: const <String, Object?>{'min': 3},
          messages: _messages,
        );
      }
    }
    if (state.issues.length != issuesBefore) return null;
    return CreatePostDto(
      title: title as String,
      author: author is Undefined ? null : author as String?,
    );
  }

  @override
  CreatePostDto fromMap(Map<String, dynamic> map) {
    return CreatePostDto(
      title: map['title'] as String,
      author: map['author'] == null ? null : (map['author'] as String),
    );
  }

  @override
  Map<String, dynamic> toMap(CreatePostDto dto) {
    return <String, dynamic>{'title': dto.title, 'author': dto.author};
  }

  @override
  void writeObject(Object object, JsonWriter writer) =>
      $writeCreatePostDto(object as CreatePostDto, writer);

  @override
  Map<String, dynamic> toJsonSchema() {
    return <String, dynamic>{
      'type': 'object',
      'title': 'CreatePostDto',
      'properties': <String, dynamic>{
        'title': <String, dynamic>{'type': 'string', 'minLength': 3},
        'author': <String, dynamic>{
          'type': <dynamic>['string', 'null'],
        },
      },
      'required': <dynamic>['title'],
    };
  }
}

/// Writes the JSON of [CreatePostDto], as `toMap()` gives it.
void $writeCreatePostDto(CreatePostDto dto, JsonWriter writer) {
  if (writer is JsonBlockWriter) {
    int at = writer.begin();
    writer.word(at, 0x22656c746974227b);
    writer.word(at + 8, 0x223a);
    at += 10;
    at = writer.putText(at, dto.title);
    writer.word(at, 0x6f68747561222c22);
    writer.word(at + 8, 0x3a2272);
    at += 11;
    writer.end(at);
    writer.string(dto.author);
    at = writer.begin();
    writer.word(at, 0x7d);
    at += 1;
    writer.end(at);
    return;
  }
  writer.run(_$CreatePostDtoDto._titleKey);
  writer.string(dto.title);
  writer.run(_$CreatePostDtoDto._authorKey);
  writer.string(dto.author);
  writer.run(_$CreatePostDtoDto._end);
}

/// The values of a [CreatePostDto] while its JSON is read.
final class _$CreatePostDtoDraft {
  String? title;
  Object? author = undefined;
}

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
      m.author,
      const ListCodec<String>(StringCodec()).copyOrNull(m.tags),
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
    changes.check(PostFields.author, m.author, saved.author);
    changes.check(PostFields.tags, m.tags, saved.tags);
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
    if (names == null || names.contains('author')) {
      m.author = row.author;
      saved.author = rowSaved.author;
    }
    if (names == null || names.contains('tags')) {
      m.tags = row.tags;
      saved.tags = rowSaved.tags;
    }
    if (names == null || names.contains('secret')) {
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
    this.author,
    this.tags,
    this.secret,
    this.createdAt,
    this.updatedAt,
  );

  String? title;
  int? views;
  Author? author;
  List<String>? tags;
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
    'author',
    'tags',
    'secret',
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
          if (!reader.isNull) m.author = const AuthorCodec().readValue(reader);
        case 4:
          if (!reader.isNull)
            m.tags = const ListCodec<String>(StringCodec()).readValue(reader);
        case 5:
          if (!reader.isNull) m.secret = reader.readString();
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
    if (value.author case Author v)
      const AuthorCodec().writeValue(writer, 'author', v);
    if (value.tags case List<String> v)
      const ListCodec<String>(StringCodec()).writeValue(writer, 'tags', v);
    if (value.secret case String v) writer.writeString('secret', v);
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
  static const AuthorFields<Post> author = AuthorFields<Post>('author');
  static const ModelField<Post, List<String>> tags =
      ModelField<Post, List<String>>(
        'tags',
        const ListCodec<String>(StringCodec()),
      );
  static const ModelField<Post, String> secret = ModelField<Post, String>(
    'secret',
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
    'title',
    'secret',
  ]);

  @override
  List<String> get fields => const <String>['title', 'secret'];

  @override
  PostTitle read(BsonReader reader) {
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
          final PostTitle value = PostTitle(
            title: v0 ?? EmbeddedCodec.missing('PostTitle', 'title'),
            secret: v1,
          );
          return value;
      }
    }
  }

  @override
  void write(BsonWriter writer, PostTitle value) {
    writer.writeString('title', value.title);
    if (value.secret case String v) writer.writeString('secret', v);
  }

  @override
  void writeJson(JsonWriter writer, PostTitle value) {
    writer.startObject();
    writer.key('title');
    writer.string(value.title);
    writer.endObject();
  }
}

mixin _$PostTitlePaths<M> {
  String get $path;
  bool get $hasItems;

  ModelField<M, String> get title =>
      ModelField<M, String>('${$path}.title', const StringCodec(), $hasItems);
  ModelField<M, String> get secret =>
      ModelField<M, String>('${$path}.secret', const StringCodec(), $hasItems);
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
