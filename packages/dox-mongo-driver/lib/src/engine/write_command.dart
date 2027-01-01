import 'dart:typed_data';

import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/handshake.dart';
import 'package:dox_mongo_driver/src/engine/op_msg.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/results.dart';
import 'package:dox_mongo_driver/src/writes.dart';

/// `insert`, `update` or `delete`, with as many writes as fit in one message.
///
/// The writes are a section of kind 1, so they have no names of array items. It
/// comes before the command itself, as [finish] adds to that one at the end.
final class WriteCommand extends FieldsCommand<WriteCommand> {
  WriteCommand(this.writes, this._limits, MongoCancelToken? token)
    : super(Concern.write, token) {
    retry = Retry.write;
    _section = OpMsg.startDocuments(message, writes.documents);
  }

  final WriteKind writes;
  final ServerLimits _limits;
  late final int _section;

  /// Room for the command itself, and for the fields around a document of an
  /// update.
  static const int _extra = 16384;

  /// How many writes it has.
  int count = 0;

  /// The `_id` of each document of an insert.
  final List<BsonValue> ids = <BsonValue>[];

  /// Adds [write]. False: it has no room, so it goes into the next command.
  bool add<T>(MongoWrite<T> write, BsonCodec<T> codec) {
    if (count == _limits.writes) return false;
    BsonWriter out = message;
    int start = out.len;
    write.writeTo(out, codec);
    BsonValue? id = writes == WriteKind.insert ? _idOf(out, start) : null;
    int size = out.len - start;
    int most = id == null ? _limits.document + _extra : _limits.document;
    if (size > most) {
      throw MongoException(
        'the document has $size bytes, and the server takes $most',
      );
    }
    if (count > 0 && out.len > _limits.message - _extra) {
      out.len = start;
      return false;
    }
    if (id != null) ids.add(id);
    if (write.isMany) retry = Retry.none;
    count++;
    return true;
  }

  static final BsonFields _idField = BsonFields(const <String>['_id']);

  /// The type, the name and the value of an `_id` with an [ObjectId].
  static const int _idSize = 1 + 4 + 12;

  /// The `_id` of the document that starts at [start]. When it has none, a new
  /// one goes in as its first field.
  static BsonValue _idOf(BsonWriter out, int start) {
    BsonReader reader = BsonReader(out.out, start: start, end: out.len);
    while (true) {
      int field = reader.nextField(_idField);
      if (field == 0) return reader.readValue();
      if (field == BsonFields.end) break;
    }
    ObjectId id = ObjectId();
    out.ensure(_idSize);
    Uint8List bytes = out.out;
    int at = start + 4;
    int end = out.len;
    bytes.setRange(at + _idSize, end + _idSize, bytes, at);
    bytes
      ..[at] = BsonType.objectId.byte
      ..[at + 1] =
          0x5F // _
      ..[at + 2] =
          0x69 // i
      ..[at + 3] =
          0x64 // d
      ..[at + 4] = 0
      ..setRange(at + 5, at + _idSize, id.toBytes());
    out
      ..len = end + _idSize
      ..outData.setInt32(start, end + _idSize - start, Endian.little);
    return id;
  }

  /// After the last [add]: opens the command.
  void target(
    String database,
    String collection, {
    required bool ordered,
    String? comment,
  }) {
    OpMsg.endDocuments(message, _section);
    start(database, writes.name, BsonString(collection));
    if (!ordered) message.writeBool('ordered', false);
    if (comment != null) message.writeString('comment', comment);
  }

  // ---- the answer ----

  /// The documents that were inserted, found or deleted, with the [upserts].
  int matched = 0;
  int modified = 0;
  List<MongoUpsert> upserts = const <MongoUpsert>[];
  List<MongoWriteError> errors = const <MongoWriteError>[];
  MongoWriteConcernError? concernError;

  @override
  WriteCommand get result => this;

  /// The write is done on one server, and can get lost there.
  @override
  MongoException? get problem => concernError == null
      ? null
      : MongoWriteException(
          errors: const <MongoWriteError>[],
          concernError: concernError,
          result: const MongoBulkResult(),
          labels: labels,
        );

  @override
  void reset() {
    super.reset();
    matched = 0;
    modified = 0;
    upserts = const <MongoUpsert>[];
    errors = const <MongoWriteError>[];
    concernError = null;
  }

  @override
  void take(int field, BsonReader reader) {
    switch (field) {
      case Reply.n:
        matched = reader.readInt();
      case Reply.nModified:
        modified = reader.readInt();
      case Reply.upserted:
        upserts = <MongoUpsert>[];
        reader.startArray();
        while (reader.next()) {
          _upsert(reader.readDocument());
        }
        reader.end();
      case Reply.writeErrors:
        errors = <MongoWriteError>[];
        reader.startArray();
        while (reader.next()) {
          _error(reader);
        }
        reader.end();
      case Reply.writeConcernError:
        concernError = ErrorReader(reader).concernError;
    }
  }

  void _upsert(BsonDocument upsert) {
    BsonValue? id = upsert['_id'];
    if (id == null) throw const BsonException('an upsert has no _id');
    upserts.add(MongoUpsert(_checked(upsert.getInt('index')), id));
  }

  void _error(BsonReader reader) {
    ErrorReader error = ErrorReader(reader);
    errors.add(
      MongoWriteError(
        index: _checked(error.index),
        code: error.code,
        message: error.message,
        details: error.details,
      ),
    );
  }

  /// The place of a write in this command.
  int _checked(int index) => index >= 0 && index < count
      ? index
      : throw BsonException('there is no write with the index $index');
}

/// The document of an error inside of an answer.
final class ErrorReader {
  ErrorReader(BsonReader reader) {
    reader.startDocument();
    while (true) {
      switch (reader.nextField(_fields)) {
        case 0:
          index = reader.readInt();
        case 1:
          code = reader.readInt();
        case 2:
          codeName = reader.readString();
        case 3:
          message = reader.readBrokenString();
        case 4:
          details = reader.readDocument();
        case BsonFields.end:
          reader.end();
          return;
      }
    }
  }

  static final BsonFields _fields = BsonFields(const <String>[
    'index',
    'code',
    'codeName',
    'errmsg',
    'errInfo',
  ]);

  int index = 0;
  int code = 0;
  String? codeName;
  String message = '';
  BsonDocument? details;

  MongoWriteConcernError get concernError => MongoWriteConcernError(
    code: code,
    message: message,
    codeName: codeName,
    details: details,
  );
}
