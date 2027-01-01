import 'dart:math';

import 'package:dox_mongo_driver/bson.dart';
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
  ServerSession get server => _server ??= cluster.takeSession();

  /// The newest times that its answers had.
  BsonDocument? clusterTime;
  BsonTimestamp? operationTime;

  void end() {
    if (isEnded) return;
    isEnded = true;
    ServerSession? server = _server;
    if (server != null) cluster.giveSession(server);
  }

  /// Throws when a command of [other] can not use it.
  void check(Cluster other) {
    if (isEnded) throw const MongoException('the session has ended');
    if (!identical(cluster, other)) {
      throw const MongoException('the session is of another client');
    }
  }

  void sawCluster(BsonDocument time) =>
      clusterTime = ClusterTime.newer(clusterTime, time);

  void sawOperation(BsonTimestamp time) {
    BsonTimestamp? known = operationTime;
    if (known == null || ClusterTime.compare(time, known) > 0) {
      operationTime = time;
    }
  }

  // ---- transactions ----

  TransactionStep step = TransactionStep.none;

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
    if ((writeConcern ?? cluster.writeConcern)?.nodes == 0) {
      throw const MongoException(
        'transactions do not support unacknowledged write concerns',
      );
    }
    this.readConcernLevel = readConcernLevel;
    _writeConcern = writeConcern;
    _maxCommitTime = maxCommitTime;
    _commitsAgain = false;
    server.number++;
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

  Future<void> _end(String name, Duration? maxTime) {
    ChangeCommand<void> command = ChangeCommand<void>(null, Concern.none)
      ..session = this
      ..retry = Retry.end
      ..isCommit = step == TransactionStep.committed
      ..start('admin', name, BsonInt32(1));
    if (maxTime != null) {
      command.message.writeInt(
        'maxTimeMS',
        (maxTime.inMicroseconds + 999) ~/ 1000,
      );
    }
    return cluster.run(command);
  }

  /// A command that is not of a transaction comes after the last one.
  void leave() {
    if (!isInTransaction) step = TransactionStep.none;
  }

  // ---- a transaction that runs again ----

  static const Duration _limit = Duration(seconds: 120);
  static final Random _random = Random();

  static const int _maxTimeExpired = 50;

  Future<void> _pause(int attempt, Stopwatch time, MongoException last) async {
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
  /// `MongoClient.transaction`. [start]: starts one.
  Future<R> repeat<R>(void Function() start, Future<R> Function() body) async {
    Stopwatch time = Stopwatch()..start();
    MongoException? last;
    for (int attempt = 0; ; attempt++) {
      if (last != null) await _pause(attempt, time, last);
      start();
      R result;
      try {
        result = await body();
      } on Object catch (e) {
        if (isInTransaction) await abort();
        if (e is! MongoException || !e.hasLabel(MongoException.transient)) {
          rethrow;
        }
        if (time.elapsed >= _limit) throw _tooLate(e);
        last = e;
        continue;
      }
      // the body can end it itself
      if (!isInTransaction) return result;
      last = await _commitOrFail(time);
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
abstract final class ClusterTime {
  static int compare(BsonTimestamp a, BsonTimestamp b) => a.seconds == b.seconds
      ? a.increment - b.increment
      : a.seconds - b.seconds;

  /// The one of [a] and [b] with the later time. One with no time is ignored.
  static BsonDocument? newer(BsonDocument? a, BsonDocument? b) {
    BsonValue? timeB = b?['clusterTime'];
    if (timeB is! BsonTimestamp) return a;
    BsonValue? timeA = a?['clusterTime'];
    return timeA is! BsonTimestamp || compare(timeB, timeA) > 0 ? b : a;
  }
}
