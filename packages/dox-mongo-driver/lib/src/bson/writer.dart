part of 'bson.dart';

/// Writes BSON into one buffer that grows, with no objects in between.
///
/// ```dart
/// writer.startDocument();
/// writer.writeString('title', 'Hello');
/// writer.startArray('tags');
/// writer.writeString(null, 'dart');
/// writer.end();
/// writer.end();
/// ```
///
/// A field of a document has a name. An item of an array has none: its name is
/// null, and the writer counts. A whole document starts with no name too.
///
/// Before and after a document, other bytes can go in the same buffer, eg. the
/// header of a message: see [out], [len], [ensure] and [bytes]. An error in
/// the middle leaves half of a document: call [clear] then.
final class BsonWriter extends OutBuffer {
  /// With room for [size] bytes at the start.
  // the buffer grows by doubling, so it can not start with 0
  BsonWriter([int size = 1 << 14]) : super(max(size, 1));

  /// Outside of a document, and in a document. In an array: the next index.
  static const int _outside = -2;
  static const int _named = -1;

  /// The longest document: its length has 31 bits.
  static const int _longest = 0x7FFFFFFF;

  /// Of each open document around this one: its start, and its [_index].
  final List<int> _open = <int>[];
  int _start = 0;
  int _index = _outside;

  /// Empty again, with the same memory.
  void clear() => reset();

  @override
  void reset() {
    super.reset();
    _open.clear();
    _index = _outside;
  }

  /// A copy of all the bytes.
  Uint8List toBytes() => out.sublist(0, len);

  /// The type and the name of a field. Then there is room for [size] more
  /// bytes.
  void _field(int type, String? name, int size) {
    if (name == null) return _item(type, size);
    if (_index != _named) {
      throw StateError('A name is only for a field of a document');
    }
    int n = name.length;
    ensure(n * 3 + 2 + size);
    Uint8List o = out;
    int at = len;
    o[at++] = type;
    for (int i = 0; i < n; i++) {
      int c = name.codeUnitAt(i);
      if (c == 0) {
        throw const BsonException('A zero byte is not allowed in a field name');
      }
      if (c > 127) {
        _checkNoZero(name, 'a field name');
        at = utf8Into(name, i, n, o, at);
        break;
      }
      o[at++] = c;
    }
    o[at] = 0;
    len = at + 1;
  }

  /// Like [_field], for the next item of an array.
  void _item(int type, int size) {
    int index = _index;
    if (index < 0) throw StateError('Only an item of an array has no name');
    _index = index + 1;
    ensure(22 + size);
    out[len++] = type;
    int digits = 1;
    for (int rest = index; rest >= 10; rest ~/= 10) {
      digits++;
    }
    for (int at = len + digits - 1; at >= len; at--) {
      out[at] = 0x30 + index % 10;
      index ~/= 10;
    }
    len += digits;
    out[len++] = 0;
  }

  void writeDouble(String? name, double value) {
    _field(0x01, name, 8);
    outData.setFloat64(len, value, Endian.little);
    len += 8;
  }

  /// Half of a surrogate pair becomes U+FFFD.
  void writeString(String? name, String value) {
    _field(0x02, name, 0);
    _text(value);
  }

  /// As an int32 when it fits, else as an int64.
  void writeInt(String? name, int value) {
    if (value == value.toSigned(32)) {
      _field(0x10, name, 4);
      _int32(value);
    } else {
      _writeInt64(0x12, name, value);
    }
  }

  void writeBool(String? name, bool value) {
    _field(0x08, name, 1);
    out[len++] = value ? 1 : 0;
  }

  void writeNull(String? name) => _field(0x0A, name, 0);

  /// The microseconds of [value] are lost: BSON has milliseconds.
  void writeDateTime(String? name, DateTime value) =>
      _writeInt64(0x09, name, _millisOf(value));

  void writeObjectId(String? name, ObjectId value) {
    _field(0x07, name, 12);
    _id(value);
  }

  /// A [subtype] that is not from 0 to 255 is a [BsonException].
  void writeBinary(String? name, Uint8List value, {int subtype = 0}) {
    _checkSubtype(subtype);
    _field(0x05, name, 9);
    // the old subtype 2 has its length two times
    bool old = subtype == 2;
    _int32(old ? value.length + 4 : value.length);
    out[len++] = subtype;
    if (old) _int32(value.length);
    bytes(value);
  }

  void writeDecimal(String? name, Decimal128 value) {
    _field(0x13, name, 16);
    outData.setInt64(len, value._low, Endian.little);
    outData.setInt64(len + 8, value._high, Endian.little);
    len += 16;
  }

