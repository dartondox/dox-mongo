part of 'bson.dart';

/// A decimal number with 34 digits, for values where a double is not exact,
/// eg. money. It has no arithmetic: take the text to a decimal package.
///
/// It keeps the digits as they came: `2.0` and `2.00` are not equal here.
final class Decimal128 extends BsonValue {
  const Decimal128._(this._high, this._low) : super._();

  /// The number in [text], eg. `-12.50`, `1E+3`, `Infinity` or `NaN`.
  ///
  /// A number that does not fit exactly is a [FormatException], as is other
  /// text.
  factory Decimal128.parse(String text) {
    RegExpMatch? match = text.length > _longestNumber
        ? null
        : _form.firstMatch(text);
    if (match == null) {
      throw const BsonException('The text is not a decimal number');
    }
    int sign = match[1] == '-' ? _signBit : 0;
    String? word = match[2];
    if (word != null) {
      return word.length == 3 && word.toLowerCase() == 'nan'
          ? const Decimal128._(_nan, 0)
          : Decimal128._(sign | _infinity, 0);
    }
    String fraction = match[4] ?? match[5] ?? '';
    String digits = '${match[3] ?? ''}$fraction';
    int exponent = _exponentOf(match[6]) - fraction.length;
    int start = 0;
    while (start < digits.length && digits.codeUnitAt(start) == 0x30) {
      start++;
    }
    int end = digits.length;
    if (start == end) {
      exponent = exponent.clamp(_minExponent, _maxExponent);
      return Decimal128._(sign | (exponent - _minExponent) << 49, 0);
    }
    // zeros at the end can go to the exponent
    while ((end - start > _digits || exponent < _minExponent) &&
        digits.codeUnitAt(end - 1) == 0x30) {
      end--;
      exponent++;
    }
    int zeros = max(0, exponent - _maxExponent);
    if (end - start + zeros > _digits || exponent < _minExponent) {
      throw const BsonException('The number does not fit in a Decimal128');
    }
    BigInt value = BigInt.parse(
      digits.substring(start, end).padRight(end - start + zeros, '0'),
    );
    return Decimal128._(
      sign | (exponent - zeros - _minExponent) << 49 | (value >> 64).toInt(),
      value.toSigned(64).toInt(),
    );
  }

  static const int _digits = 34;
  static const int _minExponent = -6176;
  static const int _maxExponent = 6111;
  static const int _signBit = -0x8000000000000000;
  static const int _infinity = 0x7800000000000000;
  static const int _nan = 0x7C00000000000000;
  static final BigInt _maxValue = BigInt.from(10).pow(_digits) - BigInt.one;

  /// sign, word, digits, fraction, fraction with no digit before, exponent
  static final RegExp _form = RegExp(
    r'^([+-])?(?:(inf|infinity|nan)|(?:([0-9]+)(?:\.([0-9]*))?|\.([0-9]+))'
    r'(?:e([+-]?[0-9]+))?)$',
    caseSensitive: false,
  );

  /// The exponent in [text]. A very long one stays at a number that no count
  /// of digits brings back in the limits.
  static int _exponentOf(String? text) {
    if (text == null) return 0;
    const int limit = 1 << 48;
    return (int.tryParse(text) ?? (text.startsWith('-') ? -limit : limit))
        .clamp(-limit, limit);
  }

  /// the upper and the lower 8 bytes
  final int _high;
  final int _low;

  @override
  BsonType get type => BsonType.decimal128;

  /// The text as the MongoDB spec wants it, eg. `12.50` or `1.5E+10`.
  @override
  String toString() {
    String sign = _high < 0 ? '-' : '';
    int kind = _high >>> 58 & 31;
    if (kind == 31) return 'NaN';
    if (kind == 30) return '${sign}Infinity';
    int exponent;
    BigInt value = BigInt.zero;
    if (kind >= 24) {
      // this form is only for values over the limit: they count as 0
      exponent = _high >>> 47 & 0x3FFF;
    } else {
      exponent = _high >>> 49 & 0x3FFF;
      value =
          BigInt.from(_high & 0x1FFFFFFFFFFFF) << 64 |
          BigInt.from(_low).toUnsigned(64);
      if (value > _maxValue) value = BigInt.zero;
    }
    exponent += _minExponent;
    String digits = value.toString();
    int adjusted = exponent + digits.length - 1;
    if (exponent > 0 || adjusted < -6) {
      String rest = digits.length > 1 ? '.${digits.substring(1)}' : '';
      return '$sign${digits[0]}${rest}E${adjusted < 0 ? '' : '+'}$adjusted';
    }
    if (exponent == 0) return '$sign$digits';
    digits = digits.padLeft(1 - exponent, '0');
    int point = digits.length + exponent;
    return '$sign${digits.substring(0, point)}.${digits.substring(point)}';
  }

  String toJson() => toString();

  @override
  bool operator ==(Object other) =>
      other is Decimal128 && other._high == _high && other._low == _low;

  @override
  int get hashCode => Object.hash(_high, _low);
}
