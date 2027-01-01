part of 'bson.dart';

/// Fields with a name and a value, in their order. The order counts: the first
/// field of a command is its name, and a sort goes by its first field first.
///
/// ```dart
/// BsonDocument stage = BsonDocument()
///   ..setDocument(r'$match', BsonDocument()..setString('city', 'Yangon'));
/// ```
///
/// A getter like [getInt] throws a [BsonException] when the field is missing
/// or has another type. [getIntOrNull] gives null for a field that is missing
/// or null, and still throws for another type.
///
/// Bytes can have a name two times. All fields stay, and a getter gives the
/// first one.
///
/// `==` is true only for the same object. To compare the content, compare
/// [toBytes].
final class BsonDocument extends BsonValue implements BsonWritable {
  /// With the [fields], eg. `<(String, BsonValue)>[('a', BsonInt32(1))]`.
  BsonDocument([List<(String, BsonValue)> fields = const <Never>[]])
    : super._() {
    for ((String, BsonValue) field in fields) {
      set(field.$1, field.$2);
    }
  }

  /// The document in [bytes]. They must be this document and nothing more.
  factory BsonDocument.fromBytes(Uint8List bytes) {
    BsonReader reader = BsonReader(bytes);
    if (reader._end + 1 != bytes.length) {
      throw const BsonException('There are more bytes after the document');
    }
    return reader._rest();
  }

  /// The document in the Extended JSON [text], canonical or relaxed. Other
  /// text is a [FormatException].
  factory BsonDocument.fromExtendedJson(String text) =>
      _ExtendedJson.parse(text);

  // ponytail: a search looks at each name. That is the fastest for a usual
  // document. Add an index when one with thousands of fields matters.
  final List<String> _names = <String>[];
  final List<BsonValue> _values = <BsonValue>[];

  @override
  BsonType get type => BsonType.document;

  int get length => _names.length;
  bool get isEmpty => _names.isEmpty;

  /// The names and the values, in their order. They show later changes too.
  Iterable<String> get names => _names.skip(0);
  Iterable<BsonValue> get values => _values.skip(0);

  bool contains(String name) => _names.contains(name);

  /// The value of [name], or null when it is missing.
  BsonValue? operator [](String name) {
    int at = _names.indexOf(name);
    return at < 0 ? null : _values[at];
  }

  /// Sets [name]. A field that is there keeps its place.
  void set(String name, BsonValue value) {
    int at = _names.indexOf(name);
    if (at >= 0) {
      _values[at] = value;
      return;
    }
    _checkNoZero(name, 'a field name');
    _add(name, value);
  }

  void _add(String name, BsonValue value) {
    _names.add(name);
    _values.add(value);
  }

  void setString(String name, String value) => set(name, BsonString(value));
  void setInt(String name, int value) => set(name, BsonValue.ofInt(value));
  void setDouble(String name, double value) => set(name, BsonDouble(value));
  void setBool(String name, bool value) => set(name, BsonBool(value));
  void setNull(String name) => set(name, const BsonNull());
  void setDateTime(String name, DateTime value) =>
      set(name, BsonDateTime(value));
  void setObjectId(String name, ObjectId value) => set(name, value);
  void setDocument(String name, BsonDocument value) => set(name, value);
  void setArray(String name, BsonArray value) => set(name, value);

  /// Removes [name], and gives its value.
  BsonValue? remove(String name) {
    int at = _names.indexOf(name);
    if (at < 0) return null;
    _names.removeAt(at);
    return _values.removeAt(at);
  }

  String getString(String name) => getStringOrNull(name) ?? _missing(name);
  String? getStringOrNull(String name) => switch (this[name]) {
    BsonString(:String value) => value,
    BsonValue? other => _nothing(name, other, 'a string'),
  };

  /// Also reads a double with no fraction: the server makes doubles of ints in
  /// some sums.
  int getInt(String name) => getIntOrNull(name) ?? _missing(name);
  int? getIntOrNull(String name) => switch (this[name]) {
    BsonInt32(:int value) || BsonInt64(:int value) => value,
    BsonDouble(:double value) when _wholeOf(value) != null => _wholeOf(value),
    BsonValue? other => _nothing(name, other, 'an int'),
  };

  /// Also reads an int. One over 2^53 becomes the nearest double.
  double getDouble(String name) => getDoubleOrNull(name) ?? _missing(name);
  double? getDoubleOrNull(String name) => switch (this[name]) {
    BsonDouble(:double value) => value,
    BsonInt32(:int value) || BsonInt64(:int value) => value.toDouble(),
    BsonValue? other => _nothing(name, other, 'a double'),
  };

