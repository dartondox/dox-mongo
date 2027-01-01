import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_mongo_driver/src/bson/bson.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/cursor_command.dart';
import 'package:dox_mongo_driver/src/engine/server_session.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';

/// Where a transaction is. [starting]: no command went out yet, so the server
/// does not know it.
enum TransactionStep { none, starting, running, committed, aborted }

/// What a session of the app and the commands in it share, with the rules of
/// the MongoDB specs `sessions`, `causal-consistency` and `transactions`.
///
/// A cursor has one too, as all its commands need the same server session.
final class SessionState {
  SessionState(this.cluster, {this.isOfApp = false, this.isCausal = false});

  final Cluster cluster;

  /// The app made it. Else a cursor did.
  final bool isOfApp;

  /// Each read sees the writes before it, also on another server.
  final bool isCausal;

  bool isEnded = false;
  ServerSession? _server;

  /// Taken at the first command, so a session that nobody uses costs nothing.
  ServerSession get server => _server ??= cluster.takeSession(Timeline.now);

  /// The newest times that its answers had.
  ClusterTime? clusterTime;
  BsonTimestamp? operationTime;

  /// The [server] is not of this one any more. It stays here for its id.
  bool _isGiven = false;

  /// See [next]. A command that still waits must not go out: its number would
  /// end the transaction that runs now.
  bool hasNext = false;

  /// The commands of a session of the app that have no end yet.
  int _running = 0;

  void began() => _running++;

  void finished() {
    _running--;
    if (isEnded) _give();
  }

  void end() {
    if (isEnded) return;
    isEnded = true;
    _give();
  }

  /// Not while a command uses it: that one can take a number after the next
  /// session did, and the server refuses the lower one.
  void _give() {
    ServerSession? server = _server;
    if (server == null || _running > 0 || _isGiven) return;
    _isGiven = true;
    cluster.giveSession(server);
  }

  /// Ends this one, and gives another one that goes on after it. A command that
  /// an earlier run of a transaction left behind has this one, so it can not
  /// get into the next run.
  SessionState next() {
    SessionState next =
        SessionState(cluster, isOfApp: isOfApp, isCausal: isCausal)
          ..clusterTime = clusterTime
          ..operationTime = operationTime;
    // the app can have ended it
    if (!isEnded) {
      next._server = _server;
      isEnded = _isGiven = true;
    }
    hasNext = true;
    return next;
  }

  static const MongoException hasEnded = MongoException(
    'the session has ended',
  );

  /// Throws when a command of [other] can not use it.
  void check(Cluster other) {
    if (isEnded) throw hasEnded;
    if (!identical(cluster, other)) {
      throw const MongoException('the session is of another client');
    }
  }

  void sawCluster(ClusterTime? time) =>
      clusterTime = ClusterTime.newer(clusterTime, time);

  void sawOperation(BsonTimestamp time) {
    BsonTimestamp? known = operationTime;
    if (known == null || ClusterTime.compare(time, known) > 0) {
      operationTime = time;
    }
  }

  // ---- transactions ----

  TransactionStep step = TransactionStep.none;

  /// The `txnNumber` of the transaction that runs, or that ended last.
  int _number = 0;

  /// Of the transaction that runs, or that ended last. Null: the defaults of
  /// the client.
  String? readConcernLevel;
  WriteConcern? _writeConcern;
  Duration? _maxCommitTime;

  /// The last commit sent nothing, as there was no command.
  bool _wasEmpty = false;

  /// The commit ran before, so a server can have it already.
  bool _commitsAgain = false;

  bool get isInTransaction =>
      step == TransactionStep.starting || step == TransactionStep.running;

  void start({
    String? readConcernLevel,
    WriteConcern? writeConcern,
    Duration? maxCommitTime,
  }) {
    check(cluster);
    if (isInTransaction) {
      throw const MongoException('Transaction already in progress');
    }
    _mustNotEnd();
    if ((writeConcern ?? cluster.writeConcern)?.nodes == 0) {
      throw const MongoException(
        'transactions do not support unacknowledged write concerns',
      );
    }
    this.readConcernLevel = readConcernLevel;
    _writeConcern = writeConcern;
    _maxCommitTime = maxCommitTime;
    _commitsAgain = false;
    _number = ++server.number;
    step = TransactionStep.starting;
  }

