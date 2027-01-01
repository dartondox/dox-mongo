part of 'cursor.dart';

/// What a [MongoChangeStream] looks at, and from where on.
final class WatchOptions {
  WatchOptions({
    required List<BsonWritable> pipeline,
    this.fullDocument,
    this.fullDocumentBeforeChange,
    this.startAfter,
    this.startAtOperationTime,
    this.maxAwaitTime,
    this.batchSize = 0,
    this.comment,
    this.cancelToken,
    this.isForAll = false,
  }) : _pipeline = <BsonDocument>[
         for (BsonWritable stage in pipeline) _copy(stage),
       ] {
    if (batchSize < 0) {
      throw ArgumentError.value(batchSize, 'batchSize', 'Must not be < 0');
    }
    if (maxAwaitTime case Duration time when time.inMilliseconds < 1) {
      throw ArgumentError.value(time, 'maxAwaitTime', 'Must be at least 1 ms');
    }
  }

  /// A copy: the stream can send it again much later.
  final List<BsonDocument> _pipeline;
  final MongoFullDocument? fullDocument;
  final MongoFullDocumentBeforeChange? fullDocumentBeforeChange;
  final BsonDocument? startAfter;
  final BsonTimestamp? startAtOperationTime;
  final Duration? maxAwaitTime;
  final int batchSize;
  final String? comment;
  final MongoCancelToken? cancelToken;

  /// For all databases.
  final bool isForAll;

  static BsonDocument _copy(BsonWritable stage) {
    BsonWriter out = BsonWriter(256)..startDocument();
    stage.writeFields(out);
    out.end();
    return BsonDocument.fromBytes(out.toBytes());
  }
}

/// The changes in a collection, a database or all databases, as they happen.
/// See `MongoCollection.watch`.
///
/// ```dart
/// await for (MongoChange<BsonDocument> change in posts.watch()) {
///   print('${change.operationType.name} ${change.documentKey}');
/// }
/// ```
///
/// It starts when you listen, one time. It has no end, until you cancel the
/// subscription or close the client, or until the collection is dropped.
///
/// When the connection breaks or the primary changes, it goes on by itself: each
/// event comes one time and in its order. An error ends the stream, and the app
/// can go on with a new one from the [resumeToken].
///
/// A paused listener gets no new events from the server. They wait there, as
/// long as its log (the oplog) goes back.
final class MongoChangeStream<T> extends MongoCursor<MongoChange<T>> {
  /// For the driver. An app has `watch`.
  MongoChangeStream(
    Cluster cluster,
    SessionState? session,
    this._database,
    this._target,
    BsonCodec<T> codec,
    this._options,
  ) : _resumeToken = _options.startAfter,
      super(
        cluster,
        session,
        null,
        ChangeReader<T>(codec),
        batchSize: _options.batchSize,
        comment: _options.comment,
        token: _options.cancelToken,
      ) {
    _first = _aggregate(isResume: false);
    _ready.future.ignore();
  }

  final String _database;
  final BsonValue _target;
  final WatchOptions _options;

  // ---- start and resume ----

  final Completer<void> _ready = Completer<void>();

  /// Ends when the stream is open on the server: from then on it misses no
  /// change. Listen first, then wait for this, and then read the documents that
  /// are there already.
  ///
  /// It fails when the stream can not open.
  Future<void> get ready => _ready.future;

  /// The stream gave an event.
  bool _hasGiven = false;

  /// The resumes one after the other, with no good `getMore` between.
  int _resumes = 0;

