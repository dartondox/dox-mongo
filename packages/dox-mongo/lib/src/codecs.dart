import 'dart:typed_data';

import 'package:dox_annotation/dox_annotation.dart';
import 'package:dox_mongo/src/json_object.dart';
import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// Reads and writes the values of a field. `dox_mongo_builder` picks it by the
/// type of the field.
abstract class ValueCodec<V> {
  const ValueCodec();

  /// Reads the value that [reader] is at. It is not null.
  V readValue(BsonReader reader);

  /// Writes [value] with [name], or as the next item of an array.
  void writeValue(BsonWriter writer, String? name, V value);

  void writeJson(JsonWriter writer, V value);

  /// True when the two are the same in the database: `save()` then does not
  /// send the field.
  bool isSame(V a, V b) => a == b;

  /// A value that does not change when the app changes [value] in place, eg.
  /// with `tags.add()`. So `save()` sees that change too.
  V copy(V value) => value;

  /// For the generated code.
  V? copyOrNull(V? value) => value == null ? null : copy(value);
}

final class StringCodec extends ValueCodec<String> {
  const StringCodec();

  @override
  String readValue(BsonReader reader) => reader.readString();

  @override
  void writeValue(BsonWriter writer, String? name, String value) =>
      writer.writeString(name, value);

  @override
  void writeJson(JsonWriter writer, String value) => writer.string(value);
}

final class IntCodec extends ValueCodec<int> {
  const IntCodec();

  @override
  int readValue(BsonReader reader) => reader.readInt();

  @override
  void writeValue(BsonWriter writer, String? name, int value) =>
      writer.writeInt(name, value);

  @override
  void writeJson(JsonWriter writer, int value) => writer.integer(value);
}

final class DoubleCodec extends ValueCodec<double> {
  const DoubleCodec();

  @override
  double readValue(BsonReader reader) => reader.readDouble();

  @override
  void writeValue(BsonWriter writer, String? name, double value) =>
      writer.writeDouble(name, value);

  @override
  void writeJson(JsonWriter writer, double value) => writer.value(value);

  // NaN is not == NaN
  @override
  bool isSame(double a, double b) => a == b || a.isNaN && b.isNaN;
}

final class BoolCodec extends ValueCodec<bool> {
  const BoolCodec();

  @override
  bool readValue(BsonReader reader) => reader.readBool();

  @override
  void writeValue(BsonWriter writer, String? name, bool value) =>
      writer.writeBool(name, value);

  @override
  void writeJson(JsonWriter writer, bool value) => writer.boolean(value);
}

/// In UTC after a read. The database has no microseconds.
final class DateTimeCodec extends ValueCodec<DateTime> {
  const DateTimeCodec();

  @override
  DateTime readValue(BsonReader reader) => reader.readDateTime();

  @override
  void writeValue(BsonWriter writer, String? name, DateTime value) =>
      writer.writeDateTime(name, value);

  @override
  void writeJson(JsonWriter writer, DateTime value) => writer.dateTime(value);

  @override
  bool isSame(DateTime a, DateTime b) =>
      a.millisecondsSinceEpoch == b.millisecondsSinceEpoch;
}

/// The hex text in JSON.
final class ObjectIdCodec extends ValueCodec<ObjectId> {
  const ObjectIdCodec();

  @override
  ObjectId readValue(BsonReader reader) => reader.readObjectId();

  @override
  void writeValue(BsonWriter writer, String? name, ObjectId value) =>
      writer.writeObjectId(name, value);

  @override
  void writeJson(JsonWriter writer, ObjectId value) =>
      writer.string(value.toString());
}

/// A text in JSON, so that no digit is lost.
final class DecimalCodec extends ValueCodec<Decimal128> {
  const DecimalCodec();

  @override
  Decimal128 readValue(BsonReader reader) => reader.readDecimal();

  @override
  void writeValue(BsonWriter writer, String? name, Decimal128 value) =>
      writer.writeDecimal(name, value);

  @override
  void writeJson(JsonWriter writer, Decimal128 value) =>
      writer.string(value.toString());
}

/// A list of numbers in JSON.
final class BinaryCodec extends ValueCodec<Uint8List> {
  const BinaryCodec();

  @override
  Uint8List readValue(BsonReader reader) => reader.readBinary();

  @override
  void writeValue(BsonWriter writer, String? name, Uint8List value) =>
      writer.writeBinary(name, value);

  @override
  void writeJson(JsonWriter writer, Uint8List value) => writer.value(value);

  @override
  bool isSame(Uint8List a, Uint8List b) => _sameBytes(a, b);