  /// The write concern of a commit or an abort. [isRetry]: the server can have
  /// done it already. Then it must wait for most of the servers: else a new primary can say that
  /// it is done, and lose it.
  WriteConcern endConcern(WriteConcern ofClient, {required bool isRetry}) {
    WriteConcern concern = _writeConcern ?? ofClient;
    bool isCommit = step == TransactionStep.committed;
    if (!isCommit || !isRetry && !_commitsAgain) return concern;
    return WriteConcern(
      tag: 'majority',
      timeout: concern.timeout ?? const Duration(seconds: 10),
      journal: concern.journal,
    );
  }

  Future<void> commit() async {
    check(cluster);
    switch (step) {
      case TransactionStep.none:
        throw const MongoException('No transaction started');
      case TransactionStep.aborted:
        throw const MongoException(
          'Cannot call commitTransaction after calling abortTransaction',
        );
      case TransactionStep.committed when _wasEmpty:
        return;
      case TransactionStep.starting:
        _wasEmpty = true;
        step = TransactionStep.committed;
        return;
      case TransactionStep.committed:
        _commitsAgain = true;
      case TransactionStep.running:
        _wasEmpty = false;
        step = TransactionStep.committed;
    }
    await _end('commitTransaction', _maxCommitTime);
  }

  Future<void> abort() async {
    check(cluster);
    switch (step) {
      case TransactionStep.none:
        throw const MongoException('No transaction started');
      case TransactionStep.committed:
        throw const MongoException(
          'Cannot call abortTransaction after calling commitTransaction',
        );
      case TransactionStep.aborted:
        throw const MongoException('Cannot call abortTransaction twice');
      case TransactionStep.starting:
        step = TransactionStep.aborted;
        return;
      case TransactionStep.running:
        step = TransactionStep.aborted;
    }
    try {
      await _end('abortTransaction', null);
    } on MongoException {
      // the server ends it by itself, a bit later
    }
  }

  /// The commits and aborts that have no answer yet.
  int _ending = 0;

  /// Another command now would be outside of the transaction, and a retry of the
  /// commit would not know any more what it is.
  void _mustNotEnd() {
    if (_ending == 0) return;
    throw const MongoException(
      'the transaction is not over yet: wait for its commit or abort',
    );
  }

  Future<void> _end(String name, Duration? maxTime) async {
    ChangeCommand<void> command = ChangeCommand<void>(null, Concern.none)
      ..session = this
      ..transaction = _number
      ..retry = Retry.end
      ..isCommit = step == TransactionStep.committed
      ..start('admin', name, BsonInt32(1));
    if (maxTime != null) {
      command.message.writeInt(
        'maxTimeMS',
        (maxTime.inMicroseconds + 999) ~/ 1000,
      );
    }
    _ending++;
    try {
      await cluster.run(command);
    } finally {
      _ending--;
    }
  }

  /// The number of the transaction for a command that the app calls now. Null:
  /// there is none, and the command comes after the last one.
  int? enter() {
    if (isInTransaction) return _number;
    _mustNotEnd();
    step = TransactionStep.none;
    return null;
  }

  /// Throws when the transaction [number] is over. A command can wait for a
  /// connection for that long, when the app does not wait for the command.
  ///
  /// [isEnd]: it is the commit or the abort itself.
  void mustHave(int number, {required bool isEnd}) {
    if (number != _number || !isEnd && !isInTransaction) {
      throw isOver;
    }
  }

  static const MongoException isOver = MongoException(
    'the transaction ended before the command went out',
  );

  // ---- a transaction that runs again ----

  static const Duration _limit = Duration(seconds: 120);
  static final Random _random = Random();

  static const int _maxTimeExpired = 50;

  static Future<void> _pause(
    int attempt,
    Stopwatch time,
    MongoException last,
  ) async {
    double most = min(5 * pow(1.5, attempt).toDouble(), 500);
    Duration wait = Duration(
      microseconds: (_random.nextDouble() * most * 1000).round(),
    );
    if (time.elapsed + wait >= _limit) throw _tooLate(last);
    await Future<void>.delayed(wait);
  }

  static MongoException _tooLate(MongoException last) => MongoTimeoutException(
    'the transaction did not work in ${_limit.inSeconds} s: ${last.message}',
    labels: last.labels,
    cause: last,
  );

