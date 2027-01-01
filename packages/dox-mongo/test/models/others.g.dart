// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'others.dart';

// **************************************************************************
// DoxMongoGenerator
// **************************************************************************

// ignore_for_file: type=lint

/// The queries and `save()` of [AllTypes].
abstract class AllTypesGenerator extends Model<AllTypes> {
  @override
  String get $collection => 'all_types';

  @override
  BsonCodec<AllTypes> get $codec => const AllTypesCodec();

  @override
  bool get $timestamps => false;

  @override
  SavedValues $snapshot() {
    AllTypes m = this as AllTypes;
    return _$AllTypesSaved(
      m.isGood,
      m.price,
      const BinaryCodec().copyOrNull(m.bytes),
      const DocumentCodec().copyOrNull(m.data),
      const ListCodec<DateTime>(DateTimeCodec()).copyOrNull(m.times),
      const ListCodec<List<int>>(ListCodec<int>(IntCodec()))
          .copyOrNull(m.matrix),
      m.writer,
      m.count2,
    );
  }

  @override
  void $compare(
    covariant _$AllTypesSaved saved,
    UpdateChanges<AllTypes> changes,
  ) {
    AllTypes m = this as AllTypes;
    changes.check(AllTypesFields.isGood, m.isGood, saved.isGood);
    changes.check(AllTypesFields.price, m.price, saved.price);
    changes.check(AllTypesFields.bytes, m.bytes, saved.bytes);
    changes.check(AllTypesFields.data, m.data, saved.data);
    changes.check(AllTypesFields.times, m.times, saved.times);
    changes.check(AllTypesFields.matrix, m.matrix, saved.matrix);
    changes.check(AllTypesFields.writer, m.writer, saved.writer);
    changes.check(AllTypesFields.count2, m.count2, saved.count2);
  }

  @override
  void $copyFrom(
    AllTypes row,
    covariant _$AllTypesSaved saved,
    covariant _$AllTypesSaved rowSaved,
    Set<String>? names,
  ) {
    AllTypes m = this as AllTypes;
    if (names == null || names.contains('is_good')) {
      m.isGood = row.isGood;
      saved.isGood = rowSaved.isGood;
    }
    if (names == null || names.contains('price')) {
      m.price = row.price;
      saved.price = rowSaved.price;
    }
    if (names == null || names.contains('bytes')) {
      m.bytes = row.bytes;
      saved.bytes = rowSaved.bytes;
    }
    if (names == null || names.contains('data')) {
      m.data = row.data;
      saved.data = rowSaved.data;
    }
    if (names == null || names.contains('times')) {
      m.times = row.times;
      saved.times = rowSaved.times;
    }
    if (names == null || names.contains('matrix')) {
      m.matrix = row.matrix;
      saved.matrix = rowSaved.matrix;
    }
    if (names == null || names.contains('writer')) {
      m.writer = row.writer;
      saved.writer = rowSaved.writer;
    }
    if (names == null || names.contains('count2')) {
      m.count2 = row.count2;
      saved.count2 = rowSaved.count2;
    }
  }

