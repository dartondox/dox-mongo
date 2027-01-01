import 'dart:typed_data';

import 'package:dox_io/pool.dart' show Broken;
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/op_msg.dart';
import 'package:dox_mongo_driver/src/engine/write_command.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/results.dart';

/// Some rows of a cursor, and what the next `getMore` needs.
final class Batch<T> {
  Batch(this.rows, this.cursor, this.namespace);

  final List<T> rows;

  /// 0: the server has no more rows.
  final int cursor;

  /// The database and the collection, with a dot between.
  final String namespace;

  /// Where the next batch of a change stream starts. Null for other cursors.
  BsonDocument? resumeToken;

  /// The row after [rows] could not be read. The cursor can still be open on the
  /// server.
  Object? error;
  StackTrace? stack;
}

/// A command whose answer is a [Batch]: `find`, `aggregate`, `getMore` and the
/// lists.
final class CursorCommand<T> extends FieldsCommand<Batch<T>>
    with ChecksConcern<Batch<T>> {
  CursorCommand(this._codec, super.concern, super.token);

  final BsonCodec<T> _codec;

  /// Goes over the rows.
  bool _skips = false;

  /// Those that could be read.
  List<T>? _rows;

  static final BsonFields _fields = BsonFields(const <String>[
    'firstBatch',
    'id',
    'ns',
    'nextBatch',
    'postBatchResumeToken',
  ]);

  /// Gets a [cancel] first. True: it cares for it, and the command goes on.
  bool Function()? onCancel;

  @override
  void cancel({bool soft = false}) {
    if (!done.isCompleted && (onCancel?.call() ?? false)) return;
    super.cancel(soft: soft);
  }

  Batch<T>? _batch;

  @override
  Batch<T> get result => _batch!;

  @override
  void reset() {
    super.reset();
    _batch = null;
    _rows = null;
    _skips = false;
  }

  @override
  void read(Uint8List b, ByteData d, int at, int end) {
    try {
      super.read(b, d, at, end);
    } on Broken {
      rethrow;
    } on MongoServerException {
      rethrow;
    } on Object catch (e, stack) {
      // The id comes after the rows, and the cursor must be closed: once more,
      // for the id.
      _batch = null;
      _skips = true;
      super.read(b, d, at, end);
      _batch
        // those of the codec of the app stay as they are
        ?..error = e is BsonException ? mongo.driver.unreadable(e) : e
        ..stack = stack;
    }
    if (_batch == null) throw const BsonException('there is no cursor');
  }

  @override
  void take(int field, BsonReader reader) {
    if (field != Reply.cursor) return super.take(field, reader);
    List<T>? rows = _skips ? _rows ?? <T>[] : null;
    int? cursor;
    String? namespace;
    BsonDocument? resumeToken;
    reader.startDocument();
    while (true) {
      switch (reader.nextField(_fields)) {
        case 0 || 3 when !_skips:
          rows = _rows = <T>[];
          reader.startArray();
          while (reader.next()) {
            reader.startDocument();
            rows.add(_codec.read(reader));
            reader.end();
          }
          reader.end();
        case 1:
          cursor = reader.readInt();
        case 2:
          namespace = reader.readString();
        case 4:
          resumeToken = reader.readDocument();
        case BsonFields.end:
          reader.end();
          if (rows == null || cursor == null || namespace == null) {
            throw const BsonException('the cursor has no batch, id or ns');
          }
          _batch = Batch<T>(rows, cursor, namespace)..resumeToken = resumeToken;
          return;
      }
    }
  }
}

/// A command that fails also when only the write concern was not reached.
base mixin ChecksConcern<R> on FieldsCommand<R> {
  MongoWriteConcernError? _concernError;

  @override
  void reset() {
    super.reset();
    _concernError = null;
  }

  @override
  void read(Uint8List b, ByteData d, int at, int end) {
    super.read(b, d, at, end);
    if (_concernError == null) return;
    throw MongoWriteException(
      errors: const <MongoWriteError>[],
      concernError: _concernError,
      result: const MongoBulkResult(),
      labels: labels,
    );
  }

  @override
  void take(int field, BsonReader reader) {
    if (field == Reply.writeConcernError) {
      _concernError = ErrorReader(reader).concernError;
    }
  }
}

/// A command that changes something other than documents, eg. `drop`.
base class ChangeCommand<R> extends FieldsCommand<R?> with ChecksConcern<R?> {
  ChangeCommand([MongoCancelToken? token, Concern concern = Concern.write])
    : super(concern, token);

  @override
  R? result;

  @override
  void reset() {
    super.reset();
    result = null;
  }
}

/// A codec for the rows of a command of the driver, which nobody writes.
abstract base class RowReader<T> implements BsonCodec<T> {
  const RowReader();

  @override
  void write(BsonWriter writer, T value) =>
      throw UnsupportedError('only the server makes these');
}

/// `findAndModify`: the one document, or null.
final class ValueCommand<T> extends ChangeCommand<T> {
  ValueCommand(this._codec, super.token) {
    retry = Retry.write;
  }

  final BsonCodec<T> _codec;

  @override
  void read(Uint8List b, ByteData d, int at, int end) {
    try {
      super.read(b, d, at, end);
    } on MongoWriteException catch (e) {
      // It is changed or gone, so the app can not read it again.
      throw MongoWriteException(
        errors: e.errors,
        concernError: e.concernError,
        result: e.result,
        labels: e.labels,
        document: const BsonDocumentCodec()
            .read(OpMsg.open(b, d, at, end, id))
            .getDocumentOrNull('value'),
      );
    }
  }

  @override
  void take(int field, BsonReader reader) {
    if (field != Reply.value) return super.take(field, reader);
    if (reader.isNull) return;
    reader.startDocument();
    result = _codec.read(reader);
    reader.end();
  }
}

/// `count`.
final class CountCommand extends FieldsCommand<int> {
  CountCommand(MongoCancelToken? token) : super(Concern.read, token) {
    retry = Retry.read;
  }

  int? _count;

  @override
  void reset() {
    super.reset();
    _count = null;
  }

  @override
  int get result => _count!;

  @override
  void read(Uint8List b, ByteData d, int at, int end) {
    super.read(b, d, at, end);
    if (_count == null) throw const BsonException('there is no count');
  }

  @override
  void take(int field, BsonReader reader) {
    if (field == Reply.n) _count = reader.readInt();
  }
}

/// `distinct`.
final class DistinctCommand extends FieldsCommand<List<BsonValue>> {
  DistinctCommand(MongoCancelToken? token) : super(Concern.read, token) {
    retry = Retry.read;
  }

  List<BsonValue>? _values;

  @override
  void reset() {
    super.reset();
    _values = null;
  }

  @override
  List<BsonValue> get result => _values!;

  @override
  void read(Uint8List b, ByteData d, int at, int end) {
    super.read(b, d, at, end);
    if (_values == null) throw const BsonException('there are no values');
  }

  @override
  void take(int field, BsonReader reader) {
    if (field == Reply.values) _values = reader.readArray().values;
  }
}