  @override
  Uint8List copy(Uint8List value) => Uint8List.fromList(value);
}

/// Extended JSON in JSON.
final class DocumentCodec extends ValueCodec<BsonDocument> {
  const DocumentCodec();

  @override
  BsonDocument readValue(BsonReader reader) => reader.readDocument();

  @override
  void writeValue(BsonWriter writer, String? name, BsonDocument value) =>
      writer.writeDocument(name, value);

  @override
  void writeJson(JsonWriter writer, BsonDocument value) =>
      writer.run(JsonRun(value.toExtendedJson()));

  @override
  bool isSame(BsonDocument a, BsonDocument b) =>
      _sameBytes(a.toBytes(), b.toBytes());

  @override
  BsonDocument copy(BsonDocument value) =>
      BsonDocument.fromBytes(value.toBytes());
}

/// An enum is stored as its name. Another text in the database is an error.
final class EnumCodec<E extends Enum> extends ValueCodec<E> {
  const EnumCodec(this.values);

  final List<E> values;

  @override
  E readValue(BsonReader reader) {
    String name = reader.readString();
    for (E value in values) {
      if (value.name == name) return value;
    }
    throw BsonException('The field "${reader.name}" is not a value of $E');
  }

  @override
  void writeValue(BsonWriter writer, String? name, E value) =>
      writer.writeString(name, value.name);

  @override
  void writeJson(JsonWriter writer, E value) => writer.string(value.name);
}

final class ListCodec<V> extends ValueCodec<List<V>> {
  const ListCodec(this.item);

  final ValueCodec<V> item;

  @override
  List<V> readValue(BsonReader reader) {
    List<V> values = <V>[];
    reader.startArray();
    while (reader.next()) {
      values.add(item.readValue(reader));
    }
    reader.end();
    return values;
  }

  @override
  void writeValue(BsonWriter writer, String? name, List<V> value) {
    writer.startArray(name);
    for (V each in value) {
      item.writeValue(writer, null, each);
    }
    writer.end();
  }

  @override
  void writeJson(JsonWriter writer, List<V> value) => writer.value(
    value is List<String> || value is List<num> || value is List<bool>
        ? value
        : <JsonWritable>[for (V each in value) _JsonItem<V>(item, each)],
  );

  @override
  bool isSame(List<V> a, List<V> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (!item.isSame(a[i], b[i])) return false;
    }
    return true;
  }

  @override
  List<V> copy(List<V> value) => <V>[for (V each in value) item.copy(each)];
}

final class _JsonItem<V> implements JsonWritable {
  const _JsonItem(this._codec, this._value);

  final ValueCodec<V> _codec;
  final V _value;

  @override
  void writeJson(JsonWriter writer) => _codec.writeJson(writer, _value);

  /// For `jsonEncode()`, which finds it by its name.
  Object? toJson() => TreeWriter.valueOf(this);
}

/// The codec of an `@Embedded()` class, eg. `AuthorCodec`. `dox_mongo_builder`
/// writes it.
///
/// It is also a [BsonCodec]: `getAs()` and `aggregate()` read their rows with
/// it.
abstract class EmbeddedCodec<V> extends ValueCodec<V> implements BsonCodec<V> {
  const EmbeddedCodec();

  /// The names of the fields in the database.
  List<String> get fields;

  /// [value] for a response or `jsonEncode()`, with no hidden fields. The class
  /// itself has no JSON code.
  JsonWritable json(V value) => _JsonItem<V>(this, value);

  /// [json] for a list, eg. the rows of `getAs()`.
  ///
  /// ```dart
  /// const PostTitleCodec codec = PostTitleCodec();
  /// return codec.jsonList(await Post().getAs(codec));
  /// ```
  List<JsonWritable> jsonList(List<V> values) => <JsonWritable>[
    for (V value in values) json(value),
  ];

  @override
  V readValue(BsonReader reader) {
    reader.startDocument();
    V value = read(reader);
    reader.end();
    return value;
  }

  @override
  void writeValue(BsonWriter writer, String? name, V value) {
    writer.startDocument(name);
    write(writer, value);
    writer.end();
  }

  // the class has no == that we can trust
  @override
  bool isSame(V a, V b) =>
      identical(a, b) || _sameBytes(_bytesOf(a), _bytesOf(b));

  Uint8List _bytesOf(V value) {
    BsonWriter writer = BsonWriter(256);
    writeValue(writer, null, value);
    return writer.toBytes();
  }

  /// For the generated code: [name] has no value, and [V] needs one.
  static Never missing(String type, String name) => throw BsonException(
    'The field "$name" is missing or null, and $type needs it',
  );
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
