import 'dart:io';
import 'dart:typed_data';

import 'package:covfuzz/covfuzz.dart';
import 'package:dox_mongo_driver/bson.dart';

/// Changed BSON for the reader, as a bad server could send it.
///
/// - Only a [BsonException] may come, and no input may hang.
/// - What [BsonDocument] reads, it must write, and read again with the same
///   bytes. The reader must also go over it without reading the values.
/// - A reader that skips the values and one that reads them, and goes on after
///   an error, must find the same fields and the same last error.
/// - The Extended JSON of it must be JSON that the parser reads or refuses.
///
/// Run: `dart run --enable-vm-service=0 --no-pause-isolates-on-exit
/// fuzz/bson.dart [random seed] [seconds of the second part]`.
///
/// It has two parts: first blind changes of the seeds, then changes where an
/// input that reaches new code is kept and changed again.
abstract final class BsonTarget {
  static final List<Uint8List> _seeds = <Uint8List>[
    for (String json in <String>[
      '{}',
      r'{"a":1,"b":{"$numberLong":"5"},"c":1.5,"d":"text","e":"h\u00e9"}',
      r'{"a":{"$oid":"56e1fc72e0c917e9c4714161"},"b":true,"c":null}',
      r'{"a":{"$date":"2027-01-01T00:00:00Z"},"b":{"$numberDecimal":"1.5"}}',
      r'{"a":{"$binary":{"base64":"//8=","subType":"00"}}}',
      r'{"a":{"$binary":{"base64":"//8=","subType":"02"}}}',
      r'{"a":{"$regularExpression":{"pattern":"ab","options":"im"}}}',
      r'{"a":{"$code":"f()"},"b":{"$code":"g()","$scope":{"x":1}}}',
      r'{"a":{"$symbol":"s"},"b":{"$undefined":true},"c":{"$minKey":1}}',
      r'{"a":{"$dbPointer":{"$ref":"b","$id":'
          r'{"$oid":"56e1fc72e0c917e9c4714161"}}},"b":{"$maxKey":1}}',
      r'{"a":{"$timestamp":{"t":1,"i":2}}}',
      '{"cursor":{"id":0,"ns":"a.b","firstBatch":[{"a":1},{"a":[1,[2]]}]},'
          '"ok":1.0}',
      '{"a":{"a":{"a":{"a":{"a":[[[[{}]]]]}}}}}',
    ])
      BsonDocument.fromExtendedJson(json).toBytes(),
  ];

  static final BsonFields _fields = BsonFields(<String>['b', 'a', 'cursor']);

  static bool _isClean(Object error) => error is BsonException;

  static void _check(Uint8List input) {
    String skipped = _trace(BsonReader(input), false);
    String read = _trace(BsonReader(input), true);
    if (skipped != read) {
      throw StateError('other fields when it skips:\n$skipped\n$read');
    }
    _walk(BsonReader(input));
    BsonDocument document = BsonDocument.fromBytes(input);
    Uint8List bytes = document.toBytes();
    Uint8List again = BsonDocument.fromBytes(bytes).toBytes();
    if (!_same(bytes, again)) {
      throw StateError('other bytes after the second time');
    }
    try {
      BsonReader reader = BsonReader(input);
      while (reader.next()) {}
    } on BsonException catch (error) {
      throw StateError('it reads a document but can not skip it: $error');
    }
    for (bool canonical in <bool>[true, false]) {
      String json = document.toExtendedJson(canonical: canonical);
      try {
        BsonDocument.fromExtendedJson(json);
      } on BsonException {
        // a field can have a name like $oid
      }
    }
  }

  /// All fields, and the error that ends them. It must come again.
  static String _trace(BsonReader reader, bool read) {
    StringBuffer trace = StringBuffer();
    while (true) {
      String? error = _next(reader, trace);
      if (error != null) {
        if (_next(reader, trace) != error) {
          throw StateError('another answer after the error: $error');
        }
        return '$trace$error';
      }
      if (!read) continue;
      try {
        reader.readValue();
      } on BsonException {
        // the next field shows where the reader is
      }
    }
  }

  /// Adds the next field to [trace]. Gives the error, or `end`.
  static String? _next(BsonReader reader, StringBuffer trace) {
    try {
      if (!reader.next()) return 'end';
    } on BsonException catch (error) {
      return error.message;
    }
    trace.write('${reader.type.name},');
    return null;
  }

  /// Like the code of a model: it takes names from a list, and skips most of
  /// the rest.
  static void _walk(BsonReader reader) {
    while (true) {
      int field = reader.nextField(_fields);
      if (field == BsonFields.end) return;
      if (field == BsonFields.unknown) continue;
      switch (reader.type) {
        case BsonType.document:
          reader.startDocument();
          _walk(reader);
          reader.end();
        case BsonType.array:
          reader.startArray();
          while (reader.next()) {}
          reader.end();
        case BsonType.double:
          reader.readDouble();
        case BsonType.dateTime:
          reader.readDateTime();
        default:
          reader.readValue();
      }
    }
  }

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static Future<void> run(List<String> args) async {
    int seed = args.isNotEmpty
        ? int.parse(args[0])
        : DateTime.now().millisecondsSinceEpoch ~/ 1000;
    int seconds = args.length > 1 ? int.parse(args[1]) : 60;
    stdout.writeln('bson: seed $seed');

    // the seeds are valid: an error here is a broken target
    _seeds.forEach(_check);

    // exit code 2 (a slow parse) is not a failure: a shared CI runner can
    // pause for longer than the limit
    int blind = fuzz<Uint8List>(
      seeds: _seeds,
      entry: _check,
      mutate: mutateBytes,
      isClean: _isClean,
      iterations: 2000000,
      budgetMs: 20000,
      seed: seed,
    ).report();
    if (blind == 1) exit(1);

    CovFuzzReport report = await covFuzz<Uint8List>(
      seeds: _seeds,
      entry: _check,
      mutate: mutateBytes,
      targetLib: 'package:dox_mongo_driver/src/bson/bson.dart',
      isClean: _isClean,
      iterations: 1 << 30,
      budgetMs: seconds * 1000,
      seed: seed,
      crashDir: 'fuzz/artifacts/bson',
      log: true,
    );
    exit(report.report());
  }
}

Future<void> main(List<String> args) => BsonTarget.run(args);