  CursorCommand<MongoChange<T>> _aggregate({required bool isResume}) {
    CursorCommand<MongoChange<T>> command =
        CursorCommand<MongoChange<T>>(_codec, Concern.read, _token)
          ..retry = Retry.read
          ..onCancel = _stop
          ..start(_database, 'aggregate', _target);
    BsonWriter out = command.message
      ..startArray('pipeline')
      ..startDocument()
      ..startDocument(r'$changeStream');
    BsonDocument? resumeAfter;
    BsonDocument? startAfter = _options.startAfter;
    BsonTimestamp? startAt = _options.startAtOperationTime;
    if (isResume) {
      // the server wants a startAfter as long as it gave no event: the token
      // can be that of an invalidate
      bool isStart = startAfter != null && !_hasGiven;
      startAfter = isStart ? _resumeToken : null;
      resumeAfter = isStart ? null : _resumeToken;
      startAt = null;
    }
    Fields.optionalDocument(out, 'resumeAfter', resumeAfter);
    Fields.optionalDocument(out, 'startAfter', startAfter);
    if (startAt != null) out.writeTimestamp('startAtOperationTime', startAt);
    String? full = _options.fullDocument?.name;
    if (full != null) out.writeString('fullDocument', full);
    String? before = _options.fullDocumentBeforeChange?.name;
    if (before != null) out.writeString('fullDocumentBeforeChange', before);
    if (_options.isForAll) out.writeBool('allChangesForCluster', true);
    out
      ..end()
      ..end();
    for (BsonDocument stage in _options._pipeline) {
      out.writeDocument(null, stage);
    }
    out
      ..end()
      ..startDocument('cursor');
    if (_batchSize != 0) out.writeInt('batchSize', _batchSize);
    out.end();
    if (_comment != null) out.writeString('comment', _comment);
    return command;
  }

  static const int _cursorNotFound = 43;

  /// The one retry code that needs the label: a test of the spec wants that.
  static const int _hostUnreachable = 6;
  static const String _resumable = 'ResumableChangeStreamError';

  /// The rules of the spec `change-streams`, and the codes of a retry: a primary
  /// that shuts down refuses the login of a new connection, which never has the
  /// label, and MongoDB 9.0 leaves it out at a step-down. What the driver could
  /// not read is no reason: it would be the same again.
  static bool _isResumable(Object error) => switch (error) {
    MongoConnectionException() || MongoTimeoutException() => true,
    MongoServerException(:int code) =>
      code == _cursorNotFound ||
          error.hasLabel(_resumable) ||
          code != _hostUnreachable && RetryRules.readCodes.contains(code),
    _ => false,
  };

  /// Only an error of a `getMore`: then there is a cursor.
  @override
  void _failed(Object error) {
    bool resumes =
        _id != 0 && !_isLeft && !_cluster.isClosed && _isResumable(error);
    _kill(goesOn: resumes);
    if (resumes) _first = _aggregate(isResume: true);
  }

  /// A server that opens the stream and then breaks it at once must not get a
  /// new one without a pause.
  Future<void> _pause() async {
    if (++_resumes < 2) return;
    await Future<void>.delayed(
      Duration(milliseconds: min(50 << min(_resumes, 4), 500)),
    );
    if (_isLeft) throw const MongoCancelledException();
  }

  @override
  Future<List<MongoChange<T>>> _fetch() async {
    bool isOpen = _ready.isCompleted;
    _cluster.enter();
    try {
      while (true) {
        bool isNext = _first == null;
        try {
          if (_cluster.isClosed && isOpen) return _closed();
          List<MongoChange<T>> rows = await super._fetch();
          if (isNext) _resumes = 0;
          if (!_ready.isCompleted) _ready.complete();
          return rows;
        } on Object catch (error, stack) {
          if (_first == null) {
            if (_cluster.isClosed && isOpen) return _closed();
            if (!_ready.isCompleted) _ready.completeError(error, stack);
            rethrow;
          }
        }
        await _pause();
      }
    } finally {
      _cluster.exit();
    }
  }

  /// The app closed the client. That is the usual end, and no error.
  List<MongoChange<T>> _closed() {
    _kill();
    _isCut = false;
    return <MongoChange<T>>[];
  }

  // ---- the wait for changes ----

