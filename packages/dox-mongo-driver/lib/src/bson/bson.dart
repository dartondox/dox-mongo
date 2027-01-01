/// One library for all of BSON: the values are a sealed class, and the reader
/// and the writer use their private parts.
library;

import 'dart:convert' as sdk;
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_convert/dox_convert.dart';
import 'package:dox_convert/utf8_into.dart';
import 'package:dox_io/pool.dart' show OutBuffer;
import 'package:dox_mongo_driver/src/mongo_exception.dart';

part 'codec.dart';
part 'decimal128.dart';
part 'document.dart';
part 'extended_json.dart';
part 'object_id.dart';
part 'reader.dart';
part 'value.dart';
part 'writer.dart';

/// The most levels of documents and arrays in each other.
///
/// Bad data must not use up the stack. The server stores 100 levels at most,
/// and an answer adds some around them.
const int _maxDepth = 250;

/// Data that is not valid BSON, or a value that BSON can not have.
///
/// It is a [FormatException], so code that reads text with `ObjectId.parse`
/// needs to know only that one. It is also a [MongoException], as all errors of
/// the driver.
class BsonException extends FormatException implements MongoException {
  const BsonException(super.message);

  /// None: bad data stays bad.
  @override
  List<String> get labels => const <String>[];

  @override
  bool hasLabel(String label) => false;

  @override
  MongoException withLabel(String label) => this;

  @override
  MongoException relabeled(List<String> labels) => this;

  @override
  String toString() => 'BsonException: $message';
}

/// The types of BSON, with the [byte] of each.
enum BsonType {
  double(0x01),
  string(0x02),
  document(0x03),
  array(0x04),
  binary(0x05),
  undefined(0x06),
  objectId(0x07),
  bool(0x08),
  dateTime(0x09),
  nullValue(0x0A),
  regex(0x0B),
  dbPointer(0x0C),
  code(0x0D),
  symbol(0x0E),
  codeWithScope(0x0F),
  int32(0x10),
  timestamp(0x11),
  int64(0x12),
  decimal128(0x13),
  minKey(0xFF),
  maxKey(0x7F);

  const BsonType(this.byte);

  final int byte;

  /// The type of a [byte] that the reader has checked.
  static BsonType _of(int byte) => switch (byte) {
    0xFF => minKey,
    0x7F => maxKey,
    _ => values[byte - 1],
  };
}

/// [value] as an int when it has no fraction and fits. Else null.
int? _wholeOf(double value) =>
    value >= -9223372036854775808.0 &&
        value < 9223372036854775808.0 &&
        value == value.truncateToDouble()
    ? value.toInt()
    : null;

/// The milliseconds of [time]. BSON has no microseconds: they are cut off
/// towards the past, also before 1970, so the order of two times stays.
int _millisOf(DateTime time) {
  int micros = time.microsecondsSinceEpoch;
  return (micros - micros % 1000) ~/ 1000;
}

/// Null when a [DateTime] can not have [millis]: BSON has 64 bits for them.
DateTime? _timeOf(int millis) =>
    millis >= -8640000000000000 && millis <= 8640000000000000
    ? DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true)
    : null;

/// The longest text of a number. The longest one that a [Decimal128] can have
/// has about 6200 digits. Millions of digits would use up the stack in a
/// [RegExp].
const int _longestNumber = 10000;

/// A zero byte ends a name and a regex in BSON. One inside would end it early,
/// and the rest would be read as other fields.
void _checkNoZero(String text, String what) {
  if (text.contains('\u0000')) {
    throw BsonException('A zero byte is not allowed in $what');
  }
}
