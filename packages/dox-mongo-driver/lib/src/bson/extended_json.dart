part of 'bson.dart';

/// Extended JSON version 2: JSON that keeps the types of BSON.
final class _ExtendedJson {
  const _ExtendedJson(this.canonical);

  final bool canonical;

  String write(BsonValue value) {
    StringBuffer out = StringBuffer();
    _write(out, value, 0);
    return out.toString();
  }

  /// [depth] is the count of documents and arrays around [value].
  void _write(StringBuffer out, BsonValue value, int depth) {
    if (value is BsonDocument || value is BsonArray) _checkDepth(depth);
    switch (value) {
      case BsonDocument():
        out.write('{');
        for (int i = 0; i < value.length; i++) {
          if (i > 0) out.write(',');
          out.write('${jsonEncode(value._names[i])}:');
          _write(out, value._values[i], depth + 1);
        }
        out.write('}');
      case BsonArray():
        out.write('[');
        for (int i = 0; i < value.length; i++) {
          if (i > 0) out.write(',');
          _write(out, value[i], depth + 1);
        }
        out.write(']');
      case BsonCodeWithScope(:String code, :BsonDocument scope):
        out.write('{"\$code":${jsonEncode(code)},"\$scope":');
        _write(out, scope, depth);
        out.write('}');
      case BsonString(:String value):
        out.write(jsonEncode(value));
      case BsonInt32(:int value):
        out.write(canonical ? '{"\$numberInt":"$value"}' : value);
      case BsonInt64(:int value):
        out.write(canonical ? '{"\$numberLong":"$value"}' : value);
      case BsonDouble(:double value):
        out.write(
          canonical || !value.isFinite
              ? '{"\$numberDouble":"$value"}'
              : value.toString(),
        );
      case BsonBool(:bool value):
        out.write(value);
      case BsonNull():
        out.write('null');
      case ObjectId():
        out.write('{"\$oid":"$value"}');
      case BsonDateTime():
        out.write('{"\$date":${_date(value)}}');
      case Decimal128():
        out.write('{"\$numberDecimal":"$value"}');
      case BsonBinary(:Uint8List bytes, :int subtype):
        out.write(
          '{"\$binary":{"base64":"${base64.encode(bytes)}",'
          '"subType":"${subtype.toRadixString(16).padLeft(2, '0')}"}}',
        );
      case BsonTimestamp(:int seconds, :int increment):
        out.write('{"\$timestamp":{"t":$seconds,"i":$increment}}');
      case BsonRegex(:String pattern, :String options):
        out.write(
          '{"\$regularExpression":{"pattern":${jsonEncode(pattern)},'
          '"options":${jsonEncode(options)}}}',
        );
      case BsonCode(:String code):
        out.write('{"\$code":${jsonEncode(code)}}');
      case BsonSymbol(:String value):
        out.write('{"\$symbol":${jsonEncode(value)}}');
      case BsonDbPointer(:String namespace, :ObjectId id):
        out.write(
          '{"\$dbPointer":{"\$ref":${jsonEncode(namespace)},'
          '"\$id":{"\$oid":"$id"}}}',
        );
      case BsonUndefined():
        out.write(r'{"$undefined":true}');
      case BsonMinKey():
        out.write(r'{"$minKey":1}');
      case BsonMaxKey():
        out.write(r'{"$maxKey":1}');
    }
  }

  /// The relaxed form is text, but only from 1970 to 9999.
  String _date(BsonDateTime value) {
    int millis = value.milliseconds;
    if (canonical || millis < 0 || millis >= 253402300800000) {
      return '{"\$numberLong":"$millis"}';
    }
    String text = value.value.toIso8601String();
    return '"${millis % 1000 == 0 ? text.replaceFirst('.000', '') : text}"';
  }

  /// For a document or an array with [depth] of them around it.
  static void _checkDepth(int depth) {
    if (depth >= _maxDepth) {
      throw const BsonException('The document has more than $_maxDepth levels');
    }
  }

  static BsonDocument parse(String text) {
    // jsonDecode throws a FormatException for text that is not JSON
    if (jsonDecode(text) case Map<String, dynamic> json) {
      return _document(json, 0);
    }
    throw const BsonException('The Extended JSON is not an object');
  }

  static BsonDocument _document(Map<String, dynamic> json, int depth) {
    _checkDepth(depth);
    BsonDocument document = BsonDocument();
    for (MapEntry<String, dynamic> field in json.entries) {
      _checkNoZero(field.key, 'a field name');
      // a JSON map has each name one time
      document._add(field.key, _value(field.value, depth + 1));
    }
    return document;
  }

  static BsonValue _value(Object? json, int depth) {
    if (json is List<dynamic>) _checkDepth(depth);
    return switch (json) {
      null => const BsonNull(),
      bool() => BsonBool(json),
      int() => BsonValue.ofInt(json),
      double() => BsonDouble(json),
      String() => BsonString(json),
      List<dynamic>() => BsonArray(<BsonValue>[
        for (Object? item in json) _value(item, depth + 1),
      ]),
      Map<String, dynamic>() => _special(json, depth) ?? _document(json, depth),
      _ => throw const BsonException('The JSON has an unknown value'),
    };
  }

