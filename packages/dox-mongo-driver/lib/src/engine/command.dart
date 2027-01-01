import 'dart:async';
import 'dart:typed_data';

import 'package:dox_io/pool.dart';
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/handshake.dart';
import 'package:dox_mongo_driver/src/engine/op_msg.dart';
import 'package:dox_mongo_driver/src/engine/server.dart';
import 'package:dox_mongo_driver/src/engine/server_session.dart';
import 'package:dox_mongo_driver/src/engine/session_state.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// Stops running commands. Give it as `cancelToken` to a method of a
/// collection, then call [cancel].
///
/// - Before the command starts: it does not run.
/// - While it runs: its future (or cursor) fails with a
///   [MongoCancelledException]. Its connection closes, and the server then
///   stops a read. A write goes on to its end there. When the first rows of a
///   cursor are on their way, the cursor can stay open on the server until it
///   times out there. A change stream waits for them, and closes its cursor.
/// - After it ended: nothing happens, you keep its result.
///
/// One token can stop many commands. Use it in the isolate that made it.
final class MongoCancelToken {
  bool _cancelled = false;

  /// The commands of this token with no answer yet.
  final List<Command<Object?>> _running = <Command<Object?>>[];

  /// True after [cancel].
  bool get isCancelled => _cancelled;

  /// Stops the commands of this token. Calling it again does nothing.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    // a copy: each one leaves the list
    for (Command<Object?> command in _running.toList()) {
      command.cancel();
    }
  }
}

/// Which default of the connection string a command gets.
enum Concern {
  none,
  read,
  write,
  both;

  bool get reads => this == read || this == both;
  bool get writes => this == write || this == both;
}

/// If a command can go out a second time after an error.
enum Retry {
  /// Only when the server did not look at it.
  none,
  read,

  /// The server sees by a number that it has the write already.
  write,

  /// The end of a transaction: it is for the whole one, so it has no number.
  end,
}

/// The fields that each answer can have, and the error of one that failed.
base mixin class Reply {
  // the usual ones first, in the order of the server
  static final BsonFields _fields = BsonFields(const <String>[
    'cursor',
    'value',
    'n',
    'nModified',
    'ok',
    'errmsg',
    'code',
    'codeName',
    'errorLabels',
    'upserted',
    'writeErrors',
    'writeConcernError',
    'values',
    r'$clusterTime',
    'operationTime',
    'topologyVersion',
    'baseBackoffMS',
  ]);
  static const int cursor = 0;
  static const int value = 1;
  static const int n = 2;
  static const int nModified = 3;
  static const int _ok = 4;
  static const int _errmsg = 5;
  static const int _code = 6;
  static const int _codeName = 7;
  static const int _errorLabels = 8;
  static const int upserted = 9;
  static const int writeErrors = 10;
  static const int writeConcernError = 11;
  static const int values = 12;
  static const int _clusterTime = 13;
  static const int _operationTime = 14;
  static const int _topologyVersion = 15;
  static const int _baseBackoff = 16;

  List<String> labels = const <String>[];

  /// Of an error that says something about the server.
  TopologyVersion? topologyVersion;

  /// How long to wait before a retry, in milliseconds: the server has too much
  /// to do.
  int? baseBackoff;

  /// Reads the answer in [reader]. Throws the error that the server sent.
  void readReply(BsonReader reader) {
    double? ok;
    String message = '';
    int code = 0;
    String? codeName;
    while (true) {
      int field = reader.nextField(_fields);
      switch (field) {
        case BsonFields.unknown:
          break;
        case BsonFields.end:
          if (ok == null) {
            throw Broken(
              const MongoConnectionException(
                'dox_mongo_driver: bad message from the server: no "ok"',
              ),
            );
          }
          if (ok == 1) return;
          throw MongoServerException(
            message,
            code: code,
            codeName: codeName,
            labels: labels,
          );
        case _ok:
          ok = reader.readDouble();
        case _errmsg:
          message = reader.readBrokenString();
        case _code:
          code = reader.readInt();
        case _codeName:
          codeName = reader.readString();
        case _errorLabels:
          List<String> labels = this.labels = <String>[];
          reader.startArray();
          while (reader.next()) {
            labels.add(reader.readString());
          }
          reader.end();
        case _clusterTime:
          takeClusterTime(reader);
        case _operationTime:
          takeOperationTime(reader);
        case _topologyVersion:
          topologyVersion = TopologyVersion.of(reader.readDocument());
        case _baseBackoff:
          baseBackoff = reader.readInt();
        default:
          take(field, reader);
      }
    }
  }

  /// The times of a replica set. Like [take].
  void takeClusterTime(BsonReader reader) {}
  void takeOperationTime(BsonReader reader) {}

  /// Reads the value of [field] when the command wants it, else it does
  /// nothing.
  void take(int field, BsonReader reader) {}
}

