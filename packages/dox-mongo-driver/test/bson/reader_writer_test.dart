import 'dart:typed_data';

import 'package:dox_mongo_driver/bson.dart';
import 'package:test/test.dart';

/// A document with every type, and with documents in it.
BsonDocument _big() => BsonDocument(<(String, BsonValue)>[
  ('double', const BsonDouble(1.5)),
  ('string', const BsonString('héllo')),
  ('binary', BsonBinary(Uint8List.fromList(<int>[1, 2, 3]))),
  ('old binary', BsonBinary(Uint8List.fromList(<int>[1, 2, 3]), subtype: 2)),
  ('undefined', const BsonUndefined()),
  ('id', ObjectId.parse('56e1fc72e0c917e9c4714161')),
  ('bool', const BsonBool(true)),
  ('time', BsonDateTime(DateTime.utc(2027))),
  ('null', const BsonNull()),
  ('regex', BsonRegex('a.*', 'im')),
  ('pointer', BsonDbPointer('db.c', ObjectId.parse('a' * 24))),
  ('code', const BsonCode('f()')),
  ('symbol', const BsonSymbol('s')),
  (
    'scope',
    BsonCodeWithScope(
      'g()',
      BsonDocument(<(String, BsonValue)>[('x', BsonInt32(1))]),
    ),
  ),
  ('int', BsonInt32(-5)),
  ('timestamp', BsonTimestamp(4000000000, 4000000001)),
  ('long', const BsonInt64(1 << 40)),
  ('decimal', Decimal128.parse('12.50')),
  ('min', const BsonMinKey()),
  ('max', const BsonMaxKey()),
  (
    'nested',
    BsonDocument(<(String, BsonValue)>[
      (
        'list',
        BsonArray(<BsonValue>[
          const BsonString('a'),
          BsonArray.ints(<int>[1, 2]),
          BsonDocument(),
        ]),
      ),
    ]),
  ),
]);

/// A document with one field `a`.
BsonReader _one(BsonValue value) {
  BsonReader reader = BsonReader(
    BsonDocument(<(String, BsonValue)>[('a', value)]).toBytes(),
  );
  expect(reader.next(), isTrue);
  return reader;
}

Matcher _error(String text) => throwsA(
  isA<BsonException>().having(
    (BsonException e) => e.message,
    'message',
    contains(text),
  ),
);

/// Reads all of [bytes] in two ways. Only a [BsonException] can come.
/// True when both gave no error.
bool _readAll(Uint8List bytes) {
  bool good = true;
  try {
    BsonDocument.fromBytes(bytes);
  } on BsonException {
    good = false;
  }
  try {
    BsonReader reader = BsonReader(bytes);
    while (reader.next()) {}
  } on BsonException {
    good = false;
  }
  return good;
}

/// The fields that [bytes] has for a reader that skips each value, or that
/// tries to [read] it and goes on after an error. Then the error, if [next]
/// gives one: it must be the same one each time.
List<String> _trace(Uint8List bytes, {required bool read}) {
  List<String> trace = <String>[];
  BsonReader reader;
  try {
    reader = BsonReader(bytes);
  } on BsonException catch (error) {
    return <String>[error.message];
  }
  while (true) {
    try {
      if (!reader.next()) return trace;
    } on BsonException catch (error) {
      trace.add(error.message);
      for (int i = 0; i < 2; i++) {
        expect(reader.next, _error(error.message));
      }
      return trace;
    }
    String name;
    try {
      name = reader.name;
    } on BsonException {
      name = 'not UTF-8';
    }
    trace.add('${reader.type.name} $name');
    if (!read) continue;
    try {
      reader.readValue();
    } on BsonException {
      // the next round shows where the reader is
    }
  }
}

