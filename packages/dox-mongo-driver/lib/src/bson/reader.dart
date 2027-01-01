part of 'bson.dart';

/// The names that [BsonReader.nextField] looks for. Make it one time for a
/// class, in a static field: then a name is compared as bytes, with no text.
final class BsonFields {
  /// A name with a zero byte is an [ArgumentError]: no field can have it.
  BsonFields(List<String> names)
    : _names = <Uint8List>[for (String name in names) _bytesOf(name)];

  static Uint8List _bytesOf(String name) {
    if (name.contains('\u0000')) {
      throw ArgumentError.value(name, 'names', 'Must have no zero byte');
    }
    return Uint8List.fromList(<int>[...utf8.encode(name), 0]);
  }

  /// What [BsonReader.nextField] gives for a name that is not in the list,
  /// and at the end of the document.
  static const int unknown = -1;
  static const int end = -2;

  /// each with its zero byte
  final List<Uint8List> _names;
}

/// Reads BSON from bytes, one field after the other, with no copy and no
/// objects in between.
///
/// ```dart
/// static final BsonFields fields = BsonFields(<String>['title', 'views']);
///
/// while (true) {
///   switch (reader.nextField(fields)) {
///     case 0:
///       title = reader.readString();
///     case 1:
///       views = reader.readInt();
///     case BsonFields.end:
///       return Post(title, views);
///   }
/// }
/// ```
///
/// It starts in the document. A value that you do not read is skipped by the
/// next [next]. Bad data is a [BsonException], and so is a value of another
/// type: the text has the name of the field.
///
/// You can go on after an error in a value (a wrong type, text that is not
/// UTF-8, an error in a document that [readValue] reads): [next] goes to the
/// field after it. After a wrong length or an unknown type nobody knows where
/// the next field is: then [next] throws the same error each time. (A wrong
/// length that ends at a zero byte by chance looks like a right one.)
final class BsonReader {
  /// For the document that starts at [start]. It can end before [end].
  BsonReader(Uint8List bytes, {int start = 0, int? end})
    : _bytes = bytes,
      _data = ByteData.sublistView(bytes),
      _at = start,
      _end = RangeError.checkValidRange(start, end, bytes.length) {
    // no name yet: the zero at the end is the empty text
    _nameAt = _end = _documentEnd();
    _at += 4;
  }

  final Uint8List _bytes;
  final ByteData _data;

  /// Where the next byte is, and where the zero at the end of this document
  /// is. [_at] is never after [_end].
  int _at;
  int _end;

  /// The type of the field that was not read yet. 0: there is none.
  int _type = 0;

  /// Where the name of this field starts. It ends with a zero.
  int _nameAt = 0;

  /// The place in [BsonFields] after the last name: documents of a collection
  /// mostly have their fields in the same order.
  int _expected = 0;

  /// The [_end], the [_expected] and the [_nameAt] of each document around
  /// this one.
  final List<int> _outer = <int>[];

  /// Goes to the next field of this document, or the next item of this array.
  /// False at its end.
  bool next() {
    if (!_nextType()) return false;
    _scanName();
    return true;
  }

  /// Like [next], and gives the place of the name in [fields],
  /// [BsonFields.unknown] or [BsonFields.end].
  int nextField(BsonFields fields) {
    if (!_nextType()) return BsonFields.end;
    List<Uint8List> names = fields._names;
    int count = names.length;
    int index = _expected;
    for (int i = 0; i < count; i++, index++) {
      if (index >= count) index = 0;
      if (_isName(names[index])) {
        _expected = index + 1;
        return index;
      }
    }
    _scanName();
    return BsonFields.unknown;
  }

  /// Reads the type of the next field. Then [_at] is at its name.
  @pragma('vm:prefer-inline')
  bool _nextType() {
    if (_type != 0) skip();
    int at = _at;
    if (at == _end) return false;
    int type = _bytes[at];
    if (type == 0 || type > 0x13 && type != 0x7F && type != 0xFF) {
      throw BsonException('The BSON has the unknown type $type');
    }
    _type = type;
    _nameAt = _at = at + 1;
    return true;
  }

  void _scanName() {
    Uint8List bytes = _bytes;
    int end = _end;
    for (int at = _at; at < end; at++) {
      if (bytes[at] == 0) {
        _at = at + 1;
        return;
      }
    }
    // back to its type: the next call ends here again
    _type = 0;
    _at--;
    throw const BsonException('The BSON ends in the name of a field');
  }

  @pragma('vm:prefer-inline')
  bool _isName(Uint8List name) {
    int n = name.length;
    int at = _at;
    if (n > _end - at) return false;
    Uint8List bytes = _bytes;
    for (int i = 0; i < n; i++) {
      if (bytes[at + i] != name[i]) return false;
    }
    _at = at + n;
    return true;
  }

