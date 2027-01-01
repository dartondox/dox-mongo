import 'dart:convert';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'specs.dart';

typedef Json = Map<String, Object?>;

/// The official CRUD tests. They check the results, the errors and the
/// documents that are there at the end. The driver has no events, so what a
/// test says about those is not checked.
///
/// A test that needs something the driver does not have is skipped, and the
/// reasons are printed at the end.
void main() {
  Map<String, int> skipped = <String, int>{};
  int count = 0;
  Specs.read('crud/tests/unified').forEach((String name, Json file) {
    for (Object? item in file['tests']! as List<Object?>) {
      SpecTest one = SpecTest(file, item! as Json);
      String? why = one.reasonToSkip();
      count++;
      if (why != null) {
        skipped[why] = (skipped[why] ?? 0) + 1;
        continue;
      }
      test('$name: ${one.test['description']}', one.run);
    }
  });
  tearDownAll(() {
    List<String> reasons = skipped.keys.toList()
      ..sort((String a, String b) => skipped[b]! - skipped[a]!);
    int all = skipped.values.fold(0, (int a, int b) => a + b);
    // ignore: avoid_print
    print('CRUD spec: ${count - all} tests, and $all skipped:');
    for (String why in reasons) {
      // ignore: avoid_print
      print('  ${skipped[why]} $why');
    }
  });
}

/// One test of a file in the "unified test format".
final class SpecTest {
  SpecTest(this.file, this.test);

  final Json file;
  final Json test;

  late final List<Json> _operations = _list(test['operations']);

  static List<Json> _list(Object? value) =>
      ((value ?? const <Object?>[]) as List<Object?>).cast<Json>();

  // ---- skip ----

  /// The arguments that the driver knows, for each operation.
  static const Map<String, Set<String>> _known = <String, Set<String>>{
    'find': <String>{..._read, 'sort', 'skip', 'limit', 'batchSize'},
    'findOne': <String>{..._read, 'sort', 'skip'},
    'aggregate': <String>{..._read, 'pipeline', 'batchSize'},
    'countDocuments': <String>{..._read, 'skip', 'limit'},
    'estimatedDocumentCount': <String>{'maxTimeMS', 'comment'},
    'distinct': <String>{'fieldName', 'filter', 'collation', 'comment'},
    'insertOne': <String>{'document', 'comment'},
    'insertMany': <String>{'documents', 'ordered', 'comment'},
    'updateOne': _update,
    'updateMany': _update,
    'replaceOne': _update,
    'deleteOne': _read,
    'deleteMany': _read,
    'findOneAndUpdate': _change,
    'findOneAndReplace': _change,
    'findOneAndDelete': _change,
    'bulkWrite': <String>{'requests', 'ordered', 'comment'},
    'failPoint': <String>{'client', 'failPoint'},
  };
  static const Set<String> _read = <String>{
    ...<String>{'filter', 'projection', 'hint', 'collation', 'comment'},
  };
  static const Set<String> _update = <String>{
    ..._read,
    ...<String>{'update', 'replacement', 'upsert', 'arrayFilters'},
  };
  static const Set<String> _change = <String>{
    ..._update,
    ...<String>{'sort', 'returnDocument'},
  };

  static const Set<String> _requests = <String>{..._update, 'document'};

  /// Null: the test can run.
  String? reasonToSkip() {
    if (test['skipReason'] != null) return 'by the spec';
    for (Json owner in <Json>[file, test]) {
      List<Json> needs = _list(owner['runOnRequirements']);
      if (needs.isNotEmpty && !needs.any(_isMet)) return 'another server';
    }
    for (Json entity in _list(file['createEntities'])) {
      Json body = entity.values.single! as Json;
      if (body['collectionOptions'] != null ||
          body['databaseOptions'] != null) {
        if (jsonEncode(body).contains('"writeConcern":{"w":0}')) {
          return 'w=0 is not supported';
        }
        return 'options of a collection';
      }
    }
    for (Json operation in _operations) {
      String name = operation['name']! as String;
      Set<String>? known = _known[name];
      if (known == null) return name;
      Json arguments = (operation['arguments'] ?? <String, Object?>{}) as Json;
      List<Json> all = <Json>[
        arguments,
        for (Json request in _list(arguments['requests']))
          request.values.single! as Json,
      ];
      for (Json some in all) {
        for (MapEntry<String, Object?> argument in some.entries) {
          String key = argument.key;
          Object? value = argument.value;
          if (jsonEncode(value).contains(r'$listLocalSessions')) {
            return 'sessions';
          }
          if (key == 'update' && value is List) return 'update by a pipeline';
          if (key == 'hint' && value is Json) return 'hint by its keys';
          if (key == 'comment' && value is! String) return 'other comments';
          Set<String> fine = identical(some, arguments) ? known : _requests;
          if (!fine.contains(key)) return key;
        }
      }
    }
    return null;
  }