/// One command, from the call of the app to its answer.
///
/// It is always alone on its connection: MongoDB does not allow a second
/// command before the answer to the first one.
///
/// The message is written in the call, so the app can change its objects after
/// it. Only the end of the command stays open until it goes out, see [finish].
abstract base class Command<R> extends PoolRequest with StopRequest, Reply {
  Command(this.concern, this._token) : super(PoolRequest.isQuery) {
    OpMsg.start(message);
  }

  final Concern concern;
  final MongoCancelToken? _token;
  final Completer<R> done = Completer<R>();

  /// Its token was cancelled.
  bool get isCancelled => _token?._cancelled ?? false;

  /// Its bytes. [start] opens the command, and its fields come after that.
  final BsonWriter message = _spare.isEmpty
      ? BsonWriter()
      : _spare.removeLast();

  /// Buffers of commands that ended, for the next ones.
  static final List<BsonWriter> _spare = <BsonWriter>[];
  static const int _maxSpare = 32;
  static const int _maxSpareSize = 1 << 20;

  /// The id of its message, which the answer must have.
  int id = 0;

  /// Where the document of the command starts in the [message].
  int _body = 0;

  /// Opens the command [name] on [database]. [target]: its value, mostly the
  /// name of the collection.
  void start(String database, String name, BsonValue target) {
    _open();
    message
      ..writeValue(name, target)
      ..writeString(r'$db', database);
  }

  /// Like [start], for a [command] of the app.
  void copy(String database, BsonDocument command) {
    _open();
    command.writeFields(message);
    message.writeString(r'$db', database);
  }

  void _open() {
    _body = message.len + 1;
    OpMsg.startBody(message);
  }

  // ---- where it goes ----

  /// Set when it runs.
  late Cluster cluster;

  /// Where it runs, or ran last.
  MongoServer? server;

  /// The only server for it, eg. the one of its cursor. Null: any good one.
  MongoServer? onlyAt;

  /// The one of the app, or of a cursor. Null: it gets one for itself.
  SessionState? session;

  /// The number of the transaction that the [session] was in when the app called
  /// this. Null: it is in none, also when one starts before it goes out.
  int? transaction;

  /// A commit and an abort end one, and are not in it.
  bool get isInTransaction => transaction != null && retry != Retry.end;

  /// False for a command that the server wants with no session.
  bool hasSession = true;

  /// The server answers when there is something new, and not before. So it goes
  /// to the other pool of the server: it would take a connection from the
  /// commands that have work.
  bool waitsForChange = false;

  Retry retry = Retry.none;

  /// How often it went out again.
  int attempt = 0;

  /// The most of them. More when the server has too much to do.
  int maxAttempts = 1;

  /// An attempt before this one had an error of another kind than too much to
  /// do, so the server can have done it.
  bool wasTried = false;

  /// The error for the app when no retry works.
  MongoException? failure;

  /// It waits for a server, in no pool.
  bool waits = false;

  /// Since then it waits for a server, on the clock of the [cluster].
  Duration waitsSince = Duration.zero;

  /// The connection that it went out on. Null: it did not go out.
  PoolConnection? sentOn;

  /// The session of a command with no [session].
  ServerSession? _lease;

  /// See [ServerSession.number]. The same in each retry.
  int? _number;

  /// The server does it only once, also when it comes again.
  bool get isNumbered => _number != null;

  /// It commits a transaction.
  bool isCommit = false;

  /// It is the first one of its transaction, also in a retry.
  bool _isFirst = false;

  ServerSession? get serverSession => _lease;

  // ---- its last fields ----

  /// Where these fields start in the [message]. 0: it did not go out yet.
  int _fields = 0;

  /// Writes what depends on the client, the server and the session: only now it
  /// is known which server gets the command.
  ///
  /// [server]: what the connection knows of the server.
  void finish(MongoSettings settings, ServerLimits server) {
    BsonWriter out = message;
    // those of the last attempt go
    _fields == 0 ? _fields = out.len : out.len = _fields;
    SessionState? session = this.session;
    bool isEnd = retry == Retry.end;
    bool isInTransaction = this.isInTransaction;
    if (session != null && session.hasNext) throw SessionState.hasEnded;
    if (transaction case int number) session!.mustHave(number, isEnd: isEnd);
    // A write that was called before the transaction started gets no number: a
    // higher one than that of the transaction would end it.
    bool takesNumber =
        retry == Retry.write &&
        !isInTransaction &&
        settings.retryWrites &&
        server.isMember &&
        (_number != null || !(session?.isInTransaction ?? false));
    if (_number != null && !(takesNumber && server.hasSessions)) {
      // without the number it could be done two times
      throw const MongoException('this server can not do the write again');
    }
    if (hasSession && server.hasSessions) {
      // the clock is right: the pool looked at it for this command
      ServerSession lease = _lease ??=
          session?.server ?? cluster.takeSession(mongo.now);
      out.bytes(lease.field);
      if (isInTransaction || isEnd) {
        _inTransaction(out, session!, settings, server);
      } else if (takesNumber) {
        out.writeValue('txnNumber', BsonInt64(_number ??= ++lease.number));
      }
    } else if (session != null && session.isOfApp) {
      throw const MongoException('the server has no sessions');
    }
    if (!isInTransaction && !isEnd) {
      _readConcern(out, settings.readConcernLevel, session);
      if (concern.writes) _writeConcern(out, settings.writeConcern);
    }
    ClusterTime? time = ClusterTime.newer(
      cluster.clusterTime,
      session?.clusterTime,
    );
    if (time != null) out.bytes(time.field);
    if (server.isMember) {
      _readPreference(out, settings.readPreference, isInTransaction);
    }
  }

  void _inTransaction(
    BsonWriter out,
    SessionState session,
    MongoSettings settings,
    ServerLimits server,
  ) {
    if (session.step == TransactionStep.starting) {
      if (!server.isMember) {
        throw const MongoException('a transaction needs a replica set');
      }
      _isFirst = true;
    }
    out.writeValue('txnNumber', BsonInt64(transaction!));
    if (_isFirst) {
      out.writeBool('startTransaction', true);
      String? level = session.readConcernLevel ?? settings.readConcernLevel;
      _readConcern(out, level, session, isFirst: true);
    }
    out.writeBool('autocommit', false);
    if (retry == Retry.end) {
      _writeConcern(
        out,
        session.endConcern(settings.writeConcern, isRetry: wasTried),
      );
    }
  }

  /// [isFirst]: it is for the whole transaction.
  void _readConcern(
    BsonWriter out,
    String? level,
    SessionState? session, {
    bool isFirst = false,
  }) {
    if (!isFirst && concern == Concern.none) return;
    String? wanted = isFirst || concern.reads ? level : null;
    // also for a write: it must come after what the session saw
    BsonTimestamp? after = session != null && session.isCausal
        ? session.operationTime
        : null;
    if (wanted == null && after == null) return;
    out.startDocument('readConcern');
    if (wanted != null) out.writeString('level', wanted);
    if (after != null) out.writeTimestamp('afterClusterTime', after);
    out.end();
  }

  static void _writeConcern(BsonWriter out, WriteConcern write) {
    int? nodes = write.nodes;
    String? tag = write.tag;
    Duration? timeout = write.timeout;
    bool? journal = write.journal;
    if (nodes == null && tag == null && timeout == null && journal == null) {
      return;
    }
    out.startDocument('writeConcern');
    if (nodes != null) out.writeInt('w', nodes);
    if (tag != null) out.writeString('w', tag);
    if (timeout != null) out.writeInt('wtimeout', timeout.inMilliseconds);
    if (journal != null) out.writeBool('j', journal);
    out.end();
  }

  /// A secondary refuses each command that does not say this.
  void _readPreference(
    BsonWriter out,
    ReadPreference ofClient,
    bool isInTransaction,
  ) {
    bool isPrimary =
        !concern.reads || isInTransaction || ofClient.mode == ReadMode.primary;
    // with directConnection the app wants this server, whatever it is
    bool isDirect = cluster.topology!.kind == TopologyKind.single;
    if (isPrimary && !isDirect) return;
    out.startDocument(r'$readPreference');
    out.writeString(
      'mode',
      isPrimary ? ReadMode.primaryPreferred.name : ofClient.mode.name,
    );
    if (!isPrimary && !isDirect) {
      if (ofClient.tagSets.isNotEmpty) {
        out.startArray('tags');
        for (List<ReadTag> tags in ofClient.tagSets) {
          out.startDocument();
          for (ReadTag tag in tags) {
            out.writeString(tag.name, tag.value);
          }
          out.end();
        }
        out.end();
      }
      Duration? staleness = ofClient.maxStaleness;
      if (staleness != null) {
        out.writeInt('maxStalenessSeconds', staleness.inSeconds);
      }
    }
    out.end();
  }

  /// The length of the whole message, after [finish].
  int get length => message.len + 1;

  /// Puts the message into the buffer of its connection [to]. It is a copy: the
  /// command can go out again.
  void giveTo(PoolConnection to) {
    int start = to.len;
    to
      ..ensure(length)
      ..out.setRange(start, start + message.len, message.out)
      ..len += length;
    // The end of the document. In the message it stays open, for the fields of
    // another attempt.
    to.out[to.len - 1] = 0;
    int body = start + _body;
    to.outData.setInt32(body, to.len - body, Endian.little);
    id = OpMsg.finish(to, start: start);
    sentOn = to;
    // not before: one that is too big does not go out, and the next is the first
    if (_isFirst) session!.step = TransactionStep.running;
    assert(_show(Uint8List.sublistView(to.out, start, to.len)));
  }

  /// For the tests: gets the message of each command that goes out. Only with asserts on.
  static void Function(Cluster cluster, Uint8List message)? onSend;

  bool _show(Uint8List bytes) {
    onSend?.call(cluster, bytes);
    return true;
  }

  // ---- the answer ----

  /// The newest time that is known after the answer. Null: nobody told one.
  ClusterTime? clusterTime;

  /// Null when the answer had none, and when no session of the app wants it.
  BsonTimestamp? operationTime;

  bool get _isOfApp => session?.isOfApp ?? false;

  @override
  void takeClusterTime(BsonReader reader) => clusterTime = ClusterTime.read(
    reader,
    _isOfApp ? session!.clusterTime : cluster.clusterTime,
  );

  @override
  void takeOperationTime(BsonReader reader) {
    if (_isOfApp) operationTime = reader.readTimestamp();
  }

  /// Reads the answer in `b[at..end]`. It keeps no view of these bytes.
  void read(Uint8List b, ByteData d, int at, int end);

  /// What the app gets, after [read].
  R get result;

  /// An error inside of a good answer, for the retry. Null: there is none.
  MongoException? get problem => null;

  /// Forgets the last answer: it goes out again.
  void reset() {
    next = null;
    error = null;
    stack = null;
    conn = null;
    cancelled = false;
    sentOn = null;
    labels = const <String>[];
    clusterTime = null;
    operationTime = null;
    topologyVersion = null;
    baseBackoff = null;
  }

  // ---- what the pool calls ----

  @override
  late Pool pool;

  @override
  bool get alone => true;

  @override
  bool get changesSchema => false;

  @override
  Uint8List get statement => throw UnsupportedError('it stays here');

  /// The message is there already.
  @override
  void encode(List<Object?> values) {}

  /// Its connection can have another command by the time of a late one.
  @override
  void cancel({bool soft = false}) {
    if (done.isCompleted) return;
    waits
        ? cluster.drop(this, const MongoCancelledException())
        : super.cancel(soft: soft);
  }

  /// See [enlist].
  @override
  void enter() {}

  /// It can be cancelled from now on.
  void enlist() {
    _token?._running.add(this);
    SessionState? session = this.session;
    if (session == null || !session.isOfApp) return;
    _isCounted = true;
    session.began();
  }

  /// Its [session] waits for the end of it.
  bool _isCounted = false;

  @override
  void refuse(Object error) => cluster.failed(this, error, null);

  @override
  void fail(Object error, [StackTrace? stack]) {
    mongo.less();
    cluster.failed(this, error, stack);
  }

  @override
  void complete() {
    mongo.less();
    cluster.answered(this);
  }

  /// The end of it: the app gets [error], or the [result].
  void end([Object? error, StackTrace? stack]) {
    _token?._running.remove(this);
    if (_spare.length < _maxSpare && message.out.length <= _maxSpareSize) {
      _spare.add(message..clear());
    }
    ServerSession? lease = _lease;
    if (lease != null && session == null) cluster.giveSession(lease);
    if (_isCounted) session!.finished();
    error == null ? done.complete(result) : done.completeError(error, stack);
  }

  @override
  void answered(List<Object?> answer) =>
      throw UnsupportedError('it stays here');
}

/// A command whose whole answer is the result.
final class DocumentCommand extends FieldsCommand<BsonDocument> {
  DocumentCommand(super.concern, super.token);

  @override
  late BsonDocument result;

  @override
  void read(Uint8List b, ByteData d, int at, int end) {
    super.read(b, d, at, end);
    result = const BsonDocumentCodec().read(OpMsg.open(b, d, at, end, id));
  }

  /// The answer to the message [id], see [OpMsg.open]. Throws the error that the
  /// server sent.
  static BsonDocument documentOf(
    Uint8List b,
    ByteData d,
    int at,
    int end,
    int id, {
    bool many = false,
  }) {
    Reply().readReply(OpMsg.open(b, d, at, end, id, many: many));
    return const BsonDocumentCodec().read(
      OpMsg.open(b, d, at, end, id, many: many),
    );
  }
}

/// A command that reads its answer field by field, with no document. It has a
/// [take] for the fields that it wants.
abstract base class FieldsCommand<R> extends Command<R> {
  FieldsCommand(super.concern, super.token);

  @override
  void read(Uint8List b, ByteData d, int at, int end) =>
      readReply(OpMsg.open(b, d, at, end, id));
}
