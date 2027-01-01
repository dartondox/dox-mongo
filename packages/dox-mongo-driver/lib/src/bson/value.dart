part of 'bson.dart';

/// A value of BSON. There is one class for each type, so a `switch` can look
/// at all of them.
sealed class BsonValue {
  const BsonValue._();

  /// [value] as a [BsonInt32] when it fits, else as a [BsonInt64].
  static BsonValue ofInt(int value) =>
      value == value.toSigned(32) ? BsonInt32(value) : BsonInt64(value);

  BsonType get type;
}

final class BsonDouble extends BsonValue {
  const BsonDouble(this.value) : super._();

  final double value;

  @override
  BsonType get type => BsonType.double;

  @override
  bool operator ==(Object other) =>
      other is BsonDouble &&
      (other.value == value || other.value.isNaN && value.isNaN);

  @override
  int get hashCode => value.isNaN ? 0 : value.hashCode;

  @override
  String toString() => '$value';
}

final class BsonString extends BsonValue {
  const BsonString(this.value) : super._();

  final String value;

  @override
  BsonType get type => BsonType.string;

  @override
  bool operator ==(Object other) => other is BsonString && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

void _checkSubtype(int subtype) {
  if (subtype < 0 || subtype > 255) {
    throw BsonException('The subtype $subtype is not from 0 to 255');
  }
}

/// Bytes, with a [subtype] that says what they are (0: just bytes).
final class BsonBinary extends BsonValue {
  BsonBinary(this.bytes, {this.subtype = 0}) : super._() {
    _checkSubtype(subtype);
  }

  /// A UUID from its text, eg. `73ffd264-44b3-4c69-90e8-e7d1dfc035d4`.
  factory BsonBinary.uuid(String text) {
    if (!_uuid.hasMatch(text)) {
      throw const BsonException('The text is not a UUID');
    }
    String hex = text.replaceAll('-', '');
    Uint8List bytes = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      bytes[i] =
          _hexDigit(hex.codeUnitAt(2 * i)) << 4 |
          _hexDigit(hex.codeUnitAt(2 * i + 1));
    }
    return BsonBinary(bytes, subtype: 4);
  }

  static final RegExp _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  final Uint8List bytes;
  final int subtype;

  @override
  BsonType get type => BsonType.binary;