  /// The name of this field, also after its value was read or after [end].
  /// Empty before the first [next]. An item of an array has its index here.
  String get name => _textOf(_nameAt, _nameEnd);

  /// There is always a zero: at the end of the document.
  int get _nameEnd {
    Uint8List bytes = _bytes;
    int at = _nameAt;
    while (bytes[at] != 0) {
      at++;
    }
    return at;
  }

  /// The name for the text of an error, also when it is bad.
  String get _label =>
      sdk.utf8.decode(_bytes.sublist(_nameAt, _nameEnd), allowMalformed: true);

  /// The type of this field. Only before its value is read.
  BsonType get type {
    if (_type == 0) throw StateError('There is no value to read');
    return BsonType._of(_type);
  }

  /// This field is null (or the old type undefined). There is nothing to read
  /// then.
  bool get isNull => _type == 0x0A || _type == 0x06;

  /// Goes over the value.
  void skip() {
    switch (_type) {
      case 0x01 || 0x09 || 0x11 || 0x12:
        _take(8);
      case 0x02 || 0x0D || 0x0E:
        _take(_textLength() + 4);
      case 0x03 || 0x04:
        _at = _documentEnd() + 1;
      case 0x05:
        _take(5 + _binaryLength());
      case 0x07:
        _take(12);
      case 0x08:
        _take(1);
      case 0x0B:
        _at = _afterZero(_afterZero(_at));
      case 0x0C:
        _take(16 + _textLength());
      case 0x0F:
        _scopeStart();
        _take(_length(14));
      case 0x10:
        _take(4);
      case 0x13:
        _take(16);
    }
    _type = 0;
  }

  String readString() {
    if (_type != 0x02) throw _wrong('a string');
    return _text();
  }

  /// Like [readString], but a character that is not valid becomes U+FFFD. For
  /// the text of an error: the server can cut it in the middle of a character,
  /// and that must not hide the error.
  String readBrokenString() {
    if (_type != 0x02) throw _wrong('a string');
    int length = _textLength();
    int at = _take(4 + length) + 4;
    return sdk.utf8.decode(
      Uint8List.sublistView(_bytes, at, at + length - 1),
      allowMalformed: true,
    );
  }

  /// Also reads a double with no fraction: the server makes doubles of ints in
  /// some sums.
  int readInt() {
    switch (_type) {
      case 0x10:
        return _data.getInt32(_take(4), Endian.little);
      case 0x12:
        return _data.getInt64(_take(8), Endian.little);
      case 0x01:
        double value = _data.getFloat64(_take(8), Endian.little);
        return _wholeOf(value) ??
            (throw BsonException(
              'The field "$_label" is a double that is not an int',
            ));
    }
    throw _wrong('an int');
  }

  /// Also reads an int. One over 2^53 becomes the nearest double.
  double readDouble() {
    if (_type == 0x01) return _data.getFloat64(_take(8), Endian.little);
    if (_type == 0x10 || _type == 0x12) return readInt().toDouble();
    throw _wrong('a double');
  }

  bool readBool() {
    if (_type != 0x08) throw _wrong('a bool');
    int value = _bytes[_take(1)];
    if (value > 1) {
      throw BsonException('The bool "$_label" has the byte $value');
    }
    return value == 1;
  }

  /// In UTC.
  DateTime readDateTime() {
    if (_type != 0x09) throw _wrong('a DateTime');
    int millis = _data.getInt64(_take(8), Endian.little);
    return _timeOf(millis) ??
        (throw BsonException('The time "$_label" is too far for a DateTime'));
  }

  ObjectId readObjectId() {
    if (_type != 0x07) throw _wrong('an ObjectId');
    return _id();
  }

  /// A copy of the bytes, so the message of the server can be freed. For the
  /// subtype, use [readValue].
  Uint8List readBinary() => _binary().bytes;

  Decimal128 readDecimal() {
    if (_type != 0x13) throw _wrong('a Decimal128');
    int at = _take(16);
    return Decimal128._(
      _data.getInt64(at + 8, Endian.little),
      _data.getInt64(at, Endian.little),
    );
  }

  BsonTimestamp readTimestamp() {
    if (_type != 0x11) throw _wrong('a timestamp');
    int at = _take(8);
    return BsonTimestamp(
      _data.getUint32(at + 4, Endian.little),
      _data.getUint32(at, Endian.little),
    );
  }

  /// This document with all its values.
  BsonDocument readDocument() {
    startDocument();
    try {
      return _rest();
    } finally {
      end();
    }
  }

