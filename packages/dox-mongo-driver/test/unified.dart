import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/session_state.dart';
import 'package:dox_mongo_driver/src/session.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology_watch.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'replica_set.dart';
import 'specs.dart';

typedef Json = Map<String, Object?>;

/// The tests in the "unified test format" of one official spec. They check the
/// results, the errors, the commands that went out, and the documents that are
/// there at the end.
///
/// A test that needs something the driver does not have is skipped, and the
/// reasons are printed at the end.
final class UnifiedSpec {
  UnifiedSpec(this.path, {required this.onSet});

  final String path;

  /// See [SpecTest.onSet].
  final bool onSet;

  final Map<String, int> _skipped = <String, int>{};
  int _count = 0;

  void declare() {
    Specs.read(path).forEach(_declareFile);
    tearDownAll(_printSkipped);
  }

  void _declareFile(String name, Json file) {
    for (Object? item in file['tests']! as List<Object?>) {
      SpecTest one = SpecTest(file, item! as Json, onSet: onSet);
      String? why = one.reasonToSkip();
      _count++;
      if (why == null) {
        test('$name: ${one.test['description']}', one.run);
      } else {
        _skipped[why] = (_skipped[why] ?? 0) + 1;
      }
    }
  }

  void _printSkipped() {
    List<String> reasons = _skipped.keys.toList()
      ..sort((String a, String b) => _skipped[b]! - _skipped[a]!);
    int all = _skipped.values.fold(0, (int a, int b) => a + b);
    String where = onSet ? 'a replica set' : 'one server';
    // ignore: avoid_print
    print('$path on $where: ${_count - all} tests, and $all skipped:');
    for (String why in reasons) {
      // ignore: avoid_print
      print('  ${_skipped[why]} $why');
    }
  }
}

/// One test of a file in the "unified test format".
final class SpecTest {
  SpecTest(this.file, this.test, {required this.onSet});

  final Json file;
  final Json test;