  /// Runs [body] in a transaction until it is committed, see
  /// `MongoClient.transaction`. [start]: starts one, and gives its session.
  static Future<R> repeat<R>(
    SessionState Function() start,
    Future<R> Function() body,
  ) async {
    Stopwatch time = Stopwatch()..start();
    MongoException? last;
    for (int attempt = 0; ; attempt++) {
      if (last != null) await _pause(attempt, time, last);
      SessionState state = start();
      R result;
      try {
        result = await body();
      } on Object catch (e) {
        if (state.isInTransaction) await state.abort();
        if (e is! MongoException || !e.hasLabel(MongoException.transient)) {
          rethrow;
        }
        if (time.elapsed >= _limit) throw _tooLate(e);
        last = e;
        continue;
      }
      // the body can end it itself
      if (!state.isInTransaction) return result;
      last = await state._commitOrFail(time);
      if (last == null) return result;
    }
  }

  /// Null: it is committed. Else the whole transaction must run again.
  Future<MongoException?> _commitOrFail(Stopwatch time) async {
    while (true) {
      try {
        await commit();
        return null;
      } on MongoException catch (e) {
        bool isUnknown =
            e.hasLabel(MongoException.unknownCommit) &&
            !(e is MongoServerException && e.code == _maxTimeExpired);
        if (isUnknown) {
          if (time.elapsed >= _limit) throw _tooLate(e);
        } else if (e.hasLabel(MongoException.transient)) {
          return e;
        } else {
          rethrow;
        }
      }
    }
  }
}

/// The time of a replica set. Each answer has it, and each command gives the
/// newest one on, so that all servers know it.
///
/// It stays as the bytes of the server: most answers have the time that is
/// known already, and nobody reads the rest of it.
final class ClusterTime {
  ClusterTime._(this.field, this._time);

  /// A field of a command: the type, the name and the document.
  final Uint8List field;

  /// The seconds are the high half, so a later time is a bigger number.
  final int _time;

  static final Uint8List _name = ascii.encode('\x03\$clusterTime\x00');

  /// The start of the document after its length: the time is its first field.
  static final Uint8List _first = ascii.encode('\x11clusterTime\x00');

  /// The length, [_first] and the time.
  static const int _least = 4 + 13 + 8;

  factory ClusterTime._of(Uint8List b, ByteData d, int at, int time) {
    int length = d.getInt32(at, Endian.little);
    int start = _name.length;
    Uint8List field = Uint8List(start + length)
      ..setRange(0, start, _name)
      ..setRange(start, start + length, b, at);
    return ClusterTime._(field, time);
  }

  /// Null when [document] has no time.
  static ClusterTime? of(BsonDocument document) {
    BsonValue? time = document['clusterTime'];
    if (time is! BsonTimestamp) return null;
    Uint8List bytes = document.toBytes();
    return ClusterTime._of(
      bytes,
      ByteData.sublistView(bytes),
      0,
      time.seconds << 32 | time.increment,
    );
  }

  /// Reads the one of an answer. Gives [known] when that one is not older.
  static ClusterTime? read(BsonReader reader, ClusterTime? known) {
    int at = BsonRaw.skipDocument(reader);
    Uint8List b = BsonRaw.bytesOf(reader);
    ByteData d = BsonRaw.dataOf(reader);
    Uint8List first = _first;
    bool isUsual = d.getInt32(at, Endian.little) > _least;
    for (int i = 0; isUsual && i < first.length; i++) {
      isUsual = b[at + 4 + i] == first[i];
    }
    if (!isUsual) {
      ClusterTime? time = of(
        BsonDocument.fromBytes(
          Uint8List.sublistView(b, at, at + d.getInt32(at, Endian.little)),
        ),
      );
      return newer(known, time);
    }
    int time = d.getInt64(at + 4 + first.length, Endian.little);
    return known == null || _isAfter(time, known._time)
        ? ClusterTime._of(b, d, at, time)
        : known;
  }

  /// Without a sign: the seconds need all 32 bits after 2038.
  @pragma('vm:prefer-inline')
  static bool _isAfter(int a, int b) =>
      a ^ -0x8000000000000000 > b ^ -0x8000000000000000;

  BsonDocument get document =>
      BsonDocument.fromBytes(Uint8List.sublistView(field, _name.length));

  static int compare(BsonTimestamp a, BsonTimestamp b) => a.seconds == b.seconds
      ? a.increment - b.increment
      : a.seconds - b.seconds;

  static ClusterTime? newer(ClusterTime? a, ClusterTime? b) =>
      b != null && (a == null || _isAfter(b._time, a._time)) ? b : a;
}