  void writeTimestamp(String? name, BsonTimestamp value) =>
      _writeInt64(0x11, name, value.seconds << 32 | value.increment);

  /// Also for a whole document, with no name.
  void writeDocument(String? name, BsonDocument value) {
    startDocument(name);
    List<String> names = value._names;
    for (int i = 0; i < names.length; i++) {
      writeValue(names[i], value._values[i]);
    }
    end();
  }

  void writeArray(String? name, BsonArray value) {
    startArray(name);
    for (BsonValue item in value.values) {
      writeValue(null, item);
    }
    end();
  }

  void writeValue(String? name, BsonValue value) {
    switch (value) {
      case BsonString(:String value):
        writeString(name, value);
      case BsonInt32(:int value):
        _field(0x10, name, 4);
        _int32(value);
      case BsonInt64(:int value):
        _writeInt64(0x12, name, value);
      case BsonDouble(:double value):
        writeDouble(name, value);
      case BsonBool(:bool value):
        writeBool(name, value);
      case BsonDocument():
        writeDocument(name, value);
      case BsonArray():
        writeArray(name, value);
      case ObjectId():
        writeObjectId(name, value);
      case BsonDateTime(:int milliseconds):
        _writeInt64(0x09, name, milliseconds);
      case BsonBinary(:Uint8List bytes, :int subtype):
        writeBinary(name, bytes, subtype: subtype);
      case Decimal128():
        writeDecimal(name, value);
      case BsonTimestamp():
        writeTimestamp(name, value);
      case BsonRegex(:String pattern, :String options):
        _field(0x0B, name, 0);
        _zeroText(pattern);
        _zeroText(options);
      case BsonCode(:String code):
        _field(0x0D, name, 0);
        _text(code);
      case BsonSymbol(:String value):
        _field(0x0E, name, 0);
        _text(value);
      case BsonDbPointer(:String namespace, :ObjectId id):
        _field(0x0C, name, 0);
        _text(namespace);
        ensure(12);
        _id(id);
      case BsonCodeWithScope(:String code, :BsonDocument scope):
        _field(0x0F, name, 4);
        int start = len;
        len += 4;
        _text(code);
        int index = _index;
        _index = _outside;
        writeDocument(null, scope);
        _index = index;
        _setLength(start);
      case BsonNull() || BsonUndefined() || BsonMinKey() || BsonMaxKey():
        _field(value.type.byte, name, 0);
    }
  }

  /// Opens a document: the next values go in it, until [end].
  void startDocument([String? name]) {
    if (name == null && _index == _outside) {
      ensure(4);
    } else {
      _field(0x03, name, 4);
    }
    _begin(_named);
  }

  /// Opens an array: the next values are its items, with no name, until [end].
  void startArray(String? name) {
    _field(0x04, name, 4);
    _begin(0);
  }

  void _begin(int index) {
    if (_open.length >= 2 * _maxDepth) {
      throw const BsonException('The document has more than $_maxDepth levels');
    }
    _open
      ..add(_start)
      ..add(_index);
    _start = len;
    _index = index;
    len += 4;
  }

  /// Closes the last open document or array.
  void end() {
    if (_open.isEmpty) throw StateError('No document is open');
    ensure(1);
    out[len++] = 0;
    _setLength(_start);
    _index = _open.removeLast();
    _start = _open.removeLast();
  }

  void _setLength(int start) {
    int length = len - start;
    if (length > _longest) throw const BsonException('The document is too big');
    outData.setInt32(start, length, Endian.little);
  }

  @pragma('vm:prefer-inline')
  void _int32(int value) {
    outData.setInt32(len, value, Endian.little);
    len += 4;
  }

  void _writeInt64(int type, String? name, int value) {
    _field(type, name, 8);
    outData.setInt64(len, value, Endian.little);
    len += 8;
  }

  void _id(ObjectId value) {
    outData.setInt64(len, value._high);
    outData.setUint32(len + 8, value._low);
    len += 12;
  }

  /// A text with its length before and a zero after.
  void _text(String value) {
    int start = len;
    ensure(value.length + 5);
    len += 4;
    _utf8(value);
    outData.setInt32(start, len - start - 4, Endian.little);
  }

  /// A text with only a zero after it. The text has none.
  void _zeroText(String value) {
    ensure(value.length + 1);
    _utf8(value);
  }

  /// [value] and a zero. There is room for both when it is ASCII.
  void _utf8(String value) {
    int n = value.length;
    int ascii = asciiInto(value, out, len);
    len += ascii;
    if (ascii < n) {
      ensure((n - ascii) * 3 + 1);
      len = utf8Into(value, ascii, n, out, len);
    }
    out[len++] = 0;
  }
}