  /// The server waits for one second when it gets no time. That must be over
  /// before the time of the command is.
  Duration? get _wait {
    Duration? wait = _options.maxAwaitTime;
    Duration limit = _cluster.requestTimeout;
    if (wait != null) {
      if (wait < limit) return wait;
      throw const MongoException(
        'the maxAwaitTime must be shorter than the requestTimeout of the client',
      );
    }
    return limit.inSeconds < 2 ? limit ~/ 2 : null;
  }

  @override
  void _finish(Command<Object?> next) {
    next.waitsForChange = true;
    Duration? wait = _wait;
    if (wait == null) return;
    next.message.writeInt('maxTimeMS', max(1, wait.inMilliseconds));
  }

  @override
  int get _atOnceMs => min(super._atOnceMs, _wait?.inMilliseconds ?? 1000);

  @override
  void _interrupt() => _running?.cancel();

  /// A cancel of the first command can leave a cursor on the server that nobody
  /// knows. It has an answer soon, and then [_run] closes the cursor.
  @override
  void _leave() {
    if (_isLeft) return;
    CursorCommand<MongoChange<T>>? running = _running;
    if (running == null || _id != 0 || running.sentOn == null) {
      return super._leave();
    }
    _isLeft = true;
    Timer limit = Timer(Cluster.shortLimit, _giveUp);
    running.done.future.whenComplete(limit.cancel).ignore();
  }

  void _giveUp() => _running
    ?..onCancel = null
    ..cancel();

  /// The token of the app stops an `aggregate`. The listener gets its error now,
  /// and the command goes on as in [_leave].
  bool _stop() {
    if (_running?.sentOn == null) return false;
    if (_isLeft) return true;
    _leave();
    const MongoCancelledException error = MongoCancelledException();
    if (!_ready.isCompleted) _ready.completeError(error);
    _rows.addError(error);
    unawaited(_rows.close());
    return true;
  }

  // ---- the resume token ----

  BsonDocument? _resumeToken;

  /// The last event of the batch, and the token for after the batch: it is newer
  /// than that of the event when the server looked at other changes after it.
  MongoChange<T>? _last;
  BsonDocument? _batchToken;

  /// Where the stream is: a new one with `startAfter: resumeToken` goes on after
  /// the last event that the listener got. Null before the stream is open.
  ///
  /// When an event can not be read, eg. by the codec, the stream ends with the
  /// error, and this is the token of that event: a new stream goes on after it.
  ///
  /// Keep this one, and not only that of the events: it also moves on while no
  /// event comes, and the server forgets a place that is too old. To store it as
  /// text, use [BsonDocument.toExtendedJson].
  BsonDocument? get resumeToken => _resumeToken;

  @override
  void _took(Batch<MongoChange<T>> batch) {
    BsonDocument? token = batch.resumeToken;
    // without it, a resume could lose events
    if (token == null) {
      throw const MongoException('the server gave no resume token');
    }
    if (batch.rows.isEmpty) {
      _resumeToken = token;
    } else {
      _last = batch.rows.last;
      _batchToken = token;
    }
  }

  /// The listener gets [change] now. Not before: it can be paused, and the token
  /// must not be that of an event that it does not have.
  MongoChange<T> _give(MongoChange<T> change) {
    _hasGiven = true;
    _resumeToken = identical(change, _last) ? _batchToken : change.resumeToken;
    return change;
  }

  @override
  late final Stream<MongoChange<T>> _out = _rows.stream
      .map(_give)
      .handleError(_tell);

  /// The listener gets [error] now. When it is that of an event, the stream is
  /// after this event: else each new stream would end at the same place.
  void _tell(Object error, StackTrace stack) {
    if (identical(error, _rowError)) {
      _resumeToken = (_codec as ChangeReader<T>).token ?? _resumeToken;
    }
    Error.throwWithStackTrace(error, stack);
  }

  @override
  Future<List<MongoChange<T>>> toList() async {
    _checkNew();
    return _out.toList();
  }
}