  static bool _isMet(Json need) {
    Object? topologies = need['topologies'];
    return (topologies == null ||
            (topologies as List<Object?>).contains('single')) &&
        need['serverless'] != 'require' &&
        need['auth'] != false &&
        _compare(need['minServerVersion'] ?? '0') <= 0 &&
        _compare(need['maxServerVersion'] ?? '99') >= 0;
  }

  /// [version] against that of the server.
  static int _compare(Object version) {
    List<String> other = '$version'.split('.');
    List<String> server = MongoTestServer.version.split('.');
    for (int i = 0; i < 2; i++) {
      int difference =
          int.parse(i < other.length ? other[i] : '0') - int.parse(server[i]);
      if (difference != 0) return difference;
    }
    return 0;
  }

  // ---- run ----

  late MongoClient _client;

  /// By their ids.
  final Map<String, MongoDatabase> _databases = <String, MongoDatabase>{};
  final Map<String, MongoCollection<BsonDocument>> _collections =
      <String, MongoCollection<BsonDocument>>{};

  Future<void> run() async {
    MongoTestServer server = await MongoTestServer.start();
    _client = MongoClient.open(server.url());
    try {
      for (Json entity in _list(file['createEntities'])) {
        Json body = entity.values.single! as Json;
        String id = body['id']! as String;
        switch (entity.keys.single) {
          case 'database':
            _databases[id] = _client.database(body['databaseName']! as String);
          case 'collection':
            _collections[id] = _databases[body['database']]!.collection(
              body['collectionName']! as String,
            );
        }
      }
      for (Json data in _list(file['initialData'])) {
        MongoCollection<BsonDocument> rows = _of(data);
        await rows.drop();
        List<BsonDocument> documents = _documents(data['documents'])!;
        if (documents.isNotEmpty) await rows.insertMany(documents);
      }
      for (Json operation in _operations) {
        await _check(operation);
      }
      for (Json data in _list(test['outcome'])) {
        _match(
          data['documents'],
          _plain(
            await _of(data)
                .find(BsonDocument(), sort: BsonDocument()..setInt('_id', 1))
                .toList(),
          ),
          'the outcome',
        );
      }
    } finally {
      await _client
          .database('admin')
          .runCommand(Doc('{"configureFailPoint":"failCommand","mode":"off"}'));
      _client.close();
    }
  }

  MongoCollection<BsonDocument> _of(Json data) => _client
      .database(data['databaseName']! as String)
      .collection(data['collectionName']! as String);

  Future<void> _check(Json operation) async {
    Json? error = operation['expectError'] as Json?;
    Object? result;
    try {
      result = await _run(operation);
    } on Object catch (e) {
      if (error == null) rethrow;
      _checkError(error, e);
      return;
    }
    if (error != null) fail('no error, but $result');
    if (operation.containsKey('expectResult')) {
      _match(operation['expectResult'], result, 'the result');
    }
  }

  static void _checkError(Json want, Object error) {
    if (want['isClientError'] == true) {
      expect(error, isNot(isA<MongoServerException>()));
    }
    Object? text = want['errorContains'];
    if (text != null) {
      expect('$error'.toLowerCase(), contains('$text'.toLowerCase()));
    }
    if (want['errorCode'] != null) {
      expect((error as MongoServerException).code, want['errorCode']);
    }
    if (want['expectResult'] != null) {
      _match(
        want['expectResult'],
        _bulk((error as MongoWriteException).result, null),
        'the result of the error',
      );
    }
  }

  static BsonDocument? _document(Object? json) =>
      json == null ? null : BsonDocument.fromExtendedJson(jsonEncode(json));

  static List<BsonDocument>? _documents(Object? json) => json == null
      ? null
      : <BsonDocument>[for (Json one in _list(json)) _document(one)!];