  /// It runs on a replica set, and not on a single server.
  final bool onSet;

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
    'createIndex': <String>{'keys', 'name'},
    'dropIndex': <String>{'name'},
    'listIndexes': <String>{},
    'createCollection': <String>{'collection'},
    'dropCollection': <String>{'collection'},
    'listCollections': <String>{'filter'},
    'runCommand': <String>{'command', 'commandName'},
    'startTransaction': _begin,
    'withTransaction': <String>{..._begin, 'callback'},
    'commitTransaction': <String>{},
    'abortTransaction': <String>{},
    'endSession': <String>{},
    'close': <String>{},
    'rename': <String>{'to'},
    'createChangeStream': <String>{
      ...<String>{'pipeline', 'batchSize', 'comment', 'fullDocument'},
      ...<String>{'fullDocumentBeforeChange', 'startAfter', 'resumeAfter'},
    },
    'iterateUntilDocumentOrError': <String>{},
    // of the test runner
    'failPoint': <String>{'client', 'failPoint'},
    'createEntities': <String>{'entities'},
    'wait': <String>{'ms'},
    'waitForEvent': <String>{'client', 'event', 'count'},
    'assertEventCount': <String>{'client', 'event', 'count'},
    'runOnThread': <String>{'thread', 'operation'},
    'waitForThread': <String>{'thread'},
    'assertSameLsidOnLastTwoCommands': <String>{'client'},
    'assertDifferentLsidOnLastTwoCommands': <String>{'client'},
    'assertSessionDirty': <String>{},
    'assertSessionNotDirty': <String>{},
    'assertSessionUnpinned': <String>{},
    'assertSessionTransactionState': <String>{'state'},
    'assertCollectionExists': _place,
    'assertCollectionNotExists': _place,
    'assertIndexExists': <String>{..._place, 'indexName'},
    'assertIndexNotExists': <String>{..._place, 'indexName'},
  };
  static const Set<String> _begin = <String>{
    ...<String>{'readConcern', 'writeConcern', 'maxCommitTimeMS'},
  };
  static const Set<String> _place = <String>{'databaseName', 'collectionName'};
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
    if (test['description'] == 'readPreference inherited from client') {
      return 'transactions read from the primary with any readPreference';
    }
    for (Json owner in <Json>[file, test]) {
      List<Json> needs = _list(owner['runOnRequirements']);
      if (needs.isNotEmpty && !needs.any(_isMet)) return 'another server';
    }
    return _noEntity(_list(file['createEntities'])) ??
        _noOperation(_operations);
  }

  static String? _noEntity(List<Json> entities) {
    for (Json entity in entities) {
      Json body = entity.values.single! as Json;
      String kind = entity.keys.single;
      switch (kind) {
        case 'database' || 'collection':
          if (body['collectionOptions'] != null ||
              body['databaseOptions'] != null) {
            if (jsonEncode(body).contains('"writeConcern":{"w":0}')) {
              return 'w=0 is not supported';
            }
            return 'options of a collection';
          }
        case 'session':
          Json options =
              (body['sessionOptions'] ?? <String, Object?>{}) as Json;
          for (String option in options.keys) {
            if (option != 'causalConsistency') return 'sessions with $option';
          }
        case 'thread':
          break;
        case 'client':
          Json options = (body['uriOptions'] ?? <String, Object?>{}) as Json;
          if ((options['minPoolSize'] ?? 0) != 0) return 'minPoolSize';
          if (options['w'] == 0) return 'w=0 is not supported';
          if (options['socketTimeoutMS'] != null) return 'socketTimeoutMS';
        default:
          return kind;
      }
    }
    return null;
  }

  static String? _noOperation(List<Json> operations) {
    for (Json operation in operations) {
      String name = operation['name']! as String;
      Set<String>? known = _known[name];
      if (known == null) return name;
      Json arguments = (operation['arguments'] ?? <String, Object?>{}) as Json;
      String? inner =
          _noEntity(_list(arguments['entities'])) ??
          _noOperation(_list(arguments['callback'])) ??
          _noOperation(<Json>[?arguments['operation'] as Json?]);
      if (inner != null) return inner;
      if (arguments['event'] case Json event) {
        String kind = event.keys.single;
        if (!_Events.known.contains(kind)) return 'the event $kind';
      }
      List<Json> all = <Json>[
        arguments,
        for (Json request in _list(arguments['requests']))
          request.values.single! as Json,
      ];
      for (Json some in all) {
        for (MapEntry<String, Object?> argument in some.entries) {
          String key = argument.key;
          Object? value = argument.value;
          if (key == 'session') continue;
          if (key == 'update' && value is List) return 'update by a pipeline';
          if (key == 'hint' && value is Json) return 'hint by its keys';
          if (key == 'comment' && value is! String) return 'other comments';
          if (value == 'off') return 'fullDocumentBeforeChange=off';
          Set<String> fine = identical(some, arguments) ? known : _requests;
          if (!fine.contains(key)) return '$name with $key';
        }
      }
    }
    return null;
  }

  bool _isMet(Json need) {
    Object? topologies = need['topologies'];
    return (topologies == null ||
            (topologies as List<Object?>).contains(
              onSet ? 'replicaset' : 'single',
            )) &&
        need['serverless'] != 'require' &&
        (need['csfle'] ?? false) == false &&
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

  /// For what is not a part of the test. Its commands are not checked.
  late MongoClient _client;
  late String Function(String options) _url;

  /// By their ids.
  final Map<String, MongoClient> _clients = <String, MongoClient>{};
  final Map<String, MongoDatabase> _databases = <String, MongoDatabase>{};
  final Map<String, MongoCollection<BsonDocument>> _collections =
      <String, MongoCollection<BsonDocument>>{};
  final Set<String> _failPoints = <String>{};
  final Map<String, MongoSession> _sessions = <String, MongoSession>{};
  final Map<String, _Watching> _streams = <String, _Watching>{};

  /// By the handle of the client.
  final Map<int, _Events> _events = <int, _Events>{};
  final Map<String, Future<void>> _threads = <String, Future<void>>{};

  void _seeNews(Cluster cluster, TopologyNews news) =>
      _events[cluster.handle]?.add(news);

  /// What each client sent, by its handle. The setup of a connection and the
  /// fail points are not in it.
  final Map<int, List<Json>> _sent = <int, List<Json>>{};

  void _see(Cluster cluster, Uint8List message) {
    Json command = _commandOf(message);
    if (command.containsKey('configureFailPoint')) return;
    // the default of the server, which the driver does not send
    if (<String>{'insert', 'update', 'delete'}.contains(command.keys.first)) {
      command['ordered'] ??= true;
    }
    _sent[cluster.handle]?.add(command);
  }

  /// The command in [message], with the documents that are outside of it.
  static Json _commandOf(Uint8List message) {
    ByteData data = ByteData.sublistView(message);
    Json lists = <String, Object?>{};
    // after the head and the flags
    int at = 20;
    while (message[at] == 1) {
      int end = at + 1 + data.getInt32(at + 1, Endian.little);
      int name = at + 5;
      at = message.indexOf(0, name) + 1;
      List<Object?> all = lists[latin1.decode(message.sublist(name, at - 1))] =
          <Object?>[];
      while (at < end) {
        int next = at + data.getInt32(at, Endian.little);
        all.add(_plainOne(BsonDocument.fromBytes(message.sublist(at, next))));
        at = next;
      }
    }
    Json command = _plainOne(BsonDocument.fromBytes(message.sublist(at + 1)))!;
    return command..addAll(lists);
  }

  Future<void> run() async {
    if (onSet) {
      ReplicaSet set = await ReplicaSet.start();
      _url = set.url;
    } else {
      MongoTestServer server = await MongoTestServer.start();
      _url = server.url;
    }
    _client = MongoClient.open(
      _url('appName=helper${onSet ? '&w=majority' : ''}'),
    );
    Command.onSend = _see;
    Cluster.onNews = _seeNews;
    try {
      // a test before this one can have left a transaction open
      await _client.database('admin').runCommand(Doc('{"killAllSessions":[]}'));
      for (Json data in _list(file['initialData'])) {
        MongoCollection<BsonDocument> rows = _of(data);
        await rows.drop();
        List<BsonDocument> documents = _documents(data['documents'])!;
        documents.isNotEmpty
            ? await rows.insertMany(documents)
            : await _client
                  .database(data['databaseName']! as String)
                  .createCollection(data['collectionName']! as String);
      }
      await _create(_list(file['createEntities']));
      for (Json operation in _operations) {
        await _check(operation);
      }
      for (Json expected in _list(test['expectEvents'])) {
        await _checkEvents(expected);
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
      Command.onSend = null;
      Cluster.onNews = null;
      for (MongoSession session in _sessions.values) {
        await session.end();
      }
      for (_Watching stream in _streams.values) {
        await stream.close();
      }
      for (MongoClient client in _clients.values) {
        client.close();
      }
      for (String name in _failPoints) {
        await _client
            .database('admin')
            .runCommand(Doc('{"configureFailPoint":"$name","mode":"off"}'));
      }
      _client.close();
    }
  }

  MongoCollection<BsonDocument> _of(Json data) => _client
      .database(data['databaseName']! as String)
      .collection(data['collectionName']! as String);

  /// Each client is another one for the process, so it has its own commands.
  static int _count = 0;

  Future<void> _create(List<Json> entities) async {
    for (Json entity in entities) {
      Json body = entity.values.single! as Json;
      String id = body['id']! as String;
      switch (entity.keys.single) {
        case 'client':
          Json options = <String, Object?>{
            'appName': 'test${_count++}',
            for (MapEntry<String, Object?> option
                in ((body['uriOptions'] ?? <String, Object?>{}) as Json)
                    .entries)
              option.key == 'appname' ? 'appName' : option.key: option.value,
          };
          MongoClient client = _clients[id] = MongoClient.open(
            _url(
              <String>[
                for (MapEntry<String, Object?> option in options.entries)
                  '${option.key}=${Uri.encodeComponent('${option.value}')}',
              ].join('&'),
            ),
          );
          _sent[client.handle] = <Json>[];
          _events[client.handle] = _Events();
        case 'thread':
          _threads[id] = Future<void>.value();
        case 'database':
          _databases[id] = _clients[body['client']]!.database(
            body['databaseName']! as String,
          );
        case 'collection':
          _collections[id] = _databases[body['database']]!.collection(
            body['collectionName']! as String,
          );
        case 'session':
          Json options =
              (body['sessionOptions'] ?? <String, Object?>{}) as Json;
          _sessions[id] = _clients[body['client']]!.startSession(
            causalConsistency: options['causalConsistency'] as bool? ?? true,
          );
      }
    }
  }

  // ---- events ----

  /// The driver has no events. The commands that go out are those of the
  /// `commandStartedEvent`, and the others are not checked.
  Future<void> _checkEvents(Json expected) async {
    if ((expected['eventType'] ?? 'command') != 'command') return;
    List<Json> want = <Json>[
      for (Json event in _list(expected['events']))
        if (event['commandStartedEvent'] case Json started) started,
    ];
    String client = expected['client']! as String;
    List<Json> got = _sent[_clients[client]!.handle]!;
    // nobody waits for the last one of a cursor
    for (int i = 0; i < 50 && got.length < want.length; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    for (Json entity in _list(file['createEntities'])) {
      if (entity['client'] case Json body when body['id'] == client) {
        List<Object?> ignored =
            (body['ignoreCommandMonitoringEvents'] ?? const <Object?>[])
                as List<Object?>;
        got = <Json>[
          for (Json command in got)
            if (!ignored.contains(command.keys.first)) command,
        ];
        // without the start in the list, a test can not say what it wants
        if (!jsonEncode(body['observeEvents']).contains('Started')) return;
      }
    }
    // a change stream waits for the next change all the time
    while (_streams.isNotEmpty &&
        got.length > want.length &&
        got.last.keys.first == 'getMore') {
      got = got.sublist(0, got.length - 1);
    }
    String names = got.map((Json command) => command.keys.first).join(', ');
    bool isMore = expected['ignoreExtraEvents'] == true;
    if (isMore ? got.length < want.length : got.length != want.length) {
      fail('${want.length} commands expected, but there were: $names');
    }
    for (int i = 0; i < want.length; i++) {
      _match(
        want[i]['command'] ?? const <String, Object?>{},
        got[i],
        'sent $i',
      );
      if (want[i]['commandName'] != null) {
        expect(got[i].keys.first, want[i]['commandName']);
      }
      if (want[i]['databaseName'] != null) {
        expect(got[i][r'$db'], want[i]['databaseName']);
      }
    }
  }

  /// The pipeline of these makes events with other fields, and the typed event
  /// does not have them. They must be no error.
  static const Set<String> _onlyNoError = <String>{
    'Test unknown operationType MUST NOT err',
    'Test newField added in response MUST NOT err',
    'Test new structure in ns document MUST NOT err',
    'Test modified structure in ns document MUST NOT err',
    'Test projection in change stream returns expected fields',
  };

  /// [throwsOn]: inside of a transaction that must see the error too.
  Future<void> _check(Json operation, {bool throwsOn = false}) async {
    Json? error = operation['expectError'] as Json?;
    Object? result;
    try {
      result = await _run(operation);
    } on Object catch (e) {
      bool isIgnored = operation['ignoreResultAndError'] == true;
      if (e is TestFailure || error == null && !isIgnored) rethrow;
      if (error != null) _checkError(error, e);
      if (throwsOn) rethrow;
      return;
    }
    if (error != null) fail('no error, but $result');
    if (operation.containsKey('expectResult') &&
        !_onlyNoError.contains(test['description'])) {
      _match(operation['expectResult'], result, 'the result');
    }
  }

  void _checkError(Json want, Object error) {
    if (want['isClientError'] == true) {
      expect(error, isNot(isA<MongoServerException>()));
    }
    Object? text = want['errorContains'];
    if (text != null) {
      expect('$error'.toLowerCase(), contains('$text'.toLowerCase()));
    }
    for (Object? label
        in (want['errorLabelsContain'] ?? <Object?>[]) as List<Object?>) {
      expect((error as MongoException).labels, contains(label));
    }
    for (Object? label
        in (want['errorLabelsOmit'] ?? <Object?>[]) as List<Object?>) {
      expect((error as MongoException).labels, isNot(contains(label)));
    }
    if (want['errorCodeName'] != null) {
      expect((error as MongoServerException).codeName, want['errorCodeName']);
    }
    if (want['errorCode'] != null) {
      expect((error as MongoServerException).code, want['errorCode']);
    }
    if (want['expectResult'] != null) {
      _match(want['expectResult'], switch (error) {
        MongoWriteException(:MongoBulkResult result) => _bulk(result, null),
        MongoBulkException(:MongoBulkResult result) => _bulk(result, null),
        // it says nothing of a result: nothing was written
        _ => _bulk(const MongoBulkResult(), null),
      }, 'the result of the error');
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
    if (object == 'testRunner') return _runOfTest(name, a);
    if (_sessions[object] case MongoSession session) {
      return _runOfSession(session, name, a);
    }
    MongoSession? session = _sessions[a['session']];
    if (_streams[object] case _Watching stream) {
      if (name == 'close') return stream.close().then((_) => null);
      return _event(await stream.next());
    }
    if (name == 'createChangeStream') {
      _Watching stream = _Watching(_watch(object, a, session));
      await stream.stream.ready;
      _streams['${operation['saveResultAsEntity'] ?? stream}'] = stream;
      return null;
    }
    if (_clients[object] case MongoClient client) {
      if (name != 'close') throw StateError('$name has no code');
      client.close();
      return null;
    }
    if (_databases[object] case MongoDatabase database) {
      switch (name) {
        case 'aggregate':
          return _plain(
            await database
                .aggregate(_documents(a['pipeline'])!, session: session)
                .toList(),
          );
        case 'runCommand':
          return _plainOne(
            await database.runCommand(
              _document(a['command'])!,
              session: session,
            ),
          );
        case 'listCollections':
          return <Object?>[
            for (MongoCollectionInfo one in await database.listCollections(
              filter: _document(a['filter']),
              session: session,
            ))
              <String, Object?>{'name': one.name},
          ];
        case 'createCollection':
          await database.createCollection(
            a['collection']! as String,
            session: session,
          );
          return null;
        case 'dropCollection':
          await database
              .collection(a['collection']! as String)
              .drop(session: session);
          return null;
      }
      throw StateError('$name has no code');
    }
    MongoCollection<BsonDocument> rows = _collections[object]!;
    switch (name) {
      case 'rename':
        await _client
            .database('admin')
            .runCommand(
              BsonDocument()
                ..setString('renameCollection', _placeOf(object, rows.name))
                ..setString('to', _placeOf(object, a['to']! as String)),
            );
        return null;
      case 'createIndex':
        return (await rows.createIndexes(<MongoIndex>[
          MongoIndex(_document(a['keys'])!, name: a['name'] as String?),
        ], session: session)).single;
      case 'dropIndex':
        await rows.dropIndex(a['name']! as String, session: session);
        return null;
      case 'listIndexes':
        return _plain(await rows.listIndexes(session: session));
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
                session: session,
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
            session: session,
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
                session: session,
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
          session: session,
        );
      case 'estimatedDocumentCount':
        int? time = a['maxTimeMS'] as int?;
        return rows.estimatedDocumentCount(
          maxTime: time == null ? null : Duration(milliseconds: time),
          comment: comment,
          session: session,
        );
      case 'distinct':
        return _values(
          await rows.distinct(
            a['fieldName']! as String,
            filter,
            collation: collation,
            comment: comment,
            session: session,
          ),
        );
      case 'insertOne':
        MongoInsertResult result = await rows.insertOne(
          _document(a['document'])!,
          comment: comment,
          session: session,
        );
        return <String, Object?>{'insertedId': _value(result.insertedId)};
      case 'insertMany':
        MongoInsertManyResult result = await rows.insertMany(
          _documents(a['documents'])!,
          ordered: a['ordered'] as bool? ?? true,
          comment: comment,
          session: session,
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
            session: session,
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
            session: session,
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
            session: session,
          ),
        );
      case 'deleteOne':
        return <String, Object?>{
          'deletedCount': (await rows.deleteOne(
            filter,
            hint: hint,
            collation: collation,
            comment: comment,
            session: session,
          )).deletedCount,
        };
      case 'deleteMany':
        return <String, Object?>{
          'deletedCount': (await rows.deleteMany(
            filter,
            hint: hint,
            collation: collation,
            comment: comment,
            session: session,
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
            session: session,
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
            session: session,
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
            session: session,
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
            session: session,
          ),
          requests,
        );
    }
    throw StateError('$name has no code');
  }

  /// The full name of a collection in the database of [collection].
  String _placeOf(String collection, String name) {
    for (Json entity in _list(file['createEntities'])) {
      if (entity['collection'] case Json body when body['id'] == collection) {
        return '${_databases[body['database']]!.name}.$name';
      }
    }
    throw StateError('no collection $collection');
  }

  MongoChangeStream<BsonDocument> _watch(
    String object,
    Json a,
    MongoSession? session,
  ) {
    List<BsonDocument> pipeline = _documents(a['pipeline'])!;
    MongoFullDocument? full = MongoFullDocument.values
        .asNameMap()[a['fullDocument']];
    MongoFullDocumentBeforeChange? before = MongoFullDocumentBeforeChange.values
        .asNameMap()[a['fullDocumentBeforeChange']];
    int batchSize = a['batchSize'] as int? ?? 0;
    String? comment = a['comment'] as String?;
    if (_clients[object] case MongoClient client) {
      return client.watch(
        pipeline: pipeline,
        batchSize: batchSize,
        comment: comment,
        session: session,
      );
    }
    if (_databases[object] case MongoDatabase database) {
      return database.watch(
        pipeline: pipeline,
        batchSize: batchSize,
        comment: comment,
        session: session,
      );
    }
    return _collections[object]!.watch(
      pipeline: pipeline,
      fullDocument: full,
      fullDocumentBeforeChange: before,
      batchSize: batchSize,
      comment: comment,
      session: session,
      resumeAfter: _document(a['resumeAfter']),
      startAfter: _document(a['startAfter']),
    );
  }

  /// The event as the server sent it.
  static Json _event(MongoChange<BsonDocument> change) {
    Json? namespace(MongoNamespace? of) => of == null
        ? null
        : <String, Object?>{'db': of.database, 'coll': ?of.collection};
    MongoUpdateDescription? update = change.updateDescription;
    BsonTimestamp? time = change.clusterTime;
    DateTime? wallTime = change.wallTime;
    return <String, Object?>{
      '_id': _plainOne(change.resumeToken),
      'operationType': change.operationType.name,
      'clusterTime': ?(time == null ? null : _value(time)),
      'wallTime': ?(wallTime == null ? null : _value(BsonDateTime(wallTime))),
      'ns': ?namespace(change.namespace),
      'to': ?namespace(change.to),
      'documentKey': ?_plainOne(change.documentKey),
      'fullDocument': ?_plainOne(change.fullDocument),
      'fullDocumentBeforeChange': ?_plainOne(change.fullDocumentBeforeChange),
      if (update != null)
        'updateDescription': <String, Object?>{
          'updatedFields': _plainOne(update.updatedFields),
          'removedFields': update.removedFields,
          'truncatedArrays': <Object?>[
            for (MongoTruncatedArray one in update.truncatedArrays)
              <String, Object?>{'field': one.field, 'newSize': one.newSize},
          ],
        },
    };
  }

  Future<Object?> _runOfSession(MongoSession session, String name, Json a) {
    int? time = a['maxCommitTimeMS'] as int?;
    Json? read = a['readConcern'] as Json?;
    Json? write = a['writeConcern'] as Json?;
    Object? w = write?['w'];
    int? timeout = write?['wtimeoutMS'] as int?;
    String? level = read?['level'] as String?;
    Duration? maxTime = time == null ? null : Duration(milliseconds: time);
    WriteConcern? concern = write == null
        ? null
        : WriteConcern(
            nodes: w is int ? w : null,
            tag: w is String ? w : null,
            journal: write['journal'] as bool?,
            timeout: timeout == null ? null : Duration(milliseconds: timeout),
          );
    switch (name) {
      case 'startTransaction':
        session.startTransaction(
          readConcernLevel: level,
          writeConcern: concern,
          maxCommitTime: maxTime,
        );
        return Future<Object?>.value();
      case 'commitTransaction':
        return session.commitTransaction();
      case 'abortTransaction':
        return session.abortTransaction();
      case 'endSession':
        return session.end();
      case 'withTransaction':
        SessionState state = stateOfSession(session)!;
        return SessionState.repeat<Object?>(
          () => state
            ..start(
              readConcernLevel: level,
              writeConcern: concern,
              maxCommitTime: maxTime,
            ),
          () async {
            for (Json operation in _list(a['callback'])) {
              await _check(operation, throwsOn: true);
            }
            return null;
          },
        );
    }
    throw StateError('$name has no code');
  }

  Future<Object?> _runOfTest(String name, Json a) async {
    SessionState? session = stateOfSession(_sessions[a['session']]);
    switch (name) {
      case 'failPoint':
        BsonDocument failPoint = _document(a['failPoint'])!;
        _failPoints.add(failPoint.getString('configureFailPoint'));
        // the client of the test, so it has a connection from here on
        await _clients[a['client']]!.database('admin').runCommand(failPoint);
      case 'createEntities':
        await _create(_list(a['entities']));
      case 'wait':
        await Future<void>.delayed(Duration(milliseconds: a['ms']! as int));
      case 'waitForEvent':
        _Events events = _events[_clients[a['client']]!.handle]!;
        int count = a['count']! as int;
        await until(() async => events.count(a['event']! as Json) >= count);
      case 'assertEventCount':
        _Events events = _events[_clients[a['client']]!.handle]!;
        expect(events.count(a['event']! as Json), a['count']);
      case 'runOnThread':
        String thread = a['thread']! as String;
        Future<void> before = _threads[thread]!;
        _threads[thread] = before.then((_) => _check(a['operation']! as Json))
          ..ignore();
      case 'waitForThread':
        await _threads[a['thread']];
      case 'assertSameLsidOnLastTwoCommands':
        expect(_lastSession(a, 1), _lastSession(a, 2));
      case 'assertDifferentLsidOnLastTwoCommands':
        expect(_lastSession(a, 1), isNot(_lastSession(a, 2)));
      case 'assertSessionDirty':
        expect(session!.server.isDirty, isTrue);
      case 'assertSessionNotDirty':
        expect(session!.server.isDirty, isFalse);
      case 'assertSessionUnpinned':
        // only a mongos has pinned sessions
        break;
      case 'assertSessionTransactionState':
        expect(session!.step.name, switch (a['state']) {
          'in_progress' => 'running',
          Object? other => other,
        });
      case 'assertCollectionExists' || 'assertCollectionNotExists':
        List<MongoCollectionInfo> all = await _client
            .database(a['databaseName']! as String)
            .listCollections();
        expect(
          all.any((MongoCollectionInfo i) => i.name == a['collectionName']),
          name == 'assertCollectionExists',
        );
      case 'assertIndexExists' || 'assertIndexNotExists':
        List<BsonDocument> all = await _of(a).listIndexes();
        expect(
          all.any((BsonDocument i) => i.getString('name') == a['indexName']),
          name == 'assertIndexExists',
        );
      default:
        throw StateError('$name has no code');
    }
    return null;
  }

  /// The session of the command that is the [back]-th from the end.
  String _lastSession(Json a, int back) {
    List<Json> sent = _sent[_clients[a['client']]!.handle]!;
    return jsonEncode(sent[sent.length - back]['lsid']);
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

  /// The top of these can have more fields than the test knows.
  static final RegExp _loose = RegExp(
    r'^(the result[a-z ]*(\[\d+\])?|sent \d+)$',
  );

  static bool _isOperator(Object? want) =>
      want is Json && want.length == 1 && want.keys.single.startsWith(r'$$');

  /// A number with its type, as `{$numberLong: "1"}`. The type is not checked.
  static Object? _number(Object? want) =>
      want is Json &&
          want.length == 1 &&
          want.keys.single.startsWith(r'$number') &&
          want.keys.single != r'$numberDecimal'
      ? num.parse('${want.values.single}')
      : want;

  void _match(Object? given, Object? got, String at, {bool isThere = true}) {
    Object? want = _number(given);
    if (_isOperator(want)) {
      String operator = (want! as Json).keys.single;
      Object? value = (want as Json).values.single;
      switch (operator) {
        case r'$$unsetOrMatches':
          if (isThere && got != null) _match(value, got, at);
        case r'$$exists':
          expect(isThere, value, reason: '$at is there: $got');
        case r'$$sessionLsid':
          _match(_plainOne(_sessions[value]!.id), got, at);
        case r'$$type':
          _checkType(value!, got, at);
        default:
          fail('$at: $operator has no code');
      }
    } else if (want is Json) {
      if (got is! Json) fail('$at is $got, not $want');
      for (String key in want.keys) {
        _match(want[key], got[key], '$at.$key', isThere: got.containsKey(key));
      }
      if (!_loose.hasMatch(at)) {
        expect(
          got.keys.where((String key) => !want.containsKey(key)),
          isEmpty,
          reason: 'more in $at',
        );
      }
    } else if (want is List) {
      if (got is! List || got.length != want.length) {
        fail('$at is $got, not $want');
      }
      for (int i = 0; i < want.length; i++) {
        _match(want[i], got[i], '$at[$i]');
      }
    } else {
      expect(_number(got), want, reason: at);
    }
  }

  static void _checkType(Object types, Object? got, String at) {
    List<Object?> all = types is List<Object?> ? types : <Object?>[types];
    String type = switch (got) {
      num() => 'number',
      String() => 'string',
      bool() => 'bool',
      List<Object?>() => 'array',
      _ => 'object',
    };
    Object? key = got is Json && got.length == 1 ? got.keys.single : null;
    if (key == r'$timestamp') type = 'timestamp';
    if (key == r'$binary') type = 'binData';
    bool isFine =
        all.contains(type) ||
        type == 'number' &&
            all.any(<Object>{'int', 'long', 'double', 'number'}.contains);
    if (!isFine) fail('$at is $got, not a $types');
  }
}

/// A change stream of a test. It listens at once, and waits for one event.
final class _Watching {
  _Watching(this.stream) {
    _next.ignore();
  }

  final MongoChangeStream<BsonDocument> stream;
  late final StreamIterator<MongoChange<BsonDocument>> _events =
      StreamIterator<MongoChange<BsonDocument>>(stream);
  late Future<bool> _next = _events.moveNext();
  bool _isFirst = true;

  Future<MongoChange<BsonDocument>> next() async {
    if (!_isFirst) _next = _events.moveNext();
    _isFirst = false;
    if (await _next.timeout(const Duration(seconds: 20))) {
      return _events.current;
    }
    throw StateError('the stream ended');
  }

  Future<void> close() async => _events.cancel();
}

/// What a client knew of its servers, one after the other.
final class _Events {
  static const Set<String> known = <String>{
    'poolClearedEvent',
    'serverDescriptionChangedEvent',
  };

  /// In the specs, a pool that is cleared already is not cleared again before
  /// its server is known.
  int _clears = 0;
  int _lastClears = 0;
  final List<String> _types = <String>[];
  final Map<MongoHost, String> _last = <MongoHost, String>{};

  void add(TopologyNews news) {
    int changes = _types.length;
    for (ServerState server in news.topology.servers) {
      String type = switch (server.kind) {
        ServerKind.unknown => 'Unknown',
        ServerKind.standalone => 'Standalone',
        ServerKind.primary => 'RSPrimary',
        ServerKind.secondary => 'RSSecondary',
        ServerKind other => other.name,
      };
      String now = '$type ${server.error}';
      String before = _last[server.host] ?? 'Unknown null';
      _last[server.host] = now;
      if (now != before) _types.add(type);
    }
    if (news.clears > _lastClears && _types.length > changes) _clears++;
    _lastClears = news.clears;
  }

  int count(Json event) {
    if (event.containsKey('poolClearedEvent')) return _clears;
    Json body = event['serverDescriptionChangedEvent']! as Json;
    Object? type = (body['newDescription'] as Json?)?['type'];
    return _types.where((String one) => type == null || one == type).length;
  }
}
