import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/runner.dart';
import 'package:dox_mongo_driver/src/engine/session_state.dart';
import 'package:dox_mongo_driver/src/engine/write_command.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/results.dart';
import 'package:dox_mongo_driver/src/writes.dart';

/// One `bulkWrite`: it puts the writes into as few commands as possible, and
/// adds up their answers. All other writes go through it too.
final class Bulk<T> {
  Bulk(
    this._runner,
    this._collection,
    this._codec,
    List<MongoWrite<T>> writes, {
    required this._ordered,
    this._comment,
    this._token,
  }) : _writes = List<MongoWrite<T>>.of(writes, growable: false),
       _places = _ordered || writes.length == 1 ? null : _byKind(writes);

  final Runner _runner;
  final String _collection;
  final BsonCodec<T> _codec;

  /// A copy: the app can change its list while this runs.
  final List<MongoWrite<T>> _writes;
  final bool _ordered;
  final String? _comment;
  final MongoCancelToken? _token;

  /// The order of the writes when the app does not care: those of one kind go
  /// together, as a command has only one kind. Null: as they are.
  final List<int>? _places;

  static List<int> _byKind(List<MongoWrite<Object?>> writes) => <int>[
    for (WriteKind kind in WriteKind.values)
      for (int i = 0; i < writes.length; i++)
        if (writes[i].kind == kind) i,
  ];

  /// The place in the list of the app.
  int _placeOf(int at) => _places?[at] ?? at;

  final List<BsonValue> _ids = <BsonValue>[];
  int _matched = 0;
  int _modified = 0;
  int _deleted = 0;
  final List<MongoUpsert> _upserts = <MongoUpsert>[];
  final List<MongoWriteError> _errors = <MongoWriteError>[];
  MongoWriteConcernError? _concernError;
  List<String> _labels = const <String>[];

  /// Throws a [MongoWriteException] when one of the writes failed. Another
  /// error, eg. of the connection, ends it. When commands were done before, it
  /// comes as the cause of a [MongoBulkException].
  Future<MongoBulkResult> run() async {
    if (_writes.isEmpty) {
      throw ArgumentError('There must be at least one write');
    }
    int? transaction = _runner.enter();
    int at = 0;
    while (at < _writes.length) {
      WriteCommand command;
      try {
        if (_runner.enter() != transaction) throw SessionState.isOver;
        command = _next(at);
        _addUp(await _runner.run(command), at);
      } on Object catch (e, stack) {
        if (at == 0) rethrow;
        Error.throwWithStackTrace(
          MongoBulkException(
            cause: e,
            result: _result,
            errors: _errors,
            concernError: _concernError,
          ),
          stack,
        );
      }
      if (_ordered && _errors.isNotEmpty) break;
      at += command.count;
    }
    if (_errors.isEmpty && _concernError == null) return _result;
    throw MongoWriteException(
      errors: _errors,
      concernError: _concernError,
      result: _result,
      labels: _labels,
    );
  }

  MongoBulkResult get _result => MongoBulkResult(
    insertedIds: _ids,
    matchedCount: _matched,
    modifiedCount: _modified,
    deletedCount: _deleted,
    upserts: _upserts,
  );

  /// The command with the writes from [at] on.
  WriteCommand _next(int at) {
    WriteKind kind = _writes[_placeOf(at)].kind;
    WriteCommand command = WriteCommand(kind, _runner.cluster.limits, _token);
    for (int i = at; i < _writes.length; i++) {
      MongoWrite<T> write = _writes[_placeOf(i)];
      if (write.kind != kind || !command.add<T>(write, _codec)) break;
    }
    return command..target(
      _runner.database,
      _collection,
      ordered: _ordered,
      comment: _comment,
    );
  }

  void _addUp(WriteCommand done, int at) {
    for (MongoWriteError error in done.errors) {
      _errors.add(
        MongoWriteError(
          index: _placeOf(at + error.index),
          code: error.code,
          message: error.message,
          details: error.details,
        ),
      );
    }
    _concernError ??= done.concernError;
    if (done.labels.isNotEmpty) _labels = done.labels;
    switch (done.writes) {
      case WriteKind.insert:
        _addIds(done);
      case WriteKind.update:
        _matched += done.matched - done.upserts.length;
        _modified += done.modified;
        for (MongoUpsert upsert in done.upserts) {
          _upserts.add(MongoUpsert(_placeOf(at + upsert.index), upsert.id));
        }
      case WriteKind.delete:
        _deleted += done.matched;
    }
  }

  /// Only those of the documents that are there now.
  void _addIds(WriteCommand done) {
    if (done.errors.isEmpty) {
      _ids.addAll(done.ids);
      return;
    }
    Set<int> failed = <int>{
      for (MongoWriteError error in done.errors) error.index,
    };
    int end = _ordered ? done.errors.first.index : done.ids.length;
    for (int i = 0; i < end; i++) {
      if (!failed.contains(i)) _ids.add(done.ids[i]);
    }
  }
}