  Future<Object?> _run(Json operation) async {
    Json a = (operation['arguments'] ?? <String, Object?>{}) as Json;
    BsonDocument filter = _document(a['filter']) ?? BsonDocument();
    BsonDocument? projection = _document(a['projection']);
    BsonDocument? sort = _document(a['sort']);
    BsonDocument? collation = _document(a['collation']);
    BsonDocument update =
        _document(a['update'] ?? a['replacement']) ?? BsonDocument();
    List<BsonDocument>? arrayFilters = _documents(a['arrayFilters']);
    String? hint = a['hint'] as String?;
    String? comment = a['comment'] as String?;
    int skip = a['skip'] as int? ?? 0;
    int limit = a['limit'] as int? ?? 0;
    int batchSize = a['batchSize'] as int? ?? 0;
    bool upsert = a['upsert'] as bool? ?? false;
    bool returnNew = a['returnDocument'] == 'After';
    String name = operation['name']! as String;
    String object = operation['object']! as String;
    if (name == 'failPoint') {
      return _client.database('admin').runCommand(_document(a['failPoint'])!);
    }
    if (_databases[object] case MongoDatabase database) {
      return _plain(
        await database.aggregate(_documents(a['pipeline'])!).toList(),
      );
    }
    MongoCollection<BsonDocument> rows = _collections[object]!;
    switch (name) {
      case 'find':
        return _plain(
          await rows
              .find(
                filter,
                projection: projection,
                sort: sort,
                skip: skip,
                limit: limit,
                batchSize: batchSize,
                hint: hint,
                collation: collation,
                comment: comment,
              )
              .toList(),
        );
      case 'findOne':
        return _plainOne(
          await rows.findOne(
            filter,
            projection: projection,
            sort: sort,
            skip: skip,
            hint: hint,
            collation: collation,
            comment: comment,
          ),
        );
      case 'aggregate':
        return _plain(
          await rows
              .aggregate(
                _documents(a['pipeline'])!,
                batchSize: batchSize,
                hint: hint,
                collation: collation,
                comment: comment,
              )
              .toList(),
        );
      case 'countDocuments':
        return rows.countDocuments(
          filter,
          skip: skip,
          limit: limit,
          hint: hint,
          collation: collation,
          comment: comment,
        );
      case 'estimatedDocumentCount':
        int? time = a['maxTimeMS'] as int?;
        return rows.estimatedDocumentCount(
          maxTime: time == null ? null : Duration(milliseconds: time),
          comment: comment,
        );
      case 'distinct':
        return _values(
          await rows.distinct(
            a['fieldName']! as String,
            filter,
            collation: collation,
            comment: comment,
          ),
        );
      case 'insertOne':
        MongoInsertResult result = await rows.insertOne(
          _document(a['document'])!,
          comment: comment,
        );
        return <String, Object?>{'insertedId': _value(result.insertedId)};
      case 'insertMany':
        MongoInsertManyResult result = await rows.insertMany(
          _documents(a['documents'])!,
          ordered: a['ordered'] as bool? ?? true,
          comment: comment,
        );
        return <String, Object?>{
          'insertedIds': <String, Object?>{
            for (int i = 0; i < result.insertedIds.length; i++)
              '$i': _value(result.insertedIds[i]),
          },
        };
      case 'updateOne':
        return _updated(
          await rows.updateOne(
            filter,
            update,
            upsert: upsert,
            arrayFilters: arrayFilters,
            hint: hint,
            collation: collation,
            comment: comment,
          ),
        );
      case 'updateMany':
        return _updated(
          await rows.updateMany(
            filter,
            update,
            upsert: upsert,
            arrayFilters: arrayFilters,
            hint: hint,
            collation: collation,
            comment: comment,
          ),
        );
      case 'replaceOne':
        return _updated(
          await rows.replaceOne(
            filter,
            update,
            upsert: upsert,
            hint: hint,
            collation: collation,
            comment: comment,
          ),
        );
      case 'deleteOne':
        return <String, Object?>{
          'deletedCount': (await rows.deleteOne(
            filter,
            hint: hint,
            collation: collation,
            comment: comment,
          )).deletedCount,
        };
      case 'deleteMany':
        return <String, Object?>{
          'deletedCount': (await rows.deleteMany(
            filter,
            hint: hint,
            collation: collation,
            comment: comment,
          )).deletedCount,
        };
      case 'findOneAndUpdate':
        return _plainOne(
          await rows.findOneAndUpdate(
            filter,
            update,
            upsert: upsert,
            returnNew: returnNew,
            arrayFilters: arrayFilters,
            projection: projection,
            sort: sort,
            hint: hint,
            collation: collation,
            comment: comment,
          ),
        );
      case 'findOneAndReplace':
        return _plainOne(
          await rows.findOneAndReplace(
            filter,
            update,
            upsert: upsert,
            returnNew: returnNew,
            projection: projection,
            sort: sort,
            hint: hint,
            collation: collation,
            comment: comment,
          ),
        );
      case 'findOneAndDelete':
        return _plainOne(
          await rows.findOneAndDelete(
            filter,
            projection: projection,
            sort: sort,
            hint: hint,
            collation: collation,
            comment: comment,
          ),
        );
      case 'bulkWrite':
        List<Json> requests = _list(a['requests']);
        return _bulk(
          await rows.bulkWrite(
            <MongoWrite<BsonDocument>>[
              for (Json request in requests) _write(request),
            ],
            ordered: a['ordered'] as bool? ?? true,
            comment: comment,
          ),
          requests,
        );
    }
    throw StateError('$name has no code');
  }