void main() {
  group('BsonWriter', () {
    test('can start with no room', () {
      BsonWriter writer = BsonWriter(0)..writeDocument(null, _big());
      expect(writer.toBytes(), _big().toBytes());
    });

    test('a subtype must fit in its byte', () {
      for (int subtype in <int>[-1, 256, 300]) {
        BsonWriter writer = BsonWriter()..startDocument();
        expect(
          () => writer.writeBinary('a', Uint8List(1), subtype: subtype),
          _error('$subtype'),
        );
        writer.end();
        expect(writer.toBytes(), BsonDocument().toBytes());
      }
    });

    test('writes the same bytes as a document, with no document', () {
      BsonWriter writer = BsonWriter(1);
      // the header of a message comes before
      writer.bytes(<int>[1, 2, 3]);
      writer.startDocument();
      writer.writeString('s', 'é\u{1F600}');
      writer.writeInt('i', 1);
      writer.writeDouble('d', 2);
      writer.writeBool('b', false);
      writer.writeNull('n');
      writer.writeDateTime('t', DateTime.utc(2027));
      writer.writeObjectId('o', ObjectId.parse('a' * 24));
      writer.writeBinary('x', Uint8List(3), subtype: 5);
      writer.writeDecimal('m', Decimal128.parse('1'));
      writer.writeTimestamp('z', BsonTimestamp(1, 2));
      writer.startArray('ä');
      for (int i = 0; i < 1001; i++) {
        writer.writeInt(null, i);
      }
      writer.startDocument();
      writer.end();
      writer.startArray(null);
      writer.end();
      writer.end();
      writer.writeInt('last', 1);
      writer.end();

      Uint8List bytes = writer.toBytes();
      expect(bytes.sublist(0, 3), <int>[1, 2, 3]);
      BsonDocument want = BsonDocument()
        ..setString('s', 'é\u{1F600}')
        ..setInt('i', 1)
        ..setDouble('d', 2)
        ..setBool('b', false)
        ..setNull('n')
        ..setDateTime('t', DateTime.utc(2027))
        ..setObjectId('o', ObjectId.parse('a' * 24))
        ..set('x', BsonBinary(Uint8List(3), subtype: 5))
        ..set('m', Decimal128.parse('1'))
        ..set('z', BsonTimestamp(1, 2))
        ..setArray(
          'ä',
          BsonArray.ints(<int>[for (int i = 0; i < 1001; i++) i])
            ..add(BsonDocument())
            ..add(BsonArray()),
        )
        ..setInt('last', 1);
      expect(bytes.sublist(3), want.toBytes());

      BsonReader reader = BsonReader(bytes, start: 3);
      expect(reader.nextField(BsonFields(<String>['ä'])), BsonFields.unknown);
      int field = BsonFields.unknown;
      BsonFields fields = BsonFields(<String>['ä']);
      while (field == BsonFields.unknown) {
        field = reader.nextField(fields);
      }
      reader.startArray();
      for (int i = 0; i < 1001; i++) {
        expect(reader.next(), isTrue);
        expect(reader.name, '$i');
        expect(reader.readInt(), i);
      }
    });

    test('works again after clear, also after an error', () {
      BsonWriter writer = BsonWriter();
      writer.startDocument();
      expect(() => writer.writeInt('a\u0000b', 1), throwsFormatException);
      expect(() => writer.writeInt('é\u0000b', 1), throwsFormatException);
      writer.clear();
      writer.writeDocument(null, BsonDocument()..setInt('a', 1));
      expect(writer.toBytes(), (BsonDocument()..setInt('a', 1)).toBytes());
    });

    test('a name is for a document only', () {
      BsonWriter writer = BsonWriter();
      expect(() => writer.writeInt('a', 1), throwsStateError);
      expect(() => writer.writeInt(null, 1), throwsStateError);
      expect(writer.end, throwsStateError);
      writer.startDocument();
      expect(() => writer.writeInt(null, 1), throwsStateError);
      writer.startArray('a');
      expect(() => writer.writeInt('a', 1), throwsStateError);
    });

    test('ints around the limits of int32 and int64', () {
      for ((int, BsonType) spec in <(int, BsonType)>[
        (0, BsonType.int32),
        (0x7FFFFFFF, BsonType.int32),
        (0x80000000, BsonType.int64),
        (-0x80000000, BsonType.int32),
        (-0x80000001, BsonType.int64),
        (0x7FFFFFFFFFFFFFFF, BsonType.int64),
        (-0x8000000000000000, BsonType.int64),
      ]) {
        BsonWriter writer = BsonWriter()
          ..startDocument()
          ..writeInt('a', spec.$1)
          ..end();
        BsonReader reader = BsonReader(writer.toBytes())..next();
        expect(reader.type, spec.$2, reason: '${spec.$1}');
        expect(reader.readInt(), spec.$1);
      }
    });

    test('times go down to the millisecond, also before 1970', () {
      DateTime trip(DateTime time) => _one(BsonDateTime(time)).readDateTime();
      DateTime at(int micros) =>
          DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
      expect(trip(at(1999)), at(1000));
      expect(trip(at(-1)), at(-1000));
      expect(trip(at(-1000)), at(-1000));
      expect(trip(at(-1001)), at(-2000));
      DateTime local = DateTime(2027, 1, 1, 12);
      expect(trip(local).isUtc, isTrue);
      expect(trip(local).isAtSameMomentAs(local), isTrue);
      for (int limit in <int>[8640000000000000, -8640000000000000]) {
        DateTime time = DateTime.fromMillisecondsSinceEpoch(limit, isUtc: true);
        expect(trip(time), time);
        BsonDateTime over = BsonDateTime.fromMilliseconds(limit + limit.sign);
        expect(() => _one(over).readDateTime(), _error('"a"'));
        // the value keeps it
        expect(_one(over).readValue(), over);
        expect(() => over.value, throwsFormatException);
      }
    });
  });

  group('BsonReader', () {
    test('a double reads as an int only when it is one', () {
      expect(_one(const BsonDouble(3)).readInt(), 3);
      expect(_one(const BsonDouble(-9223372036854775808)).readInt(), -1 << 63);
      expect(_one(BsonInt32(3)).readDouble(), 3.0);
      expect(_one(const BsonInt64(1 << 40)).readDouble(), 1099511627776.0);
      for (double value in <double>[
        3.5,
        9223372036854775808,
        double.nan,
        double.infinity,
      ]) {
        expect(() => _one(BsonDouble(value)).readInt(), _error('"a"'));
      }
    });

    test('an int reads as the nearest double, over 2^53 not exactly', () {
      const int big = (1 << 53) + 1;
      expect(_one(const BsonInt64(big)).readDouble(), 9007199254740992.0);
      expect(
        (BsonDocument()..setInt('a', big)).getDouble('a'),
        9007199254740992.0,
      );
    });

    test('the name is the one of the field after a nested value too', () {
      BsonDocument inner = BsonDocument()..setInt('inner', 1);
      BsonReader reader = BsonReader(
        (BsonDocument()
              ..setDocument('a', inner)
              ..setArray('b', BsonArray(<BsonValue>[inner]))
              ..set('c', BsonCodeWithScope('f()', inner))
              ..setDocument('d', inner))
            .toBytes(),
      );
      expect(reader.name, '');
      reader.next();
      reader.readDocument();
      expect(reader.name, 'a');
      reader.next();
      reader.readArray();
      expect(reader.name, 'b');
      reader.next();
      reader.readValue();
      expect(reader.name, 'c');
      reader.nextField(BsonFields(<String>['d']));
      reader.startDocument();
      expect(reader.name, 'd');
      reader.next();
      expect(reader.name, 'inner');
      reader.end();
      expect(reader.name, 'd');
    });

    test('a wrong type is an error with the name', () {
      BsonValue text = const BsonString('1');
      expect(() => _one(text).readInt(), _error('"a" is not an int'));
      expect(() => _one(text).readDouble(), _error('its type is string'));
      expect(() => _one(text).readBool(), _error('"a"'));
      expect(() => _one(text).readDateTime(), _error('"a"'));
      expect(() => _one(text).readObjectId(), _error('"a"'));
      expect(() => _one(text).readBinary(), _error('"a"'));
      expect(() => _one(text).readDecimal(), _error('"a"'));
      expect(() => _one(text).readTimestamp(), _error('"a"'));
      expect(() => _one(text).readDocument(), _error('"a"'));
      expect(() => _one(text).readArray(), _error('"a"'));
      expect(() => _one(BsonInt32(1)).readString(), _error('"a"'));
    });

    test('a value can be read one time', () {
      BsonReader reader = _one(BsonInt32(1))..readInt();
      expect(reader.readInt, throwsStateError);
      expect(reader.next(), isFalse);
      expect(reader.next(), isFalse);
    });

    test('finds names in any order, and skips the others', () {
      BsonFields fields = BsonFields(<String>['a', 'ab', 'b', 'é']);
      BsonDocument document = BsonDocument();
      for (String name in <String>['é', 'x', 'ab', 'a', 'abc', 'b', '']) {
        document.setDocument(name, BsonDocument()..setInt('a', 1));
      }
      BsonReader reader = BsonReader(document.toBytes());
      List<int> found = <int>[
        for (int i = 0; i < 8; i++) reader.nextField(fields),
      ];
      expect(found, <int>[3, -1, 1, 0, -1, 2, -1, BsonFields.end]);
    });

    test('goes into documents and out again before their end', () {
      BsonReader reader = BsonReader(_big().toBytes());
      BsonFields fields = BsonFields(<String>['scope', 'nested']);
      while (reader.nextField(fields) != 1) {}
      reader.startDocument();
      reader.next();
      expect(reader.name, 'list');
      reader.startArray();
      reader.next();
      expect(reader.readString(), 'a');
      reader.end();
      expect(reader.next(), isFalse);
      reader.end();
      expect(reader.nextField(fields), BsonFields.end);
      expect(reader.end, throwsStateError);
    });

    test('strings of all lengths and kinds', () {
      for (String char in <String>['a', 'é', '☆', '\u{1F600}', '\u0000']) {
        for (int length in <int>[0, 1, 7, 8, 9, 15, 16, 63, 64, 65, 600]) {
          for (String text in <String>[
            char * length,
            '${'x' * length}$char',
            '$char${'x' * length}',
            // the mark at the start is a part of the text
            '\uFEFF${char * length}',
          ]) {
            expect(_one(BsonString(text)).readString(), text);
          }
        }
      }
    });

    test('bytes do not change with the message', () {
      Uint8List bytes = BsonDocument(<(String, BsonValue)>[
        ('a', BsonBinary(Uint8List.fromList(<int>[1, 2]))),
      ]).toBytes();
      Uint8List value = (BsonReader(bytes)..next()).readBinary();
      bytes.fillRange(0, bytes.length, 0);
      expect(value, <int>[1, 2]);
    });
  });

  group('bad data', () {
    test('a document that is cut off at every byte', () {
      Uint8List bytes = _big().toBytes();
      expect(_readAll(bytes), isTrue);
      for (int end = 0; end < bytes.length; end++) {
        Uint8List cut = bytes.sublist(0, end);
        expect(_readAll(cut), isFalse, reason: '$end');
        // also when the length of the document fits again
        if (end < 5) continue;
        cut[end - 1] = 0;
        ByteData.sublistView(cut).setInt32(0, end, Endian.little);
        _readAll(cut);
      }
    });

    test('a length that lies, at every place', () {
      Uint8List bytes = _big().toBytes();
      for (int at = 0; at + 4 <= bytes.length; at++) {
        for (int length in <int>[
          -0x80000000,
          -1,
          0,
          1,
          4,
          5,
          0x7FFFFFF0,
          0x7FFFFFFF,
        ]) {
          Uint8List bad = Uint8List.fromList(bytes);
          ByteData.sublistView(bad).setInt32(at, length, Endian.little);
          _readAll(bad);
        }
      }
    });

    test('a length can not reach out of its document', () {
      // the text in the inner document ends in the outer one
      BsonDocument document = BsonDocument()
        ..setDocument('a', BsonDocument()..setString('b', 'x'))
        ..setString('c', 'yyyy');
      Uint8List bytes = document.toBytes();
      int at = bytes.indexOf(0x78) - 4;
      bytes[at] = 6;
      expect(() => BsonDocument.fromBytes(bytes), throwsFormatException);
    });

    test('a name that is cut off is the same error each time', () {
      Uint8List bytes = (BsonDocument()..setNull('name')).toBytes();
      bytes[bytes.length - 2] = 0x61;
      BsonReader reader = BsonReader(bytes);
      BsonFields fields = BsonFields(<String>['x']);
      for (int i = 0; i < 3; i++) {
        expect(reader.next, _error('name of a field'));
        expect(() => reader.nextField(fields), _error('name of a field'));
        expect(reader.name, 'namea');
      }
    });

    test('after a bad value, the next field is the right one', () {
      BsonDocument bad = BsonDocument()..setString('x', 'BAD');
      for (BsonValue value in <BsonValue>[
        const BsonString('BAD'),
        const BsonCode('BAD'),
        const BsonSymbol('BAD'),
        BsonDbPointer('BAD', ObjectId.parse('0' * 24)),
        BsonRegex('BAD', 'i'),
        BsonRegex('a', 'ABD'),
        BsonCodeWithScope('BAD', BsonDocument()),
        BsonCodeWithScope('a', bad),
        bad,
        BsonDocument()..setDocument('y', bad),
        BsonArray(<BsonValue>[bad, BsonInt32(1)]),
      ]) {
        Uint8List bytes = BsonDocument(<(String, BsonValue)>[
          ('a', value),
          ('b', BsonInt32(7)),
        ]).toBytes();
        bytes[bytes.indexOf(0x42)] = 0xE9;
        for (bool read in <bool>[true, false]) {
          BsonReader reader = BsonReader(bytes)..next();
          if (read) expect(reader.readValue, _error('UTF-8'));
          expect(reader.next(), isTrue, reason: '${value.type} $read');
          expect(reader.name, 'b');
          expect(reader.readInt(), 7);
          expect(reader.next(), isFalse);
        }
      }
    });

    test('a value with a wrong length is the same error each time', () {
      for (BsonValue value in <BsonValue>[
        const BsonString('a'),
        BsonDbPointer('a', ObjectId.parse('0' * 24)),
        BsonCodeWithScope('a', BsonDocument()),
        BsonDocument(),
      ]) {
        Uint8List bytes = BsonDocument(<(String, BsonValue)>[('a', value)])
            .toBytes();
        ByteData.sublistView(bytes).setInt32(7, 1000, Endian.little);
        BsonReader reader = BsonReader(bytes)..next();
        for (int i = 0; i < 3; i++) {
          expect(reader.readValue, _error('wrong length'));
          expect(reader.next, _error('wrong length'));
        }
      }
      // a regex with no end: its last zero is the one of the document
      Uint8List bytes = BsonDocument(<(String, BsonValue)>[
        ('a', BsonRegex('bc', 'i')),
      ]).toBytes();
      bytes[bytes.length - 2] = 0x69;
      BsonReader reader = BsonReader(bytes)..next();
      for (int i = 0; i < 3; i++) {
        expect(reader.readValue, _error('wrong length'));
        expect(reader.next, _error('wrong length'));
      }
    });

    test('a length that ends before a zero gives no false fields', () {
      Uint8List bytes = Uint8List.fromList(<int>[
        ...<int>[0, 0, 0, 0, 2, 0x61, 0, 3, 0, 0, 0, 0x78, 0x79, 0x7a],
        ...<int>[8, 0x69, 0x73, 0x41, 0, 1, 0],
      ]);
      bytes[0] = bytes.length;
      BsonReader reader = BsonReader(bytes)..next();
      for (int i = 0; i < 3; i++) {
        expect(reader.next, _error('"a" has a wrong length'));
        expect(reader.readString, _error('"a" has a wrong length'));
        expect(reader.readValue, _error('"a" has a wrong length'));
      }
    });

    test('a wrong length inside of the document, for each type', () {
      // no zeros near the end of a value, so a wrong end is easy to see
      BsonDocument inner = BsonDocument()..setString('x', 'abcdefgh');
      for ((BsonValue, int) spec in <(BsonValue, int)>[
        // the value, and the bytes that its length does not count
        (const BsonString('abcdefgh'), 4),
        (const BsonCode('abcdefgh'), 4),
        (const BsonSymbol('abcdefgh'), 4),
        (BsonDbPointer('abcdefgh', ObjectId.parse('7' * 24)), 4),
        (BsonCodeWithScope('abcdefgh', inner), 0),
        (inner, 0),
        (BsonArray(<BsonValue>[inner]), 0),
      ]) {
        Uint8List good = BsonDocument(<(String, BsonValue)>[
          ('a', spec.$1),
          ('b', BsonInt32(0x01010101)),
          ('c', const BsonBool(true)),
        ]).toBytes();
        int right = ByteData.sublistView(good).getInt32(7, Endian.little);
        for (int length = 0; length < good.length; length++) {
          int last = 7 + spec.$2 + length - 1;
          if (length == right || last < good.length && good[last] == 0) {
            continue;
          }
          Uint8List bad = Uint8List.fromList(good);
          ByteData.sublistView(bad).setInt32(7, length, Endian.little);
          for (bool read in <bool>[true, false]) {
            expect(
              _trace(bad, read: read),
              hasLength(2),
              reason: '${spec.$1.type} $length $read',
            );
          }
        }
      }
    });

    test('a reader that skips and one that reads find the same fields', () {
      Uint8List good = _big().toBytes();
      expect(_trace(good, read: true), hasLength(_big().length));
      for (int at = 4; at + 4 <= good.length; at++) {
        for (int length = 0; length <= good.length; length++) {
          Uint8List bad = Uint8List.fromList(good);
          ByteData.sublistView(bad).setInt32(at, length, Endian.little);
          List<String> skipped = _trace(bad, read: false);
          List<String> read = _trace(bad, read: true);
          if (skipped.join('|') != read.join('|')) {
            fail('at $at, $length:\n$skipped\n$read');
          }
        }
      }
    });

    test('a name to look for has no zero byte', () {
      expect(() => BsonFields(<String>['a', 'b\u0000']), throwsArgumentError);
    });

    test('the end of the range is a limit', () {
      Uint8List bytes = _big().toBytes();
      expect(
        () => BsonReader(bytes, end: bytes.length - 1),
        throwsFormatException,
      );
      expect(
        () => BsonReader(bytes, start: bytes.length),
        throwsFormatException,
      );
      expect(() => BsonReader(Uint8List(0)), throwsFormatException);
      bytes.last = 1;
      expect(() => BsonReader(bytes), _error('The document has a wrong'));
    });

    test('text that is not UTF-8', () {
      for (int length in <int>[1, 20, 100, 600]) {
        Uint8List bytes = (BsonDocument()..setString('a', 'x' * length))
            .toBytes();
        bytes[bytes.length - 3] = 0xE9;
        expect(() => BsonDocument.fromBytes(bytes), _error('"a"'));
      }
      Uint8List name = (BsonDocument()..setInt('name', 1)).toBytes();
      name[5] = 0xE9;
      expect(() => BsonDocument.fromBytes(name), throwsFormatException);
    });

    test('250 levels are fine, more are an error', () {
      Uint8List nested(int levels) {
        BytesBuilder out = BytesBuilder();
        // each level: length, type, name "a", zero byte, and its end
        for (int i = levels; i > 1; i--) {
          Uint8List head = Uint8List(7);
          ByteData.sublistView(head)
              .setInt32(0, 5 + (i - 1) * 8, Endian.little);
          head[4] = 3;
          head[5] = 0x61;
          out.add(head);
        }
        out.add(<int>[5, 0, 0, 0]);
        out.add(Uint8List(levels));
        return out.takeBytes();
      }

      Uint8List most = nested(250);
      expect(BsonDocument.fromBytes(most).toBytes(), most);
      expect(
        BsonDocument.fromExtendedJson(
          BsonDocument.fromBytes(most).toExtendedJson(),
        ).toBytes(),
        most,
      );
      for (int levels in <int>[251, 100000]) {
        expect(
          () => BsonDocument.fromBytes(nested(levels)),
          _error('250 levels'),
        );
      }
    });
  });
}
