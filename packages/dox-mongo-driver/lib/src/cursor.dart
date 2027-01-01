import 'dart:async';
import 'dart:math';

import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/change.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/cursor_command.dart';
import 'package:dox_mongo_driver/src/engine/fields.dart';
import 'package:dox_mongo_driver/src/engine/retry_rules.dart';
import 'package:dox_mongo_driver/src/engine/server.dart';
import 'package:dox_mongo_driver/src/engine/session_state.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';

part 'change_stream.dart';

/// The rows of a `find` or an `aggregate`.
///
/// ```dart
/// await for (BsonDocument post in posts.find(filter)) { ... }
/// List<BsonDocument> all = await posts.find(filter).toList();
/// ```
///
/// The command runs when you listen, one time. The server gives the rows in
/// batches, and the next batch is read only when you took the rows of the last
/// one. Between two batches it holds no connection. Leave the loop, or cancel
/// the subscription, to close the cursor on the server.
///
/// [toList] is the fastest way to all rows.
final class MongoCursor<T> extends Stream<T> {
  /// For the driver. [first]: the command that opens the cursor.
  /// [session]: the one of the app.
  MongoCursor(
    this._cluster,
    SessionState? session,
    this._first,
    this._codec, {
    this._batchSize = 0,
    this._limit = 0,
    this._comment,
    this._token,
  }) : _session = session ?? SessionState(_cluster);

  final Cluster _cluster;

  /// All its commands must have the same one.
  final SessionState _session;

  /// Where it is open. Null until the first rows.
  MongoServer? _server;
  final BsonCodec<T> _codec;
  final int _batchSize;

  /// 0: no limit.
  final int _limit;
  final String? _comment;
  final MongoCancelToken? _token;

  /// Null after the start.
  CursorCommand<T>? _first;

  /// The one that has no answer yet.
  CursorCommand<T>? _running;

  /// The cursor on the server. 0: there is none (any more).
  int _id = 0;
  String _namespace = '';

  /// The client closed before the last row: the next batch is an error.
  bool _isCut = false;

  /// How many rows came, for the [_limit].
  int _count = 0;

  /// The batches with no row that came at once, one after the other.
  int _empty = 0;

  /// A good server never sends this many. Before an empty batch of a change
  /// stream it waits for new rows, so those do not count.
  static const int _maxEmpty = 100;
  int get _atOnceMs => 10;

  // ---- batches ----

  /// The cursors that are open on a server, for [closeAll].
  static final Set<MongoCursor<Object?>> _open = <MongoCursor<Object?>>{};

  /// Closes the cursors of [cluster]: else the servers keep each one for 10
  /// minutes.
  static void closeAll(Cluster cluster) {
    for (MongoCursor<Object?> cursor in _open.toList()) {
      if (!identical(cursor._cluster, cluster)) continue;
      if (cursor._running != null) {
        cursor._interrupt();
        continue;
      }
      cursor
        .._isCut = true
        .._kill();
    }
  }

  /// The client closes while this one waits for rows. It gets them, and closes
  /// then: see [_fetch].
  void _interrupt() {}

  CursorCommand<T> _next() {
    CursorCommand<T>? first = _first;
    if (first != null) {
      _first = null;
      return first..session = _session;
    }
    CursorCommand<T> command = CursorCommand<T>(_codec, Concern.none, _token)
      ..session = _session
      ..onlyAt = _server;
    _start(command, 'getMore', BsonInt64(_id));
    BsonWriter out = command.message..writeString('collection', _collection);
    int size = _batchSize;
    int left = _limit - _count;
    if (_limit != 0 && (size == 0 || size > left)) size = left;
    if (size != 0) out.writeInt('batchSize', size);
    if (_comment != null) out.writeString('comment', _comment);
    _finish(command);
    return command;
  }

  /// Adds more fields to a `getMore`.
  void _finish(Command<Object?> next) {}

  /// A good [batch] came.
  void _took(Batch<T> batch) {}

  /// A command on the collection that the server named. It can be another one
  /// than that of the first command.
  void _start(Command<Object?> command, String name, BsonValue target) =>
      command.start(
        _namespace.substring(0, _namespace.indexOf('.')),
        name,
        target,
      );

  String get _collection => _namespace.substring(_namespace.indexOf('.') + 1);

  /// Of the row that comes after the last batch: nobody can read it.
  Object? _rowError;
  StackTrace? _rowStack;

