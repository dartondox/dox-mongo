import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_mongo_driver/bson.dart';
import 'package:test/test.dart';

/// The official BSON corpus: every file, and every case in it.
void main() {
  Directory folder = Directory('../../.specs/source/bson-corpus/tests');
  if (!folder.existsSync()) {
    test('BSON corpus', () {
      fail('The MongoDB specs are missing. Run ci/get-specs.sh first.');
    });
    return;
  }
  List<File> files =
      folder
          .listSync()
          .whereType<File>()
          .where((File file) => file.path.endsWith('.json'))
          .toList()
        ..sort((File a, File b) => a.path.compareTo(b.path));

  test('the corpus has all its files', () {
    expect(files, hasLength(31));
  });

  for (File file in files) {
    Map<String, dynamic> corpus =
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    group(file.uri.pathSegments.last, () {
      for (Map<String, dynamic> spec in _cases(corpus, 'valid')) {
        test('valid: ${spec['description']}', () {
          _checkValid(spec);
        });
      }
      for (Map<String, dynamic> spec in _cases(corpus, 'decodeErrors')) {
        test('decode error: ${spec['description']}', () {
          expect(
            () => BsonDocument.fromBytes(_bytes(spec['bson'] as String)),
            throwsA(isA<BsonException>()),
          );
        });
      }
      for (Map<String, dynamic> spec in _cases(corpus, 'parseErrors')) {
        test('parse error: ${spec['description']}', () {
          String text = spec['string'] as String;
          switch (corpus['bson_type']) {
            case '0x00' || '0x05':
              // it must be JSON, so the error is not one of the JSON decoder
              expect(jsonDecode(text), isA<Map<String, dynamic>>());
              expect(
                () => BsonDocument.fromExtendedJson(text),
                throwsFormatException,
              );
            case '0x13':
              expect(() => Decimal128.parse(text), throwsFormatException);
            default:
              fail('a new type with parse errors: ${corpus['bson_type']}');
          }
        });
      }
    });
  }
}

List<Map<String, dynamic>> _cases(Map<String, dynamic> corpus, String key) =>
    (corpus[key] as List<dynamic>? ?? <dynamic>[]).cast<Map<String, dynamic>>();

void _checkValid(Map<String, dynamic> spec) {
  Uint8List canonical = _bytes(spec['canonical_bson'] as String);
  String json = spec['canonical_extjson'] as String;
  String? relaxed = spec['relaxed_extjson'] as String?;
  bool lossy = spec['lossy'] == true;

  BsonDocument document = BsonDocument.fromBytes(canonical);
  expect(document.toBytes(), canonical);
  _expectJson(document.toExtendedJson(canonical: true), json);
  if (relaxed != null) _expectJson(document.toExtendedJson(), relaxed);

  // the reader also goes over each value without reading it
  BsonReader reader = BsonReader(canonical);
  int count = 0;
  while (reader.next()) {
    count++;
  }
  expect(count, document.length);

  BsonDocument parsed = BsonDocument.fromExtendedJson(json);
  _expectJson(parsed.toExtendedJson(canonical: true), json);
  if (!lossy) expect(parsed.toBytes(), canonical);

  if (spec['degenerate_bson'] case String hex) {
    expect(BsonDocument.fromBytes(_bytes(hex)).toBytes(), canonical);
  }
  if (spec['degenerate_extjson'] case String text) {
    BsonDocument other = BsonDocument.fromExtendedJson(text);
    _expectJson(other.toExtendedJson(canonical: true), json);
    if (!lossy) expect(other.toBytes(), canonical);
  }
  if (relaxed != null) {
    _expectJson(
      BsonDocument.fromExtendedJson(relaxed).toExtendedJson(),
      relaxed,
    );
  }
  // of the deprecated types: what they become is valid too
  if (spec['converted_bson'] case String hex) {
    BsonDocument converted = BsonDocument.fromBytes(_bytes(hex));
    expect(converted.toBytes(), _bytes(hex));
    _expectJson(
      converted.toExtendedJson(canonical: true),
      spec['converted_extjson'] as String,
    );
  }
}

/// The same JSON with the keys in the same order. Spaces, escapes and the form
/// of a double (1.2E+18 or 1200000000000000000.0) do not count.
void _expectJson(String got, String want) {
  expect(
    jsonEncode(_plain(jsonDecode(got))),
    jsonEncode(_plain(jsonDecode(want))),
  );
}

Object? _plain(Object? json) => switch (json) {
  {r'$numberDouble': String text} when text.contains(RegExp('[0-9]')) =>
    <String, Object?>{r'$numberDouble': double.parse(text)},
  Map<String, dynamic>() => <String, Object?>{
    for (MapEntry<String, dynamic> entry in json.entries)
      entry.key: _plain(entry.value),
  },
  List<dynamic>() => <Object?>[for (Object? item in json) _plain(item)],
  _ => json,
};

Uint8List _bytes(String hex) => Uint8List.fromList(<int>[
  for (int i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);