  /// The fields that are left in this document.
  BsonDocument _rest() {
    BsonDocument document = BsonDocument();
    while (next()) {
      document._add(name, readValue());
    }
    return document;
  }

  BsonArray readArray() {
    startArray();
    try {
      BsonArray array = BsonArray();
      while (next()) {
        array.values.add(readValue());
      }
      return array;
    } finally {
      end();
    }
  }

  /// The value, whatever its type is.
  BsonValue readValue() {
    switch (type) {
      case BsonType.double:
        return BsonDouble(readDouble());
      case BsonType.string:
        return BsonString(_text());
      case BsonType.document:
        return readDocument();
      case BsonType.array:
        return readArray();
      case BsonType.binary:
        return _binary();
      case BsonType.undefined:
        _type = 0;
        return const BsonUndefined();
      case BsonType.objectId:
        return _id();
      case BsonType.bool:
        return BsonBool(readBool());
      case BsonType.dateTime:
        return BsonDateTime.fromMilliseconds(
          _data.getInt64(_take(8), Endian.little),
        );
      case BsonType.nullValue:
        _type = 0;
        return const BsonNull();
      case BsonType.regex:
        int start = _at;
        // over all of it first: an error in a text leaves the reader after it
        skip();
        int middle = _afterZero(start);
        return BsonRegex(_textOf(start, middle - 1), _textOf(middle, _at - 1));
      case BsonType.dbPointer:
        int length = _textLength();
        int start = _take(16 + length) + 4;
        return BsonDbPointer(
          _textOf(start, start + length - 1),
          _idAt(start + length),
        );
      case BsonType.code:
        return BsonCode(_text());
      case BsonType.symbol:
        return BsonSymbol(_text());
      case BsonType.codeWithScope:
        return _codeWithScope();
      case BsonType.int32:
        return BsonInt32(readInt());
      case BsonType.timestamp:
        return readTimestamp();
      case BsonType.int64:
        return BsonInt64(readInt());
      case BsonType.decimal128:
        return readDecimal();
      case BsonType.minKey:
        _type = 0;
        return const BsonMinKey();
      case BsonType.maxKey:
        _type = 0;
        return const BsonMaxKey();
    }
  }

  /// Goes into this document: [next] gives its fields, until [end].
  void startDocument() {
    if (_type != 0x03) throw _wrong('a document');
    _enter();
  }

  /// Goes into this array: [next] gives its items, until [end].
  void startArray() {
    if (_type != 0x04) throw _wrong('an array');
    _enter();
  }

  void _enter() {
    if (_outer.length >= 3 * (_maxDepth - 1)) {
      throw const BsonException('The BSON has more than $_maxDepth levels');
    }
    int end = _documentEnd();
    _outer
      ..add(_end)
      ..add(_expected)
      ..add(_nameAt);
    _end = end;
    _expected = 0;
    _at += 4;
    _type = 0;
  }

  /// Goes out of this document or array, and over what is left in it.
  void end() {
    if (_outer.isEmpty) throw StateError('This is the outer document');
    _at = _end + 1;
    _type = 0;
    _nameAt = _outer.removeLast();
    _expected = _outer.removeLast();
    _end = _outer.removeLast();
  }

  /// Where the document at [_at] has its last byte, which must be a zero.
  int _documentEnd() {
    int length = _length(5);
    if (length > _end - _at) throw _cutOff();
    int end = _at + length - 1;
    if (_bytes[end] != 0) {
      // the outer document has no name
      throw _type == 0
          ? const BsonException('The document has a wrong length')
          : _wrongLength();
    }
    return end;
  }

  /// The length at [_at]: [least] or more. The caller checks that so many
  /// bytes are there.
  @pragma('vm:prefer-inline')
  int _length(int least) {
    if (_end - _at < 4) throw _cutOff();
    int length = _data.getInt32(_at, Endian.little);
    if (length < least) throw BsonException('The BSON has the length $length');
    return length;
  }

  /// Goes over [count] bytes, and gives where they start. The value is read
  /// then.
  @pragma('vm:prefer-inline')
  int _take(int count) {
    int at = _at;
    if (count > _end - at) throw _cutOff();
    _at = at + count;
    _type = 0;
    return at;
  }

  /// The length of the text at [_at], with its zero. All is checked before the
  /// reader moves, so that a wrong length stays an error.
  @pragma('vm:prefer-inline')
  int _textLength() {
    int length = _length(1);
    int last = _at + 3 + length;
    if (last >= _end) throw _cutOff();
    if (_bytes[last] != 0) throw _wrongLength();
    return length;
  }