  /// The value of an object like `{"$oid": "..."}`. Null for a plain object.
  /// One with such a key that is not complete, or has more keys, is an error.
  static BsonValue? _special(Map<String, dynamic> json, int depth) {
    for (String key in json.keys) {
      if (!_keys.contains(key)) continue;
      BsonValue? value = json.length == 1
          ? _single(key, json[key])
          : _code(json, depth);
      return value ??
          (throw BsonException('The value of $key in the JSON is not valid'));
    }
    return null;
  }

  static const Set<String> _keys = <String>{
    r'$oid',
    r'$symbol',
    r'$numberInt',
    r'$numberLong',
    r'$numberDouble',
    r'$numberDecimal',
    r'$binary',
    r'$uuid',
    r'$code',
    r'$scope',
    r'$timestamp',
    r'$regularExpression',
    r'$dbPointer',
    r'$date',
    r'$minKey',
    r'$maxKey',
    r'$undefined',
  };

  /// Null when [json] is not valid for [key].
  static BsonValue? _single(String key, Object? json) => switch ((key, json)) {
    (r'$oid', String text) => ObjectId.parse(text),
    (r'$symbol', String text) => BsonSymbol(text),
    (r'$numberInt', String text) => switch (_int(text)) {
      int value => BsonInt32(value),
      null => null,
    },
    (r'$numberLong', String text) => switch (_int(text)) {
      int value => BsonInt64(value),
      null => null,
    },
    (r'$numberDouble', String text) => _double(text),
    (r'$numberDecimal', String text) => Decimal128.parse(text),
    (
      r'$binary',
      {'base64': String data, 'subType': String subtype} &&
          Map<String, dynamic>(length: 2),
    )
        when _subtype.hasMatch(subtype) =>
      BsonBinary(base64.decode(data), subtype: int.parse(subtype, radix: 16)),
    (r'$uuid', String text) => BsonBinary.uuid(text),
    (r'$code', String text) => BsonCode(text),
    (
      r'$timestamp',
      {'t': int seconds, 'i': int increment} && Map<String, dynamic>(length: 2),
    ) =>
      BsonTimestamp(seconds, increment),
    (
      r'$regularExpression',
      {'pattern': String pattern, 'options': String options} &&
          Map<String, dynamic>(length: 2),
    ) =>
      BsonRegex(pattern, options),
    (
      r'$dbPointer',
      {
            r'$ref': String namespace,
            r'$id': {r'$oid': String id} && Map<String, dynamic>(length: 1),
          } &&
          Map<String, dynamic>(length: 2),
    ) =>
      BsonDbPointer(namespace, ObjectId.parse(id)),
    (r'$date', String text) => _time(text),
    (
      r'$date',
      {r'$numberLong': String text} && Map<String, dynamic>(length: 1),
    ) =>
      switch (_int(text)) {
        int millis => BsonDateTime.fromMilliseconds(millis),
        null => null,
      },
    (r'$minKey', 1 && int()) => const BsonMinKey(),
    (r'$maxKey', 1 && int()) => const BsonMaxKey(),
    (r'$undefined', true) => const BsonUndefined(),
    _ => null,
  };

  /// `{"$code": ..., "$scope": {...}}`, the only one with two keys.
  static BsonValue? _code(Map<String, dynamic> json, int depth) =>
      switch (json) {
        {r'$code': String code, r'$scope': Map<String, dynamic> scope}
            when json.length == 2 =>
          BsonCodeWithScope(code, _document(scope, depth)),
        _ => null,
      };

  static final RegExp _subtype = RegExp(r'^[0-9a-fA-F]{1,2}$');
  static final RegExp _whole = RegExp(r'^-?[0-9]+$');
  static final RegExp _number = RegExp(
    r'^-?([0-9]+(\.[0-9]*)?|\.[0-9]+)([eE][+-]?[0-9]+)?$',
  );
  static final RegExp _rfc3339 = RegExp(
    r'^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\.[0-9]+)?'
    r'(Z|[+-][0-9]{2}:?[0-9]{2})$',
  );

  static bool _isNumber(RegExp form, String text) =>
      text.length <= _longestNumber && form.hasMatch(text);

  /// `int.tryParse` alone also takes spaces and hex.
  static int? _int(String text) =>
      _isNumber(_whole, text) ? int.tryParse(text) : null;

  static BsonValue? _double(String text) => switch (text) {
    'NaN' => const BsonDouble(double.nan),
    'Infinity' => const BsonDouble(double.infinity),
    '-Infinity' => const BsonDouble(double.negativeInfinity),
    _ => _isNumber(_number, text) ? BsonDouble(double.parse(text)) : null,
  };

  static BsonValue? _time(String text) {
    if (text.length > _longestNumber) return null;
    String? clock = _rfc3339.firstMatch(text)?[1];
    if (clock == null) return null;
    // DateTime.parse makes the 1st of March of a 30th of February
    if (!DateTime.parse('${clock}Z').toIso8601String().startsWith(clock)) {
      return null;
    }
    return BsonDateTime(DateTime.parse(text));
  }
}
