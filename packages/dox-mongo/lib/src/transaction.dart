import 'dart:async';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// Puts a model back as it was before a write.
abstract interface class ModelUndo {
  void undo();
}

/// One run of the body of `Mongo.transaction()`. When the driver runs the body
/// again, that is a new one: a query that is left from the first run must not
/// join the second one.
///
/// The queries find it in their [Zone], so nobody has to pass it on.
final class TransactionRun {
  TransactionRun(this._connection, this.session);

  final String _connection;
  final MongoSession session;

  /// The body is done.
  bool _isOver = false;

  /// The first error. The server aborted the transaction then, or a part of the
  /// work is missing: it must not commit, also when the app caught the error.
  (Object, StackTrace)? _failure;

  /// The end of the last query in the line. Null: none runs.
  Future<void>? _last;

  final List<ModelUndo> _undo = <ModelUndo>[];

  bool _isCommitted = false;

  /// Those of `Mongo.afterCommit()`. Null: there are none, as in most runs.
  List<FutureOr<void> Function()>? _callbacks;

  static const Symbol _key = #doxMongoTransactions;

  /// The run for a query on [connection] that starts here. Null: there is none.
  static TransactionRun? of(String connection) => _all()?[connection];

  static Map<String, TransactionRun>? _all() =>
      Zone.current[_key] as Map<String, TransactionRun>?;

  /// Throws when a query can not be a part of this any more.
  void check() {
    if (_isOver) {
      throw const MongoException(
        'the transaction of this query has ended: await each query in '
        'Mongo.transaction()',
      );
    }
    if (_failure case (Object error, StackTrace stack)) {
      Error.throwWithStackTrace(error, stack);
    }
  }

  /// Runs [command] after the ones before it: a session has one command at a
  /// time. Without this, the second query of a `Future.wait()` can come to the
  /// server before the one that starts the transaction.
  Future<R> inTurn<R>(Future<R> Function(MongoSession session) command) async {
    check();
    Future<void>? before = _last;
    Completer<void> done = Completer<void>();
    Future<void> mine = _last = done.future;
    try {
      if (before != null) {
        await before;
        check();
      }
      return await command(session);
    } on MongoException catch (e, stack) {
      _failure ??= (e, stack);
      rethrow;
    } finally {
      if (identical(_last, mine)) _last = null;
      done.complete();
    }
  }

  /// The rows of [cursor], each batch in its turn.
  Stream<T> rows<T>(Stream<T> cursor) async* {
    StreamIterator<T> rows = StreamIterator<T>(cursor);
    try {
      while (await inTurn<bool>((_) => rows.moveNext())) {
        yield rows.current;
      }
    } finally {
      await rows.cancel();
    }
  }

  /// Runs [body] as the whole transaction.
  Future<R> run<R>(Future<R> Function() body) async {
    try {
      R result = await runZoned<Future<R>>(
        body,
        zoneValues: <Symbol, Map<String, TransactionRun>>{
          _key: <String, TransactionRun>{...?_all(), _connection: this},
        },
      );
      if (_last != null) {
        throw const MongoException(
          'a query still runs at the end of the transaction: await each query '
          'in Mongo.transaction()',
        );
      }
      check();
      // The body ended the transaction by itself. This throws after an abort:
      // the callbacks must not run then. A second commit changes nothing.
      if (_callbacks != null && !session.isInTransaction) {
        await session.commitTransaction();
      }
      return result;
    } on Object catch (e, stack) {
      // Only the outer body can help then. With the label, the driver would
      // run this one again and again.
      if (_isOuterFailed) {
        if (e is! MongoException || !e.hasLabel(MongoException.transient)) {
          rethrow;
        }
        Error.throwWithStackTrace(e.relabeled(const <String>[]), stack);
      }
      // The driver must see that the body can run again, also when the app made
      // another error of it.
      if (_failure case (MongoException error, StackTrace stack)
          when error.hasLabel(MongoException.transient)) {
        Error.throwWithStackTrace(error, stack);
      }
      rethrow;
    } finally {
      _isOver = true;
      // the commit or the abort must not overtake a query
      while (_last != null) {
        await _last;
      }
    }
  }

  /// This runs inside of a transaction of another connection, and that one has
  /// an error.
  bool get _isOuterFailed {
    for (TransactionRun run in _all()?.values ?? const <TransactionRun>[]) {
      if (run._failure != null && !run._isOver) return true;
    }
    return false;
  }

  /// Runs the [body] of a transaction inside of this one.
  Future<R> join<R>(Future<R> Function() body) async {
    check();
    try {
      return await body();
    } on Object catch (e, stack) {
      _failure ??= (e, stack);
      rethrow;
    }
  }

  void onUndo(ModelUndo undo) => _undo.add(undo);

  /// Runs [callback] after the commit, and never after an abort.
  ///
  /// A call can come late, from code that the body did not await. After the
  /// commit the callback then runs at once, outside of the transaction.
  Future<void> afterCommit(FutureOr<void> Function() callback) async {
    if (!_isCommitted) {
      (_callbacks ??= <FutureOr<void> Function()>[]).add(callback);
      return;
    }
    await runZoned<FutureOr<void>>(
      callback,
      zoneValues: <Symbol, Map<String, TransactionRun>>{
        _key: <String, TransactionRun>{
          for (MapEntry<String, TransactionRun> run in _all()!.entries)
            if (!run.value._isCommitted) run.key: run.value,
        },
      },
    );
  }

  /// It is committed. Gives the end of the callbacks, or null when there are
  /// none. Call it outside of the zone of the transaction: they run where this
  /// is called.
  ///
  /// A timer that the body started can keep this object, and must not keep the
  /// models and the callbacks.
  Future<void>? committed() {
    _isCommitted = true;
    _undo.clear();
    List<FutureOr<void> Function()>? callbacks = _callbacks;
    _callbacks = null;
    return callbacks == null ? null : _runAll(callbacks);
  }

  /// One after the other. All of them run, and then the first error comes out.
  static Future<void> _runAll(List<FutureOr<void> Function()> callbacks) async {
    (Object, StackTrace)? failure;
    for (FutureOr<void> Function() callback in callbacks) {
      try {
        await callback();
      } on Object catch (e, stack) {
        failure ??= (e, stack);
      }
    }
    if (failure case (Object error, StackTrace stack)) {
      // With the label, a transaction around this one would run its body again,
      // and so also the one that is committed.
      if (error is MongoException && error.hasLabel(MongoException.transient)) {
        error = error.relabeled(<String>[
          for (String label in error.labels)
            if (label != MongoException.transient) label,
        ]);
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  /// Nothing of this run is in the database.
  void undo() {
    for (ModelUndo undo in _undo.reversed) {
      undo.undo();
    }
    _undo.clear();
    _callbacks = null;
  }
}
