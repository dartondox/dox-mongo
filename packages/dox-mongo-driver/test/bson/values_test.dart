import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_mongo_driver/bson.dart';
import 'package:test/test.dart';

List<String> _someIds() => <String>[
  for (int i = 0; i < 1000; i++) ObjectId().toString(),
];

void main() {
  group('ObjectId', () {
    test('a new one has the seconds of now', () {
      int before = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      int time = ObjectId().timestamp.millisecondsSinceEpoch ~/ 1000;
      int after = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      expect(time, inInclusiveRange(before, after));
    });

    test('the time has 32 bits with no sign', () {
      DateTime timeOf(String seconds) =>
          ObjectId.parse('${seconds}0000000000000000').timestamp;
      expect(timeOf('00000000'), DateTime.utc(1970));
      expect(timeOf('7FFFFFFF'), DateTime.utc(2038, 1, 19, 3, 14, 7));
      expect(timeOf('80000000'), DateTime.utc(2038, 1, 19, 3, 14, 8));
      expect(timeOf('FFFFFFFF'), DateTime.utc(2106, 2, 7, 6, 28, 15));
    });

    test('the counter goes up by 1, and from FFFFFF to 000000', () {
      int counter(ObjectId id) {
        Uint8List bytes = id.toBytes();
        return bytes[9] << 16 | bytes[10] << 8 | bytes[11];
      }

      int first = counter(ObjectId());
      expect(counter(ObjectId()), (first + 1) & 0xFFFFFF);
      for (int i = counter(ObjectId()); i < 0xFFFFFE; i++) {
        ObjectId();
      }
      expect(counter(ObjectId()), 0xFFFFFF);
      expect(counter(ObjectId()), 0);
    });

    test('isolates do not make the same ids', () async {
      List<List<String>> all = await Future.wait(<Future<List<String>>>[
        for (int i = 0; i < 4; i++) Isolate.run(_someIds),
      ]);
      Set<String> ids = <String>{..._someIds()};
      for (List<String> some in all) {
        ids.addAll(some);
      }
      expect(ids, hasLength(5000));
      // the 5 random bytes are of the isolate
      expect(<String>{
        for (String id in ids) id.substring(8, 18),
      }, hasLength(5));
    });

    test('the text and the bytes', () {
      const String hex = '56e1fc72e0c917e9c4714161';
      ObjectId id = ObjectId.parse(hex);
      expect(id.toString(), hex);
      expect(id.toJson(), hex);
      expect(ObjectId.parse(hex.toUpperCase()), id);
      expect(ObjectId.parse(hex).hashCode, id.hashCode);
      expect(ObjectId.fromBytes(id.toBytes()), id);
      expect(id.toBytes().first, 0x56);
      expect(id.toBytes().last, 0x61);
    });

    test('bad text', () {
      for (String text in <String>[
        '',
        '56e1fc72e0c917e9c471416',
        '56e1fc72e0c917e9c47141611',
        '56e1fc72e0c917e9c471416g',
        '56e1fc72e0c917e9c47141 1',
        '-6e1fc72e0c917e9c4714161',
        '56e1fc72e0c917e9c471416\u0131',
      ]) {
        expect(ObjectId.tryParse(text), isNull, reason: text);
        expect(() => ObjectId.parse(text), throwsFormatException);
      }
      expect(() => ObjectId.fromBytes(Uint8List(11)), throwsFormatException);
    });

    test('the order is the one of the bytes', () {
      List<ObjectId> ids = <ObjectId>[
        ObjectId.parse('000000000000000000000000'),
        ObjectId.parse('000000000000000000000001'),
        ObjectId.parse('0000000000000000ffffffff'),
        ObjectId.parse('7fffffffffffffffffffffff'),
        ObjectId.parse('800000000000000000000000'),
        ObjectId.parse('ffffffffffffffffffffffff'),
      ];
      expect(ids.reversed.toList()..sort(), ids);
    });
  });

  group('Decimal128', () {
    test('a number over the limits', () {
      expect(Decimal128.parse('1E+6144').toString(), '1.${'0' * 33}E+6144');
      for (String text in <String>[
        '1E+6145',
        '1E-6177',
        '1E+99999999999999999999',
        '1E-99999999999999999999',
        '${'1' * 35}E-1',
        'nan0',
        '１',
        '1\n',
      ]) {
        expect(
          () => Decimal128.parse(text),
          throwsFormatException,
          reason: text,
        );
      }
      expect(Decimal128.parse('0E+99999999999999999999').toString(), '0E+6111');
      expect(Decimal128.parse('1${'0' * 40}').toString(), '1.${'0' * 33}E+40');
    });

    test('a very long text', () {
      for (String text in <String>['1', '0', '0.']) {
        expect(
          () => Decimal128.parse(text.padRight(5000000, '0')),
          throwsFormatException,
        );
      }
      // the longest numbers that fit, with all their zeros
      expect(
        Decimal128.parse('1${'0' * 6144}'),
        Decimal128.parse('1E+6144'.replaceFirst('1', '1.${'0' * 33}')),
      );
      expect(Decimal128.parse('0.${'0' * 6175}1'), Decimal128.parse('1E-6176'));
    });

    test('equality is of the digits', () {
      expect(Decimal128.parse('2.0'), Decimal128.parse('2.0'));
      expect(Decimal128.parse('2.0'), isNot(Decimal128.parse('2.00')));
      expect(Decimal128.parse('12.50').toJson(), '12.50');
    });
  });

  group('values', () {
    test('equality', () {
      List<BsonValue> make() => <BsonValue>[
        const BsonDouble(1.5),
        const BsonDouble(double.nan),
        BsonString(String.fromCharCodes(<int>[97])),
        BsonBinary(Uint8List.fromList(<int>[1, 2])),
        BsonBinary(Uint8List.fromList(<int>[1, 2]), subtype: 5),
        const BsonBool(true),
        BsonDateTime(DateTime.utc(2027)),
        const BsonNull(),
        BsonRegex('a', 'i'),
        BsonDbPointer('a', ObjectId.parse('a' * 24)),
        const BsonCode('a'),
        const BsonSymbol('a'),
        BsonInt32(1),
        BsonTimestamp(1, 2),
        const BsonInt64(1),
        const BsonUndefined(),
        const BsonMinKey(),
        const BsonMaxKey(),
      ];
      List<BsonValue> a = make();
      List<BsonValue> b = make();
      for (int i = 0; i < a.length; i++) {
        for (int j = 0; j < b.length; j++) {
          expect(a[i] == b[j], i == j, reason: '${a[i]} and ${b[j]}');
        }
        expect(a[i].hashCode, b[i].hashCode);
      }
    });

    test('a regex with very long options is refused at once', () {
      Stopwatch watch = Stopwatch()..start();
      expect(() => BsonRegex('a', 'i' * (16 << 20)), throwsFormatException);
      expect(watch.elapsedMilliseconds, lessThan(200));
      expect(BsonRegex('a', 'xusmli').options, 'ilmsux');
    });

    test('the options of a regex go by code point', () {
      expect(BsonRegex('a', '\u{1F600}\uFFFDi').options, 'i\uFFFD\u{1F600}');
    });

    test('a value that BSON can not have', () {
      expect(() => BsonInt32(0x80000000), throwsFormatException);
      expect(() => BsonTimestamp(-1, 0), throwsFormatException);
      expect(() => BsonTimestamp(0, 1 << 32), throwsFormatException);
      expect(() => BsonBinary(Uint8List(0), subtype: 256), throwsException);
      expect(() => BsonRegex('a\u0000'), throwsFormatException);
      expect(() => BsonRegex('a', '\u0000i'), throwsFormatException);
    });
  });

  group('BsonDocument', () {
    BsonDocument document = BsonDocument()
      ..setString('string', 'a')
      ..setInt('int', 5)
      ..setInt('long', 1 << 40)
      ..setDouble('whole', 3)
      ..setDouble('half', 0.5)
      ..setDouble('huge', 1e300)
      ..setBool('bool', true)
      ..setNull('null')
      ..setDateTime('time', DateTime.utc(2027))
      ..setObjectId('id', ObjectId.parse('a' * 24))
      ..set('decimal', Decimal128.parse('1.50'))
      ..set('bytes', BsonBinary(Uint8List.fromList(<int>[1])))
      ..setArray('array', BsonArray.ints(<int>[1, 2]))
      ..setDocument(
        'document',
        BsonDocument(<(String, BsonValue)>[('a', BsonInt32(1))]),
      );

    test('typed getters', () {
      expect(document.getString('string'), 'a');
      expect(document.getInt('int'), 5);
      expect(document.getInt('long'), 1 << 40);
      expect(document.getInt('whole'), 3);
      expect(document.getDouble('half'), 0.5);
      expect(document.getDouble('int'), 5.0);
      expect(document.getBool('bool'), isTrue);
      expect(document.getDateTime('time'), DateTime.utc(2027));
      expect(document.getObjectId('id').toString(), 'a' * 24);
      expect(document.getDecimal('decimal').toString(), '1.50');
      expect(document.getBytes('bytes'), <int>[1]);
      expect(document.getArray('array')[1], BsonInt32(2));
      expect(document.getDocument('document').getInt('a'), 1);
    });

    test('a field that is missing, null, or has another type', () {
      expect(document.getStringOrNull('no'), isNull);
      expect(document.getIntOrNull('null'), isNull);
      for (String name in <String>['no', 'null', 'bool']) {
        expect(
          () => document.getInt(name),
          throwsA(
            isA<BsonException>().having(
              (BsonException e) => e.message,
              'message',
              contains('"$name"'),
            ),
          ),
        );
      }
      for (String name in <String>['half', 'huge', 'string']) {
        expect(() => document.getIntOrNull(name), throwsFormatException);
      }
    });

    test('keeps the order, and a new value keeps the place', () {
      BsonDocument document = BsonDocument()
        ..setInt('b', 1)
        ..setInt('a', 2)
        ..setInt('b', 3);
      expect(document.names, <String>['b', 'a']);
      expect(document.getInt('b'), 3);
      expect(document.remove('b'), BsonInt32(3));
      expect(document.remove('b'), isNull);
      expect(document.names, <String>['a']);
      expect(document.contains('a'), isTrue);
      expect(() => document.setInt('a\u0000', 1), throwsFormatException);
    });

    test('bytes with a name two times keep both, and the first one counts', () {
      const String hex = '1700000010666f6f000100000010666f6f000200000000';
      Uint8List bytes = Uint8List.fromList(<int>[
        for (int i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]);
      BsonDocument document = BsonDocument.fromBytes(bytes);
      expect(document.names, <String>['foo', 'foo']);
      expect(document.getInt('foo'), 1);
      expect(document.toBytes(), bytes);
      expect(document.toExtendedJson(), '{"foo":1,"foo":2}');
      // the JSON decoder keeps the last one
      expect(
        BsonDocument.fromExtendedJson('{"foo": 1, "foo": 2}').toExtendedJson(),
        '{"foo":2}',
      );
    });

    test('one that is in itself is an error and not a stack overflow', () {
      BsonDocument document = BsonDocument();
      document.setDocument('a', document);
      expect(document.toBytes, throwsFormatException);
      expect(document.toExtendedJson, throwsFormatException);
    });
  });

  group('Extended JSON', () {
    test('ints get the smallest type', () {
      BsonDocument document = BsonDocument.fromExtendedJson(
        '{"a": 2147483647, "b": 2147483648, "c": 1.0, '
        '"d": 9223372036854775808}',
      );
      expect(document['a'], BsonInt32(0x7FFFFFFF));
      expect(document['b'], const BsonInt64(0x80000000));
      expect(document['c'], const BsonDouble(1));
      expect(document['d'], const BsonDouble(9223372036854775808));
    });

    test('dates', () {
      BsonValue? parse(String text) =>
          BsonDocument.fromExtendedJson('{"a": {"\$date": "$text"}}')['a'];
      expect(
        parse('2012-12-24T12:15:30.501Z'),
        const BsonDateTime.fromMilliseconds(1356351330501),
      );
      expect(
        parse('2012-12-24T13:15:30.501+01:00'),
        const BsonDateTime.fromMilliseconds(1356351330501),
      );
      for (String text in <String>[
        '2012-12-24',
        '2012-12-24T12:15:30',
        '2012-02-30T12:15:30Z',
        '2012-13-01T12:15:30Z',
        'x',
      ]) {
        expect(() => parse(text), throwsFormatException, reason: text);
      }
    });

    test('bad values', () {
      for (String value in <String>[
        r'{"$numberInt": "2147483648"}',
        r'{"$numberInt": "0x10"}',
        r'{"$numberInt": " 1"}',
        r'{"$numberLong": "9223372036854775808"}',
        r'{"$numberDouble": "one"}',
        r'{"$binary": {"base64": "//8", "subType": "00"}}',
        r'{"$binary": {"base64": "//8=", "subType": "100"}}',
        r'{"$timestamp": {"t": -1, "i": 0}}',
        r'{"$scope": {}}',
        r'{"$undefined": false}',
      ]) {
        expect(
          () => BsonDocument.fromExtendedJson('{"a": $value}'),
          throwsFormatException,
          reason: value,
        );
      }
      expect(() => BsonDocument.fromExtendedJson('[1]'), throwsFormatException);
      expect(() => BsonDocument.fromExtendedJson('{'), throwsFormatException);
    });

    test('has the same limit of levels as the bytes, in both directions', () {
      for (BsonValue value in <BsonValue>[
        BsonInt32(1),
        ObjectId(),
        const BsonCode('a'),
        BsonTimestamp(1, 2),
      ]) {
        for (bool lists in <bool>[false, true]) {
          // 249 levels, and the document around them
          BsonValue inner = value;
          for (int i = 0; i < 249; i++) {
            inner = lists
                ? BsonArray(<BsonValue>[inner])
                : (BsonDocument()..set('a', inner));
          }
          BsonDocument most = BsonDocument()..set('a', inner);
          Uint8List bytes = most.toBytes();
          expect(BsonDocument.fromBytes(bytes).toBytes(), bytes);
          for (bool canonical in <bool>[true, false]) {
            String json = most.toExtendedJson(canonical: canonical);
            expect(BsonDocument.fromExtendedJson(json).toBytes(), bytes);
          }
          BsonDocument over = BsonDocument()..set('a', most);
          expect(over.toBytes, throwsFormatException);
          expect(over.toExtendedJson, throwsFormatException);
        }
      }
    });

    test('the scope of code is one level', () {
      BsonDocument document = BsonDocument();
      for (int i = 0; i < 249; i++) {
        document = BsonDocument()..set('a', BsonCodeWithScope('f', document));
      }
      Uint8List bytes = document.toBytes();
      expect(BsonDocument.fromBytes(bytes).toBytes(), bytes);
      expect(
        BsonDocument.fromExtendedJson(document.toExtendedJson()).toBytes(),
        bytes,
      );
      document = BsonDocument()..set('a', BsonCodeWithScope('f', document));
      expect(document.toBytes, throwsFormatException);
      expect(document.toExtendedJson, throwsFormatException);
    });

    test('numbers and dates with millions of digits', () {
      String digits = '1' * 5000000;
      for (String value in <String>[
        '{"\$numberInt": "$digits"}',
        '{"\$numberLong": "$digits"}',
        '{"\$numberDouble": "$digits"}',
        '{"\$numberDecimal": "$digits"}',
        '{"\$date": {"\$numberLong": "$digits"}}',
        '{"\$date": "2027-01-01T00:00:00.${digits}Z"}',
      ]) {
        expect(
          () => BsonDocument.fromExtendedJson('{"a": $value}'),
          throwsFormatException,
          reason: value.substring(0, 20),
        );
      }
    });

    test('long texts that are nearly a number are refused fast', () {
      String digits = '1' * 9990;
      for (String text in <String>[
        '${digits}x',
        '.${digits}x',
        '1.${digits}x',
        '$digits.x',
        '${digits}ex',
        '1e${digits}x',
        '2027-01-01T00:00:00.${digits}x',
      ]) {
        for (String key in <String>[
          'numberInt',
          'numberLong',
          'numberDouble',
          'numberDecimal',
          'date',
          'uuid',
          'oid',
        ]) {
          Stopwatch watch = Stopwatch()..start();
          expect(
            () => BsonDocument.fromExtendedJson('{"a": {"\$$key": "$text"}}'),
            throwsFormatException,
          );
          expect(watch.elapsedMilliseconds, lessThan(500), reason: key);
        }
      }
    });

    test('200 levels are fine, and very many are an error', () {
      String nested(int levels) =>
          '${'{"a":' * (levels - 1)}{}${'}' * (levels - 1)}';
      expect(
        BsonDocument.fromExtendedJson(nested(200)).toExtendedJson(),
        nested(200),
      );
      for (int levels in <int>[251, 100000]) {
        expect(
          () => BsonDocument.fromExtendedJson(nested(levels)),
          throwsFormatException,
        );
      }
      expect(
        () => BsonDocument.fromExtendedJson(
          '{"a":${'[' * 100000}${']' * 100000}}',
        ),
        throwsFormatException,
      );
    });
  });
}