  bool getBool(String name) => getBoolOrNull(name) ?? _missing(name);
  bool? getBoolOrNull(String name) => switch (this[name]) {
    BsonBool(:bool value) => value,
    BsonValue? other => _nothing(name, other, 'a bool'),
  };

  /// In UTC.
  DateTime getDateTime(String name) =>
      getDateTimeOrNull(name) ?? _missing(name);
  DateTime? getDateTimeOrNull(String name) => switch (this[name]) {
    BsonDateTime value => value.value,
    BsonValue? other => _nothing(name, other, 'a DateTime'),
  };

  ObjectId getObjectId(String name) =>
      getObjectIdOrNull(name) ?? _missing(name);
  ObjectId? getObjectIdOrNull(String name) => switch (this[name]) {
    ObjectId value => value,
    BsonValue? other => _nothing(name, other, 'an ObjectId'),
  };

  Decimal128 getDecimal(String name) =>
      getDecimalOrNull(name) ?? _missing(name);
  Decimal128? getDecimalOrNull(String name) => switch (this[name]) {
    Decimal128 value => value,
    BsonValue? other => _nothing(name, other, 'a Decimal128'),
  };

  /// The bytes of a binary value of any subtype.
  Uint8List getBytes(String name) => getBytesOrNull(name) ?? _missing(name);
  Uint8List? getBytesOrNull(String name) => switch (this[name]) {
    BsonBinary(:Uint8List bytes) => bytes,
    BsonValue? other => _nothing(name, other, 'binary'),
  };

  BsonDocument getDocument(String name) =>
      getDocumentOrNull(name) ?? _missing(name);
  BsonDocument? getDocumentOrNull(String name) => switch (this[name]) {
    BsonDocument value => value,
    BsonValue? other => _nothing(name, other, 'a document'),
  };

  BsonArray getArray(String name) => getArrayOrNull(name) ?? _missing(name);
  BsonArray? getArrayOrNull(String name) => switch (this[name]) {
    BsonArray value => value,
    BsonValue? other => _nothing(name, other, 'an array'),
  };

  Never _missing(String name) =>
      throw BsonException('The field "$name" is missing or null');

  /// Null for no value. Another [value] has the wrong type.
  static Null _nothing(String name, BsonValue? value, String want) {
    if (value == null || value is BsonNull || value is BsonUndefined) {
      return null;
    }
    throw _wrongType(name, value.type, want);
  }

  @override
  void writeFields(BsonWriter writer) {
    for (int i = 0; i < _names.length; i++) {
      writer.writeValue(_names[i], _values[i]);
    }
  }

  /// The BSON bytes.
  Uint8List toBytes() => (BsonWriter(256)..writeDocument(null, this)).toBytes();

  /// The document as Extended JSON: JSON with objects like `{"$oid": "..."}`
  /// for the types that JSON does not have.
  ///
  /// The relaxed form is easy to read, but an int32 and an int64 look the
  /// same. The [canonical] form keeps each type.
  String toExtendedJson({bool canonical = false}) =>
      _ExtendedJson(canonical).write(this);

  /// The relaxed Extended JSON.
  @override
  String toString() => toExtendedJson();
}

/// Values in their order.
///
/// `==` is true only for the same object, as for a [BsonDocument].
final class BsonArray extends BsonValue {
  BsonArray([List<BsonValue> values = const <Never>[]])
    : values = <BsonValue>[...values],
      super._();

  /// Eg. for an `$in` with texts.
  BsonArray.strings(Iterable<String> values)
    : values = <BsonValue>[for (String value in values) BsonString(value)],
      super._();

  BsonArray.ints(Iterable<int> values)
    : values = <BsonValue>[for (int value in values) BsonValue.ofInt(value)],
      super._();

  /// The list of this array: a change of it changes the array.
  final List<BsonValue> values;

  @override
  BsonType get type => BsonType.array;

  int get length => values.length;
  BsonValue operator [](int index) => values[index];
  void add(BsonValue value) => values.add(value);

  /// The relaxed Extended JSON.
  @override
  String toString() => const _ExtendedJson(false).write(this);
}

BsonException _wrongType(String name, BsonType type, String want) =>
    BsonException('The field "$name" is not $want, its type is ${type.name}');