  void _checkRows() {
    if (_rowError case Object error) {
      Error.throwWithStackTrace(error, _rowStack!);
    }
  }

  /// The next rows. There are more when [_id] is not 0 after it. Call
  /// [_checkRows] when they are used.
  Future<List<T>> _fetch() async {
    _cluster.enter();
    try {
      CursorCommand<T> command = _running = _next();
      Stopwatch time = Stopwatch()..start();
      Batch<T> batch = await _cluster.run(command);
      _server = command.server;
      if (!batch.namespace.contains('.')) {
        throw const MongoException('the cursor has a bad namespace');
      }
      _id = batch.cursor;
      _namespace = batch.namespace;
      if (batch.error != null) {
        _rowError = batch.error;
        _rowStack = batch.stack;
        _kill();
        return batch.rows;
      }
      _took(batch);
      List<T> rows = batch.rows;
      _count += rows.length;
      _empty = rows.isEmpty && time.elapsedMilliseconds < _atOnceMs
          ? _empty + 1
          : 0;
      if (_empty > _maxEmpty) {
        throw const MongoException('the cursor gives no rows, and has no end');
      }
      // the server can keep a cursor that is at its limit
      if (_limit != 0 && _count >= _limit) _kill();
      if (_cluster.isClosed && _id != 0) {
        _isCut = true;
        _kill();
      }
      _id == 0 ? _ended() : _open.add(this);
      return rows;
    } on Object catch (error) {
      _failed(error);
      rethrow;
    } finally {
      _running = null;
      _cluster.exit();
    }
  }

  /// A command of it ended with [error].
  void _failed(Object error) => _kill();

  /// Closes the cursor on the server. Nobody waits for the answer: after an
  /// error the server closes it by itself, but later.
  ///
  /// [goesOn]: another cursor comes, in the same session.
  void _kill({bool goesOn = false}) {
    int id = _id;
    goesOn ? _open.remove(this) : _ended();
    if (id == 0) return;
    _id = 0;
    DocumentCommand command = DocumentCommand(Concern.none, null)
      ..hasSession = false
      ..onlyAt = _server;
    _start(command, 'killCursors', BsonString(_collection));
    command.message
      ..startArray('cursors')
      ..writeValue(null, BsonInt64(id))
      ..end();
    _cluster.runShort(command).ignore();
  }

  /// No more rows come from the server.
  void _ended() {
    _open.remove(this);
    if (!_session.isOfApp) _session.end();
  }

  bool get _hasMore => _id != 0 || _isCut;

  // ---- the stream ----

  // With [sync], a listener that is not paused gets each row at once. Else the
  // rest of the batch waits in the controller.
  late final StreamController<T> _rows = StreamController<T>(
    sync: true,
    onListen: _run,
    onResume: _resume,
    onCancel: _leave,
  );

  /// The listener is gone.
  bool _isLeft = false;

  /// The listener took all rows while it was paused, see [_resume].
  bool _waits = false;

  @override
  StreamSubscription<T> listen(
    void Function(T row)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (!_rows.hasListener) _checkNew();
    return _out.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  /// What the listener gets.
  Stream<T> get _out => _rows.stream;

  void _checkNew() {
    if (_first != null && !_rows.hasListener) return;
    throw StateError('A cursor can be read only once');
  }

  /// All rows. Each batch goes into the list as it is.
  @override
  Future<List<T>> toList() async {
    _checkNew();
    List<T> all = await _fetch();
    while (_hasMore) {
      all.addAll(await _fetch());
    }
    _checkRows();
    return all;
  }

  Future<void> _run() async {
    try {
      do {
        List<T> rows = await _fetch();
        if (_isLeft) return _kill();
        for (T row in rows) {
          _rows.add(row);
          // [_leave] closed the cursor
          if (_isLeft) return;
        }
        _checkRows();
        if (_rows.isPaused && _hasMore) {
          _waits = true;
          return;
        }
      } while (_hasMore);
    } on Object catch (error, stack) {
      if (_isLeft) return;
      _rows.addError(error, stack);
    }
    unawaited(_rows.close());
  }

  /// The listener took the whole batch: the controller calls this only then.
  void _resume() {
    if (!_waits) return;
    _waits = false;
    unawaited(_run());
  }

  void _leave() {
    _isLeft = true;
    CursorCommand<T>? running = _running;
    // Its [_fetch] then closes the cursor.
    running == null ? _kill() : running.cancel();
  }
}
