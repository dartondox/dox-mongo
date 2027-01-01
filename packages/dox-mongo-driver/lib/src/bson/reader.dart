part of 'bson.dart';

/// The names that [BsonReader.nextField] looks for. Make it one time for a
/// class, in a static field: then a name is compared as bytes, with no text.
final class BsonFields {
  BsonFields(List<String> names)
    : _names = <Uint8List>[
        for (String name in names)
          Uint8List.fromList(<int>[...utf8.encode(name), 0]),
      ];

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
final class BsonReader {
  /// For the document that starts at [start]. It can end before [end].
  BsonReader(Uint8List bytes, {int start = 0, int? end})
    : _bytes = bytes,
      _data = ByteData.sublistView(bytes),
      _at = start,
      _end = RangeError.checkValidRange(start, end, bytes.length) {
    _end = _documentEnd();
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
  int _nameAt = 0;
  int _nameEnd = 0;

  /// The place in [BsonFields] after the last name: documents of a collection
  /// mostly have their fields in the same order.
  int _expected = 0;

  /// The [_end] and the [_expected] of each document around this one.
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
        _nameEnd = at;
        _at = at + 1;
        return;
      }
    }
    _type = 0;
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
    _nameEnd = at + n - 1;
    _at = at + n;
    return true;
  }

  /// The name of this field. An item of an array has its index here.
  String get name => _textOf(_nameAt, _nameEnd);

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
        _take(4 + _length(1));
      case 0x03 || 0x04:
        _take(_length(5));
      case 0x05:
        _take(5 + _length(0));
      case 0x07:
        _take(12);
      case 0x08:
        _take(1);
      case 0x0B:
        _zeroText();
        _zeroText();
      case 0x0C:
        _take(16 + _length(1));
      case 0x0F:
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
    int length = _length(1);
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
            (throw BsonException('The field "$_label" is $value, not an int'));
    }
    throw _wrong('an int');
  }

  /// Also reads an int.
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
        (throw BsonException(
          'The time "$_label" is too far for a DateTime: $millis ms',
        ));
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
    BsonDocument document = _rest();
    end();
    return document;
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
    BsonArray array = BsonArray();
    while (next()) {
      array.values.add(readValue());
    }
    end();
    return array;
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
        String pattern = _zeroText();
        String options = _zeroText();
        _type = 0;
        return BsonRegex(pattern, options);
      case BsonType.dbPointer:
        String namespace = _text();
        return BsonDbPointer(namespace, _id());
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
    if (_outer.length >= 2 * (_maxDepth - 1)) {
      throw const BsonException('The BSON has more than $_maxDepth levels');
    }
    int end = _documentEnd();
    _outer
      ..add(_end)
      ..add(_expected);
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
    _expected = _outer.removeLast();
    _end = _outer.removeLast();
  }

  /// Where the document at [_at] has its last byte, which must be a zero.
  int _documentEnd() {
    int length = _length(5);
    if (length > _end - _at) throw _cutOff();
    int end = _at + length - 1;
    if (_bytes[end] != 0) {
      throw const BsonException('The BSON has a document with a wrong length');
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

  /// A text with its length before, and a zero after that is not in it.
  String _text() {
    int length = _length(1);
    int at = _take(4 + length) + 4;
    int end = at + length - 1;
    if (_bytes[end] != 0) {
      throw BsonException('The text "$_label" has a wrong length');
    }
    return _textOf(at, end);
  }

  /// A text with only a zero after it.
  String _zeroText() {
    int at = _at;
    int end = _bytes.indexOf(0, at);
    if (end < 0 || end >= _end) throw _cutOff();
    _at = end + 1;
    return _textOf(at, end);
  }

  ObjectId _id() {
    int at = _take(12);
    return ObjectId._(_data.getInt64(at), _data.getUint32(at + 8));
  }

  BsonBinary _binary() {
    if (_type != 0x05) throw _wrong('binary');
    int length = _length(0);
    int at = _take(5 + length) + 4;
    int end = at + 1 + length;
    int subtype = _bytes[at++];
    if (subtype == 2) {
      // the old subtype has its length two times
      if (length < 4 || _data.getInt32(at, Endian.little) != length - 4) {
        throw BsonException('The binary "$_label" has a wrong length');
      }
      at += 4;
    }
    return BsonBinary(_bytes.sublist(at, end), subtype: subtype);
  }

  BsonCodeWithScope _codeWithScope() {
    int length = _length(14);
    if (length > _end - _at) throw _cutOff();
    int end = _at + length;
    _at += 4;
    String code = _text();
    _enter();
    if (_end + 1 != end) {
      throw const BsonException('The BSON has code with a wrong length');
    }
    BsonDocument scope = _rest();
    this.end();
    return BsonCodeWithScope(code, scope);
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

  static BsonException _cutOff() =>
      const BsonException('The BSON is cut off, or has a wrong length');
}