  static MongoWrite<BsonDocument> _write(Json request) {
    Json a = request.values.single! as Json;
    BsonDocument filter = _document(a['filter']) ?? BsonDocument();
    BsonDocument? collation = _document(a['collation']);
    BsonDocument update =
        _document(a['update'] ?? a['replacement']) ?? BsonDocument();
    List<BsonDocument>? arrayFilters = _documents(a['arrayFilters']);
    String? hint = a['hint'] as String?;
    bool upsert = a['upsert'] as bool? ?? false;
    return switch (request.keys.single) {
      'insertOne' => InsertOne<BsonDocument>(_document(a['document'])!),
      'updateOne' => UpdateOne<BsonDocument>(
        filter,
        update,
        upsert: upsert,
        hint: hint,
        collation: collation,
        arrayFilters: arrayFilters,
      ),
      'updateMany' => UpdateMany<BsonDocument>(
        filter,
        update,
        upsert: upsert,
        hint: hint,
        collation: collation,
        arrayFilters: arrayFilters,
      ),
      'replaceOne' => ReplaceOne<BsonDocument>(
        filter,
        update,
        upsert: upsert,
        hint: hint,
        collation: collation,
      ),
      'deleteOne' => DeleteOne<BsonDocument>(
        filter,
        hint: hint,
        collation: collation,
      ),
      'deleteMany' => DeleteMany<BsonDocument>(
        filter,
        hint: hint,
        collation: collation,
      ),
      String other => throw StateError('$other has no code'),
    };
  }

  // ---- results as JSON ----

  static Object? _value(BsonValue value) =>
      _plainOne(BsonDocument()..set('v', value))!['v'];

  static List<Object?> _values(List<BsonValue> values) => <Object?>[
    for (BsonValue value in values) _value(value),
  ];

  static Json? _plainOne(BsonDocument? document) =>
      document == null ? null : jsonDecode(document.toExtendedJson()) as Json;

  static List<Object?> _plain(List<BsonDocument> rows) => <Object?>[
    for (BsonDocument row in rows) _plainOne(row),
  ];

  static Json _updated(MongoUpdateResult result) => <String, Object?>{
    'matchedCount': result.matchedCount,
    'modifiedCount': result.modifiedCount,
    'upsertedCount': result.upsertedId == null ? 0 : 1,
    if (result.upsertedId != null) 'upsertedId': _value(result.upsertedId!),
  };

  /// [requests]: null after an error, when not all are done.
  static Json _bulk(MongoBulkResult result, List<Json>? requests) {
    Json ids = <String, Object?>{};
    if (requests != null) {
      for (int i = 0; i < requests.length; i++) {
        if (!requests[i].containsKey('insertOne')) continue;
        ids['$i'] = _value(result.insertedIds[ids.length]);
      }
    }
    return <String, Object?>{
      'insertedCount': result.insertedIds.length,
      if (requests != null) 'insertedIds': ids,
      'matchedCount': result.matchedCount,
      'modifiedCount': result.modifiedCount,
      'deletedCount': result.deletedCount,
      'upsertedCount': result.upserts.length,
      'upsertedIds': <String, Object?>{
        for (MongoUpsert upsert in result.upserts)
          '${upsert.index}': _value(upsert.id),
      },
    };
  }

  // ---- compare ----

  static final RegExp _loose = RegExp(r'^the result[a-z ]*(\[\d+\])?$');

  static void _match(Object? want, Object? got, String at) {
    if (want is Json &&
        want.length == 1 &&
        want.keys.single.startsWith(r'$$')) {
      if (want.keys.single != r'$$unsetOrMatches') {
        fail('$at: ${want.keys.single} has no code');
      }
      if (got != null) _match(want.values.single, got, at);
    } else if (want is Json) {
      if (got is! Json) fail('$at is $got, not $want');
      for (String key in want.keys) {
        _match(want[key], got[key], '$at.$key');
      }
      // a result or its rows can have more fields than the test knows
      if (!_loose.hasMatch(at)) {
        expect(got.keys, unorderedEquals(want.keys), reason: at);
      }
    } else if (want is List) {
      if (got is! List || got.length != want.length) {
        fail('$at is $got, not $want');
      }
      for (int i = 0; i < want.length; i++) {
        _match(want[i], got[i], '$at[$i]');
      }
    } else {
      expect(got, want, reason: at);
    }
  }
}
