part of 'bson.dart';

/// The id of a document: 12 bytes, that start with the time.
///
/// Ids of one isolate go up, so the newest document has the highest id.
final class ObjectId extends BsonValue implements Comparable<ObjectId> {
  /// A new id, that no other isolate, process or machine makes: the seconds
  /// of now, 5 random bytes of this isolate, and a counter.
  factory ObjectId() {
    int seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _counter = (_counter + 1) & 0xFFFFFF;
    return ObjectId._(
      (seconds & 0xFFFFFFFF) << 32 | _random32,
      _random8 << 24 | _counter,
    );
  }

  const ObjectId._(this._high, this._low) : super._();

  /// The id in [bytes], which must be 12.
  factory ObjectId.fromBytes(Uint8List bytes) {
    if (bytes.length != 12) {
      throw BsonException('An ObjectId has 12 bytes, not ${bytes.length}');
    }
    ByteData data = ByteData.sublistView(bytes);
    return ObjectId._(data.getInt64(0), data.getUint32(8));
  }

  /// The id with the 24 hex digits [hex]. Other text is a [FormatException].
  factory ObjectId.parse(String hex) =>
      tryParse(hex) ??
      (throw const BsonException('An ObjectId is a text of 24 hex digits'));

  /// Like [ObjectId.parse], but null for other text.
  static ObjectId? tryParse(String hex) {
    if (hex.length != 24) return null;
    int high = 0;
    int low = 0;
    for (int i = 0; i < 24; i++) {
      int digit = _hexDigit(hex.codeUnitAt(i));
      if (digit < 0) return null;
      if (i < 16) {
        high = high << 4 | digit;
      } else {
        low = low << 4 | digit;
      }
    }
    return ObjectId._(high, low);
  }

  // static fields: each isolate has its own
  static final Random _source = Random.secure();
  static final int _random32 = _source.nextInt(1 << 32);
  static final int _random8 = _source.nextInt(1 << 8);
  static int _counter = _source.nextInt(1 << 24);

  /// the first 8 bytes, and the last 4
  final int _high;
  final int _low;

  @override
  BsonType get type => BsonType.objectId;

  /// When it was made, in UTC, with no parts of a second.
  DateTime get timestamp =>
      DateTime.fromMillisecondsSinceEpoch((_high >>> 32) * 1000, isUtc: true);

  Uint8List toBytes() {
    Uint8List bytes = Uint8List(12);
    ByteData.sublistView(bytes)
      ..setInt64(0, _high)
      ..setUint32(8, _low);
    return bytes;
  }

  /// The 24 hex digits.
  @override
  String toString() {
    Uint8List text = Uint8List(24);
    for (int i = 0; i < 16; i++) {
      text[i] = _hex.codeUnitAt(_high >>> (60 - 4 * i) & 15);
    }
    for (int i = 0; i < 8; i++) {
      text[16 + i] = _hex.codeUnitAt(_low >>> (28 - 4 * i) & 15);
    }
    return String.fromCharCodes(text);
  }

  String toJson() => toString();

  @override
  bool operator ==(Object other) =>
      other is ObjectId && other._high == _high && other._low == _low;

  @override
  int get hashCode => Object.hash(_high, _low);

  /// The order of the bytes, as in the server.
  @override
  int compareTo(ObjectId other) {
    // the top bit is no sign here
    const int top = -0x8000000000000000;
    int order = (_high ^ top).compareTo(other._high ^ top);
    return order != 0 ? order : _low.compareTo(other._low);
  }
}

const String _hex = '0123456789abcdef';

/// The value of a hex digit, -1 for another character.
int _hexDigit(int c) {
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  int lower = c | 0x20;
  return lower >= 0x61 && lower <= 0x66 ? lower - 0x57 : -1;
}
