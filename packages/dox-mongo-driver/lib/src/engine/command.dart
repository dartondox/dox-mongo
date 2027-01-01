import 'dart:async';
import 'dart:typed_data';

import 'package:dox_io/pool.dart';
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/op_msg.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';

/// Stops running commands. Give it as `cancelToken` to a method of a
/// collection, then call [cancel].
///
/// - Before the command starts: it does not run.
/// - While it runs: its future (or cursor) fails with a
///   [MongoCancelledException]. Its connection closes, and the server then
///   stops a read. A write goes on to its end there. When the first rows of a
///   cursor are on their way, the cursor can stay open on the server until it
///   times out there.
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
enum Concern { none, read, write, both }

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

  List<String> labels = const <String>[];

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
        default:
          take(field, reader);
      }
    }
  }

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
abstract base class Command<R> extends PoolRequest with StopRequest {
  Command(this._concern, this._token) : super(PoolRequest.isQuery) {
    OpMsg.start(message);
  }

  final Concern _concern;
  final MongoCancelToken? _token;
  final Completer<R> done = Completer<R>();

  /// Its token was cancelled before it started.
  bool get isCancelled => _token?._cancelled ?? false;

  /// Its bytes. [start] opens the command, and its fields come after that.
  final BsonWriter message = _spare.isEmpty
      ? BsonWriter()
      : _spare.removeLast();

  /// Buffers for the next commands, see [swap].
  static final List<BsonWriter> _spare = <BsonWriter>[];
  static const int _maxSpare = 32;

  /// The id of its message, which the answer must have.
  int id = 0;

  /// Opens the command [name] on [database]. [target]: its value, mostly the
  /// name of the collection.
  void start(String database, String name, BsonValue target) {
    BsonWriter out = message;
    OpMsg.startBody(out);
    out
      ..writeValue(name, target)
      ..writeString(r'$db', database);
  }

  /// Like [start], for a [command] of the app.
  void copy(String database, BsonDocument command) {
    OpMsg.startBody(message);
    command.writeFields(message);
    message.writeString(r'$db', database);
  }

  // ponytail: no lsid, txnNumber, $clusterTime and $readPreference. They are
  // for replica sets, and go here: only now it is known which server gets the
  // command.
  /// Writes what depends on the client and the server, and closes the command.
  void finish(MongoPoolSettings settings) {
    BsonWriter out = message;
    String? level = settings.mongo.readConcernLevel;
    if (level != null &&
        (_concern == Concern.read || _concern == Concern.both)) {
      out
        ..startDocument('readConcern')
        ..writeString('level', level)
        ..end();
    }
    if (_concern == Concern.write || _concern == Concern.both) {
      _writeConcern(settings.mongo.writeConcern);
    }
    out.end();
    id = OpMsg.finish(out);
  }

  void _writeConcern(WriteConcern write) {
    int? nodes = write.nodes;
    String? tag = write.tag;
    Duration? timeout = write.timeout;
    bool? journal = write.journal;
    if (nodes == null && tag == null && timeout == null && journal == null) {
      return;
    }
    BsonWriter out = message..startDocument('writeConcern');
    if (nodes != null) out.writeInt('w', nodes);
    if (tag != null) out.writeString('w', tag);
    if (timeout != null) out.writeInt('wtimeout', timeout.inMilliseconds);
    if (journal != null) out.writeBool('j', journal);
    out.end();
  }

  /// Gives the message to the empty buffer [to] with no copy, and takes its
  /// memory for the next command.
  void swap(OutBuffer to) {
    BsonWriter out = message;
    Uint8List bytes = to.out;
    ByteData data = to.outData;
    to
      ..out = out.out
      ..outData = out.outData
      ..len = out.len;
    out
      ..out = bytes
      ..outData = data
      ..clear();
    if (_spare.length < _maxSpare) _spare.add(out);
  }

  // ---- the answer ----

  /// Reads the answer in `b[at..end]`. It keeps no view of these bytes.
  void read(Uint8List b, ByteData d, int at, int end);

  /// What the app gets, after [read].
  R get result;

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
    if (!done.isCompleted) super.cancel(soft: soft);
  }

  @override
  void enter() => _token?._running.add(this);

  @override
  void refuse(Object error) => done.completeError(error);

  @override
  void fail(Object error, [StackTrace? stack]) {
    _token?._running.remove(this);
    done.completeError(error, stack);
    mongo.less();
  }

  @override
  void complete() {
    _token?._running.remove(this);
    done.complete(result);
    mongo.less();
  }

  @override
  void answered(List<Object?> answer) =>
      throw UnsupportedError('it stays here');
}

/// A command whose whole answer is the result.
final class DocumentCommand extends Command<BsonDocument> {
  DocumentCommand(super.concern, super.token);

  @override
  late final BsonDocument result;

  @override
  void read(Uint8List b, ByteData d, int at, int end) =>
      result = documentOf(b, d, at, end, id);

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
abstract base class FieldsCommand<R> extends Command<R> with Reply {
  FieldsCommand(super.concern, super.token);

  @override
  void read(Uint8List b, ByteData d, int at, int end) =>
      readReply(OpMsg.open(b, d, at, end, id));
}