  /// A text with its length before, and a zero after that is not in it.
  String _text() {
    int length = _textLength();
    int at = _take(4 + length) + 4;
    return _textOf(at, at + length - 1);
  }

  /// The place after the next zero from [at] on.
  int _afterZero(int at) {
    int zero = _bytes.indexOf(0, at);
    if (zero < 0 || zero >= _end) throw _cutOff();
    return zero + 1;
  }

  ObjectId _id() => _idAt(_take(12));

  ObjectId _idAt(int at) =>
      ObjectId._(_data.getInt64(at), _data.getUint32(at + 8));

  /// The length of the binary at [_at]. The old subtype 2 has its length two
  /// times.
  int _binaryLength() {
    int length = _length(0);
    if (5 + length > _end - _at) throw _cutOff();
    if (_bytes[_at + 4] == 2 &&
        (length < 4 || _data.getInt32(_at + 5, Endian.little) != length - 4)) {
      throw _wrongLength();
    }
    return length;
  }

  BsonBinary _binary() {
    if (_type != 0x05) throw _wrong('binary');
    int length = _binaryLength();
    int at = _take(5 + length) + 5;
    int subtype = _bytes[at - 1];
    return BsonBinary(
      _bytes.sublist(subtype == 2 ? at + 4 : at, at + length),
      subtype: subtype,
    );
  }

  /// Where the scope of the code at [_at] starts. Its three lengths must fit to
  /// each other.
  int _scopeStart() {
    int at = _at;
    int length = _length(14);
    if (length > _end - at) throw _cutOff();
    // the lengths of the value and the text, and the smallest scope: 13 bytes
    int text = _data.getInt32(at + 4, Endian.little);
    if (text < 1 || text > length - 13) throw _wrongLength();
    int scope = at + 8 + text;
    if (_bytes[scope - 1] != 0 ||
        _data.getInt32(scope, Endian.little) != length - 8 - text ||
        _bytes[at + length - 1] != 0) {
      throw _wrongLength();
    }
    return scope;
  }

  BsonCodeWithScope _codeWithScope() {
    int scope = _scopeStart();
    int start = _take(_length(14));
    int after = _at;
    try {
      String code = _textOf(start + 8, scope - 1);
      _at = scope;
      _enter();
      try {
        return BsonCodeWithScope(code, _rest());
      } finally {
        end();
      }
    } finally {
      // an error leaves the reader after the value
      _at = after;
      _type = 0;
    }
  }

  /// From this length, dox_convert is faster with UTF-8 than the SDK, and then
  /// also with ASCII than the loop in [_textOf].
  static const int _longText = 64;
  static const int _longAscii = 512;

  /// The UTF-8 text from [at] to [end].
  String _textOf(int at, int end) {
    if (end - at >= _longAscii) return _utf8(at, end);
    int i = at;
    for (int last = end - 8; i <= last; i += 8) {
      if (_data.getUint64(i, Endian.little) & 0x8080808080808080 != 0) {
        return _utf8(at, end);
      }
    }
    for (; i < end; i++) {
      if (_bytes[i] >= 0x80) return _utf8(at, end);
    }
    return String.fromCharCodes(_bytes, at, end);
  }

  String _utf8(int at, int end) {
    String text;
    try {
      // for a short text, a view costs more than dox_convert gains
      text = end - at < _longText
          ? sdk.utf8.decoder.convert(_bytes, at, end)
          : utf8.decode(Uint8List.sublistView(_bytes, at, end));
    } on FormatException {
      throw BsonException('The field "$_label" has text that is not UTF-8');
    }
    // the decoder leaves out the mark U+FEFF at the start: it is text here
    bool mark =
        end - at >= 3 &&
        _bytes[at] == 0xEF &&
        _bytes[at + 1] == 0xBB &&
        _bytes[at + 2] == 0xBF;
    return mark ? '\uFEFF$text' : text;
  }

  BsonException _wrong(String want) => _wrongType(_label, type, want);

  BsonException _wrongLength() =>
      BsonException('The field "$_label" has a wrong length');

  static BsonException _cutOff() =>
      const BsonException('The BSON is cut off, or has a wrong length');
}

/// For the driver: a value as the bytes that it has, with no objects.
abstract final class BsonRaw {
  /// Goes over the document of this field. Gives where it starts in the bytes
  /// of [reader]. Its length is checked, and nothing else.
  static int skipDocument(BsonReader reader) {
    if (reader._type != 0x03) throw reader._wrong('a document');
    int at = reader._at;
    reader.skip();
    return at;
  }

  static Uint8List bytesOf(BsonReader reader) => reader._bytes;
  static ByteData dataOf(BsonReader reader) => reader._data;
}