  @override
  bool operator ==(Object other) {
    if (other is! BsonBinary ||
        other.subtype != subtype ||
        other.bytes.length != bytes.length) {
      return false;
    }
    for (int i = 0; i < bytes.length; i++) {
      if (other.bytes[i] != bytes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(subtype, Object.hashAll(bytes));
}

final class BsonBool extends BsonValue {
  const BsonBool(this.value) : super._();

  final bool value;

  @override
  BsonType get type => BsonType.bool;

  @override
  bool operator ==(Object other) => other is BsonBool && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => '$value';
}

/// A time in milliseconds. It can be out of the limits of a [DateTime].
final class BsonDateTime extends BsonValue {
  const BsonDateTime.fromMilliseconds(this.milliseconds) : super._();

  /// The microseconds of [time] are lost.
  BsonDateTime(DateTime time) : this.fromMilliseconds(_millisOf(time));

  /// since 1970, in UTC
  final int milliseconds;

  /// In UTC. A time over the limits of a [DateTime] is a [BsonException].
  DateTime get value =>
      _timeOf(milliseconds) ??
      (throw BsonException('$milliseconds ms is too far for a DateTime'));

  @override
  BsonType get type => BsonType.dateTime;

  @override
  bool operator ==(Object other) =>
      other is BsonDateTime && other.milliseconds == milliseconds;

  @override
  int get hashCode => milliseconds.hashCode;

  @override
  String toString() =>
      _timeOf(milliseconds)?.toIso8601String() ?? '$milliseconds ms';
}

final class BsonNull extends BsonValue {
  const BsonNull() : super._();

  @override
  BsonType get type => BsonType.nullValue;

  @override
  bool operator ==(Object other) => other is BsonNull;

  @override
  int get hashCode => 1;

  @override
  String toString() => 'null';
}

/// A regular expression for the server.
final class BsonRegex extends BsonValue {
  /// [options] are letters, eg. `i` for any case. They are put in the order of
  /// the alphabet, as the server wants it. More than 32 are a
  /// [BsonException]: the server knows only a few.
  BsonRegex(this.pattern, [String options = ''])
    : options = _sorted(options),
      super._() {
    _checkNoZero(pattern, 'a regex');
    _checkNoZero(options, 'the options of a regex');
  }

  static String _sorted(String options) {
    if (options.length < 2) return options;
    if (options.length > 32) {
      throw const BsonException('A regex has 32 options at most');
    }
    return String.fromCharCodes(options.runes.toList()..sort());
  }

  final String pattern;
  final String options;

  @override
  BsonType get type => BsonType.regex;

  @override
  bool operator ==(Object other) =>
      other is BsonRegex &&
      other.pattern == pattern &&
      other.options == options;

  @override
  int get hashCode => Object.hash(pattern, options);

  @override
  String toString() => '/$pattern/$options';
}

/// An old type of MongoDB: the id of a document in the collection
/// [namespace]. Only to read old data.
final class BsonDbPointer extends BsonValue {
  const BsonDbPointer(this.namespace, this.id) : super._();

  final String namespace;
  final ObjectId id;

  @override
  BsonType get type => BsonType.dbPointer;

  @override
  bool operator ==(Object other) =>
      other is BsonDbPointer && other.namespace == namespace && other.id == id;

  @override
  int get hashCode => Object.hash(namespace, id);
}

/// JavaScript code.
final class BsonCode extends BsonValue {
  const BsonCode(this.code) : super._();

  final String code;

  @override
  BsonType get type => BsonType.code;

  @override
  bool operator ==(Object other) => other is BsonCode && other.code == code;

  @override
  int get hashCode => code.hashCode;
}

/// An old type of MongoDB: a text. Only to read old data.
final class BsonSymbol extends BsonValue {
  const BsonSymbol(this.value) : super._();

  final String value;

  @override
  BsonType get type => BsonType.symbol;

  @override
  bool operator ==(Object other) => other is BsonSymbol && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// An old type of MongoDB: JavaScript code with the values of its variables.
///
/// `==` is true only for the same object, as for a [BsonDocument].
final class BsonCodeWithScope extends BsonValue {
  const BsonCodeWithScope(this.code, this.scope) : super._();

  final String code;
  final BsonDocument scope;

  @override
  BsonType get type => BsonType.codeWithScope;
}

final class BsonInt32 extends BsonValue {
  /// A [value] that needs more than 32 bits is a [BsonException].
  BsonInt32(this.value) : super._() {
    if (value != value.toSigned(32)) {
      throw BsonException('$value does not fit in an int32');
    }
  }

  final int value;

  @override
  BsonType get type => BsonType.int32;

  @override
  bool operator ==(Object other) => other is BsonInt32 && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => '$value';
}

/// The time that the server uses inside, eg. for the order of writes. For the
/// times of an app there is [BsonDateTime].
final class BsonTimestamp extends BsonValue {
  /// Both have 32 bits with no sign.
  BsonTimestamp(this.seconds, this.increment) : super._() {
    if (seconds != seconds.toUnsigned(32) ||
        increment != increment.toUnsigned(32)) {
      throw const BsonException('A timestamp has two numbers of 32 bits');
    }
  }

  /// since 1970
  final int seconds;

  /// the number of the write in this second
  final int increment;

  @override
  BsonType get type => BsonType.timestamp;

  @override
  bool operator ==(Object other) =>
      other is BsonTimestamp &&
      other.seconds == seconds &&
      other.increment == increment;

  @override
  int get hashCode => Object.hash(seconds, increment);

  @override
  String toString() => 'Timestamp($seconds, $increment)';
}

final class BsonInt64 extends BsonValue {
  const BsonInt64(this.value) : super._();

  final int value;

  @override
  BsonType get type => BsonType.int64;

  @override
  bool operator ==(Object other) => other is BsonInt64 && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => '$value';
}

/// An old type of MongoDB. Only to read old data.
final class BsonUndefined extends BsonValue {
  const BsonUndefined() : super._();

  @override
  BsonType get type => BsonType.undefined;

  @override
  bool operator ==(Object other) => other is BsonUndefined;

  @override
  int get hashCode => 2;
}

/// It is less than all other values.
final class BsonMinKey extends BsonValue {
  const BsonMinKey() : super._();

  @override
  BsonType get type => BsonType.minKey;

  @override
  bool operator ==(Object other) => other is BsonMinKey;

  @override
  int get hashCode => 3;
}

/// It is more than all other values.
final class BsonMaxKey extends BsonValue {
  const BsonMaxKey() : super._();

  @override
  BsonType get type => BsonType.maxKey;

  @override
  bool operator ==(Object other) => other is BsonMaxKey;

  @override
  int get hashCode => 4;
}
