import 'dart:typed_data';

import 'package:dox_io/pool.dart' show Broken;
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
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

  /// A row that could not be read. The cursor can still be open on the server.
  Object? error;
  StackTrace? stack;
}

/// A command whose answer is a [Batch]: `find`, `aggregate`, `getMore` and the
/// lists.
final class CursorCommand<T> extends FieldsCommand<Batch<T>> {
  CursorCommand(this._codec, super.concern, super.token);

  final BsonCodec<T> _codec;

  /// Goes over the rows.
  bool _skips = false;

  static final BsonFields _fields = BsonFields(const <String>[
    'firstBatch',
    'id',
    'ns',
    'nextBatch',
  ]);

  Batch<T>? _batch;

  @override
  Batch<T> get result => _batch!;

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
        ?..error = e
        ..stack = stack;
    }
    if (_batch == null) throw const BsonException('there is no cursor');
  }

  @override
  void take(int field, BsonReader reader) {
    if (field != Reply.cursor) return;
    List<T> rows = <T>[];
    int? cursor;
    String? namespace;
    reader.startDocument();
    while (true) {
      switch (reader.nextField(_fields)) {
        case 0 || 3 when !_skips:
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
        case BsonFields.end:
          reader.end();
          if (cursor == null || namespace == null) {
            throw const BsonException('the cursor has no id or no ns');
          }
          _batch = Batch<T>(rows, cursor, namespace);
          return;
      }
    }
  }
}

/// `findAndModify`: the one document, or null.
final class ValueCommand<T> extends FieldsCommand<T?> {
  ValueCommand(this._codec, MongoCancelToken? token)
    : super(Concern.write, token);

  final BsonCodec<T> _codec;

  @override
  T? result;

  MongoWriteConcernError? _concernError;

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
    } else if (field == Reply.value && !reader.isNull) {
      reader.startDocument();
      result = _codec.read(reader);
      reader.end();
    }
  }
}