  @override
  void writeJson(JsonWriter writer) {
    AllTypes m = this as AllTypes;
    writer.startObject();
    writer.key('id');
    if (m.id case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('is_good');
    writer.boolean(m.isGood);
    writer.key('price');
    if (m.price case Decimal128 v) {
      const DecimalCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('bytes');
    if (m.bytes case typed.Uint8List v) {
      const BinaryCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('data');
    if (m.data case BsonDocument v) {
      const DocumentCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('times');
    if (m.times case List<DateTime> v) {
      const ListCodec<DateTime>(DateTimeCodec()).writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('matrix');
    if (m.matrix case List<List<int>> v) {
      const ListCodec<List<int>>(ListCodec<int>(IntCodec()))
          .writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('writer');
    if (m.writer case a.Author v) {
      const a.AuthorCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('count2');
    writer.integer(m.count2);
    writer.endObject();
  }
}

/// The values of a [AllTypes] in the database.
final class _$AllTypesSaved extends SavedValues {
  _$AllTypesSaved(
    this.isGood,
    this.price,
    this.bytes,
    this.data,
    this.times,
    this.matrix,
    this.writer,
    this.count2,
  );

  bool? isGood;
  Decimal128? price;
  typed.Uint8List? bytes;
  BsonDocument? data;
  List<DateTime>? times;
  List<List<int>>? matrix;
  a.Author? writer;
  int count2;
}

/// Reads and writes [AllTypes] as BSON.
final class AllTypesCodec implements BsonCodec<AllTypes> {
  const AllTypesCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'is_good',
    'price',
    'bytes',
    'data',
    'times',
    'matrix',
    'writer',
    'count2',
  ]);

  @override
  AllTypes read(BsonReader reader) {
    final BsonFields names = _names;
    final AllTypes m = AllTypes();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull) m.isGood = reader.readBool();
        case 2:
          if (!reader.isNull) m.price = reader.readDecimal();
        case 3:
          if (!reader.isNull) m.bytes = const BinaryCodec().readValue(reader);
        case 4:
          if (!reader.isNull) m.data = const DocumentCodec().readValue(reader);
        case 5:
          if (!reader.isNull)
            m.times = const ListCodec<DateTime>(DateTimeCodec())
                .readValue(reader);
        case 6:
          if (!reader.isNull)
            m.matrix = const ListCodec<List<int>>(ListCodec<int>(IntCodec()))
                .readValue(reader);
        case 7:
          if (!reader.isNull)
            m.writer = const a.AuthorCodec().readValue(reader);
        case 8:
          if (!reader.isNull) m.count2 = reader.readInt();

        case BsonFields.end:
          m.$markSaved();
          return m;
      }
    }
  }

  @override
  void write(BsonWriter writer, AllTypes value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    if (value.isGood case bool v) writer.writeBool('is_good', v);
    if (value.price case Decimal128 v) writer.writeDecimal('price', v);
    if (value.bytes case typed.Uint8List v)
      const BinaryCodec().writeValue(writer, 'bytes', v);
    if (value.data case BsonDocument v)
      const DocumentCodec().writeValue(writer, 'data', v);
    if (value.times case List<DateTime> v)
      const ListCodec<DateTime>(DateTimeCodec()).writeValue(writer, 'times', v);
    if (value.matrix case List<List<int>> v)
      const ListCodec<List<int>>(ListCodec<int>(IntCodec()))
          .writeValue(writer, 'matrix', v);
    if (value.writer case a.Author v)
      const a.AuthorCodec().writeValue(writer, 'writer', v);
    writer.writeInt('count2', value.count2);
  }
}

/// The fields of [AllTypes] for queries, changes and indexes.
abstract final class AllTypesFields {
  static const ModelField<AllTypes, ObjectId> id =
      ModelField<AllTypes, ObjectId>('_id', const ObjectIdCodec());
  static const ModelField<AllTypes, bool> isGood = ModelField<AllTypes, bool>(
    'is_good',
    const BoolCodec(),
  );
  static const ModelField<AllTypes, Decimal128> price =
      ModelField<AllTypes, Decimal128>('price', const DecimalCodec());
  static const ModelField<AllTypes, typed.Uint8List> bytes =
      ModelField<AllTypes, typed.Uint8List>('bytes', const BinaryCodec());
  static const ModelField<AllTypes, BsonDocument> data =
      ModelField<AllTypes, BsonDocument>('data', const DocumentCodec());
  static const ModelField<AllTypes, List<DateTime>> times =
      ModelField<AllTypes, List<DateTime>>(
        'times',
        const ListCodec<DateTime>(DateTimeCodec()),
      );
  static const ModelField<AllTypes, List<List<int>>> matrix =
      ModelField<AllTypes, List<List<int>>>(
        'matrix',
        const ListCodec<List<int>>(ListCodec<int>(IntCodec())),
      );
  static const a.AuthorFields<AllTypes> writer = a.AuthorFields<AllTypes>(
    'writer',
  );
  static const ModelField<AllTypes, int> count2 = ModelField<AllTypes, int>(
    'count2',
    const IntCodec(),
  );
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
    return _$NoteSaved(m.text, m.rank, m.createdAt, m.updatedAt, m.deletedAt);
  }

  @override
  void $compare(covariant _$NoteSaved saved, UpdateChanges<Note> changes) {
    Note m = this as Note;
    changes.check(NoteFields.text, m.text, saved.text);
    changes.check(NoteFields.rank, m.rank, saved.rank);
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
    if (names == null || names.contains('rank')) {
      m.rank = row.rank;
      saved.rank = rowSaved.rank;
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
    writer.key('rank');
    writer.integer(m.rank);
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
  _$NoteSaved(
    this.text,
    this.rank,
    this.createdAt,
    this.updatedAt,
    this.deletedAt,
  );

  String? text;
  int? rank;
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
    'rank',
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
          if (!reader.isNull) m.rank = reader.readInt();
        case 3:
          if (!reader.isNull) m.createdAt = reader.readDateTime();
        case 4:
          if (!reader.isNull) m.updatedAt = reader.readDateTime();
        case 5:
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
    if (value.rank case int v) writer.writeInt('rank', v);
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
  static const ModelField<Note, int> rank = ModelField<Note, int>(
    'rank',
    const IntCodec(),
  );
  static const ModelField<Note, DateTime> createdAt =
      ModelField<Note, DateTime>('created_at', const DateTimeCodec());
  static const ModelField<Note, DateTime> updatedAt =
      ModelField<Note, DateTime>('updated_at', const DateTimeCodec());
  static const ModelField<Note, DateTime> deletedAt =
      ModelField<Note, DateTime>('deleted_at', const DateTimeCodec());
}

/// The queries and `save()` of [Hooked].
abstract class HookedGenerator extends Model<Hooked> {
  @override
  String get $collection => 'hooked';

  @override
  BsonCodec<Hooked> get $codec => const HookedCodec();

  @override
  bool get $timestamps => true;

  @override
  SavedValues $snapshot() {
    Hooked m = this as Hooked;
    return _$HookedSaved(m.name, m.createdAt, m.updatedAt);
  }

  @override
  void $compare(covariant _$HookedSaved saved, UpdateChanges<Hooked> changes) {
    Hooked m = this as Hooked;
    changes.check(HookedFields.name, m.name, saved.name);
    changes.check(HookedFields.createdAt, m.createdAt, saved.createdAt);
    changes.check(HookedFields.updatedAt, m.updatedAt, saved.updatedAt);
  }

  @override
  void $copyFrom(
    Hooked row,
    covariant _$HookedSaved saved,
    covariant _$HookedSaved rowSaved,
    Set<String>? names,
  ) {
    Hooked m = this as Hooked;
    if (names == null || names.contains('name')) {
      m.name = row.name;
      saved.name = rowSaved.name;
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
    Hooked m = this as Hooked;
    writer.startObject();
    writer.key('id');
    if (m.id case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('name');
    writer.string(m.name);
    writer.key('created_at');
    writer.dateTime(m.createdAt);
    writer.key('updated_at');
    writer.dateTime(m.updatedAt);
    writer.endObject();
  }
}

/// The values of a [Hooked] in the database.
final class _$HookedSaved extends SavedValues {
  _$HookedSaved(this.name, this.createdAt, this.updatedAt);

  String? name;
  DateTime? createdAt;
  DateTime? updatedAt;
}

/// Reads and writes [Hooked] as BSON.
final class HookedCodec implements BsonCodec<Hooked> {
  const HookedCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'name',
    'created_at',
    'updated_at',
  ]);

  @override
  Hooked read(BsonReader reader) {
    final BsonFields names = _names;
    final Hooked m = Hooked();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull) m.name = reader.readString();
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
  void write(BsonWriter writer, Hooked value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    if (value.name case String v) writer.writeString('name', v);
    if (value.createdAt case DateTime v) writer.writeDateTime('created_at', v);
    if (value.updatedAt case DateTime v) writer.writeDateTime('updated_at', v);
  }
}

/// The fields of [Hooked] for queries, changes and indexes.
abstract final class HookedFields {
  static const ModelField<Hooked, ObjectId> id = ModelField<Hooked, ObjectId>(
    '_id',
    const ObjectIdCodec(),
  );
  static const ModelField<Hooked, String> name = ModelField<Hooked, String>(
    'name',
    const StringCodec(),
  );
  static const ModelField<Hooked, DateTime> createdAt =
      ModelField<Hooked, DateTime>('created_at', const DateTimeCodec());
  static const ModelField<Hooked, DateTime> updatedAt =
      ModelField<Hooked, DateTime>('updated_at', const DateTimeCodec());
}

/// The queries and `save()` of [Bag].
abstract class BagGenerator extends Model<Bag> {
  @override
  String get $collection => 'bag';

  @override
  BsonCodec<Bag> get $codec => const BagCodec();

  @override
  bool get $timestamps => true;

  @override
  SavedValues $snapshot() {
    Bag m = this as Bag;
    return _$BagSaved(
      const ListCodec<BsonDocument>(DocumentCodec()).copyOrNull(m.items),
      m.createdAt,
      m.updatedAt,
    );
  }

  @override
  void $compare(covariant _$BagSaved saved, UpdateChanges<Bag> changes) {
    Bag m = this as Bag;
    changes.check(BagFields.items, m.items, saved.items);
    changes.check(BagFields.createdAt, m.createdAt, saved.createdAt);
    changes.check(BagFields.updatedAt, m.updatedAt, saved.updatedAt);
  }

  @override
  void $copyFrom(
    Bag row,
    covariant _$BagSaved saved,
    covariant _$BagSaved rowSaved,
    Set<String>? names,
  ) {
    Bag m = this as Bag;
    if (names == null || names.contains('items')) {
      m.items = row.items;
      saved.items = rowSaved.items;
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
    Bag m = this as Bag;
    writer.startObject();
    writer.key('id');
    if (m.id case ObjectId v) {
      const ObjectIdCodec().writeJson(writer, v);
    } else {
      writer.string(null);
    }
    writer.key('items');
    if (m.items case List<BsonDocument> v) {
      const ListCodec<BsonDocument>(DocumentCodec()).writeJson(writer, v);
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

/// The values of a [Bag] in the database.
final class _$BagSaved extends SavedValues {
  _$BagSaved(this.items, this.createdAt, this.updatedAt);

  List<BsonDocument>? items;
  DateTime? createdAt;
  DateTime? updatedAt;
}

/// Reads and writes [Bag] as BSON.
final class BagCodec implements BsonCodec<Bag> {
  const BagCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'items',
    'created_at',
    'updated_at',
  ]);

  @override
  Bag read(BsonReader reader) {
    final BsonFields names = _names;
    final Bag m = Bag();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull)
            m.items = const ListCodec<BsonDocument>(DocumentCodec())
                .readValue(reader);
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
  void write(BsonWriter writer, Bag value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    if (value.items case List<BsonDocument> v)
      const ListCodec<BsonDocument>(DocumentCodec())
          .writeValue(writer, 'items', v);
    if (value.createdAt case DateTime v) writer.writeDateTime('created_at', v);
    if (value.updatedAt case DateTime v) writer.writeDateTime('updated_at', v);
  }
}

/// The fields of [Bag] for queries, changes and indexes.
abstract final class BagFields {
  static const ModelField<Bag, ObjectId> id = ModelField<Bag, ObjectId>(
    '_id',
    const ObjectIdCodec(),
  );
  static const ModelField<Bag, List<BsonDocument>> items =
      ModelField<Bag, List<BsonDocument>>(
        'items',
        const ListCodec<BsonDocument>(DocumentCodec()),
      );
  static const ModelField<Bag, DateTime> createdAt = ModelField<Bag, DateTime>(
    'created_at',
    const DateTimeCodec(),
  );
  static const ModelField<Bag, DateTime> updatedAt = ModelField<Bag, DateTime>(
    'updated_at',
    const DateTimeCodec(),
  );
}

/// The queries and `save()` of [Counter].
abstract class CounterGenerator extends Model<Counter> {
  @override
  String get $collection => 'counter';

  @override
  BsonCodec<Counter> get $codec => const CounterCodec();

  @override
  bool get $timestamps => false;

  @override
  SavedValues $snapshot() {
    Counter m = this as Counter;
    return _$CounterSaved(
      m.title,
      m.views,
      const ListCodec<String>(StringCodec()).copy(m.tags),
      m.isOpen,
    );
  }

  @override
  void $compare(
    covariant _$CounterSaved saved,
    UpdateChanges<Counter> changes,
  ) {
    Counter m = this as Counter;
    changes.check(CounterFields.title, m.title, saved.title);
    changes.check(CounterFields.views, m.views, saved.views);
    changes.check(CounterFields.tags, m.tags, saved.tags);
    changes.check(CounterFields.isOpen, m.isOpen, saved.isOpen);
  }

  @override
  void $copyFrom(
    Counter row,
    covariant _$CounterSaved saved,
    covariant _$CounterSaved rowSaved,
    Set<String>? names,
  ) {
    Counter m = this as Counter;
    if (names == null || names.contains('title')) {
      m.title = row.title;
      saved.title = rowSaved.title;
    }
    if (names == null || names.contains('views')) {
      m.views = row.views;
      saved.views = rowSaved.views;
    }
    if (names == null || names.contains('tags')) {
      m.tags = row.tags;
      saved.tags = rowSaved.tags;
    }
    if (names == null || names.contains('is_open')) {
      m.isOpen = row.isOpen;
      saved.isOpen = rowSaved.isOpen;
    }
  }

  @override
  void writeJson(JsonWriter writer) {
    Counter m = this as Counter;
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
    writer.key('tags');
    const ListCodec<String>(StringCodec()).writeJson(writer, m.tags);
    writer.key('is_open');
    writer.boolean(m.isOpen);
    writer.endObject();
  }
}

/// The values of a [Counter] in the database.
final class _$CounterSaved extends SavedValues {
  _$CounterSaved(this.title, this.views, this.tags, this.isOpen);

  String title;
  int views;
  List<String> tags;
  bool isOpen;
}

/// Reads and writes [Counter] as BSON.
final class CounterCodec implements BsonCodec<Counter> {
  const CounterCodec();

  static final BsonFields _names = BsonFields(const <String>[
    '_id',
    'title',
    'views',
    'tags',
    'is_open',
  ]);

  @override
  Counter read(BsonReader reader) {
    final BsonFields names = _names;
    final Counter m = Counter();
    while (true) {
      switch (reader.nextField(names)) {
        case 0:
          if (!reader.isNull) m.id = reader.readObjectId();
        case 1:
          if (!reader.isNull) m.title = reader.readString();
        case 2:
          if (!reader.isNull) m.views = reader.readInt();
        case 3:
          if (!reader.isNull)
            m.tags = const ListCodec<String>(StringCodec()).readValue(reader);
        case 4:
          if (!reader.isNull) m.isOpen = reader.readBool();

        case BsonFields.end:
          m.$markSaved();
          return m;
      }
    }
  }

  @override
  void write(BsonWriter writer, Counter value) {
    if (value.id case ObjectId v) writer.writeObjectId('_id', v);
    writer.writeString('title', value.title);
    writer.writeInt('views', value.views);
    const ListCodec<String>(StringCodec())
        .writeValue(writer, 'tags', value.tags);
    writer.writeBool('is_open', value.isOpen);
  }
}

/// The fields of [Counter] for queries, changes and indexes.
abstract final class CounterFields {
  static const ModelField<Counter, ObjectId> id = ModelField<Counter, ObjectId>(
    '_id',
    const ObjectIdCodec(),
  );
  static const ModelField<Counter, String> title = ModelField<Counter, String>(
    'title',
    const StringCodec(),
  );
  static const ModelField<Counter, int> views = ModelField<Counter, int>(
    'views',
    const IntCodec(),
  );
  static const ModelField<Counter, List<String>> tags =
      ModelField<Counter, List<String>>(
        'tags',
        const ListCodec<String>(StringCodec()),
      );
  static const ModelField<Counter, bool> isOpen = ModelField<Counter, bool>(
    'is_open',
    const BoolCodec(),
  );
}
