import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/cursor_command.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';

/// What happened in a [MongoChange].
enum MongoOperationType {
  insert,
  update,
  replace,
  delete,

  /// The collection is gone. For a stream of this collection, [invalidate]
  /// comes next.
  drop,

  /// The collection has another name now, see [MongoChange.to].
  rename,
  dropDatabase,

  /// The last event: what the stream looked at is gone. To go on, eg. when the
  /// collection comes back, start a new stream with `startAfter`.
  invalidate,

  /// One that this version of the driver does not know.
  other,
}

/// Which whole document an update event has, see `MongoCollection.watch`.
/// Without it, the event has only the fields that changed.
enum MongoFullDocument {
  /// The document as it is when the event is read. So it can have later changes
  /// too, and it is null when the document is gone.
  updateLookup,

  /// The document right after the change, when the server has it. The collection
  /// needs the option `changeStreamPreAndPostImages`.
  whenAvailable,

  /// Like [whenAvailable]. Without the document, the stream ends with an error.
  required,
}

/// If an event has the document from before the change. The collection needs the
/// option `changeStreamPreAndPostImages`.
enum MongoFullDocumentBeforeChange {
  /// When the server has it. Else it is null.
  whenAvailable,

  /// Without the document, the stream ends with an error.
  required,
}

/// One change in the database, from a `MongoChangeStream`. [T] is the type of a
/// document of the collection.
///
/// A field is null when the event does not have it, eg. as a stage of the
/// pipeline removed it.
final class MongoChange<T> {
  /// For the driver, and for the tests of an app.
  const MongoChange({
    required this.operationType,
    required this.resumeToken,
    this.fullDocument,
    this.fullDocumentBeforeChange,
    this.documentKey,
    this.updateDescription,
    this.namespace,
    this.to,
    this.clusterTime,
    this.wallTime,
  });

  final MongoOperationType operationType;

  /// Where this event is: a stream that starts after it gives the next one. To
  /// keep it, use [BsonDocument.toExtendedJson].
  final BsonDocument resumeToken;

  /// The new document of an insert or a replace. For an update, see
  /// [MongoFullDocument].
  final T? fullDocument;

  /// See [MongoFullDocumentBeforeChange].
  final T? fullDocumentBeforeChange;

  /// The `_id` of the document, as `{_id: ...}`. A delete has only this.
  final BsonDocument? documentKey;

  /// What an update changed.
  final MongoUpdateDescription? updateDescription;

  /// Where it happened.
  final MongoNamespace? namespace;

  /// The new name of the collection, for a rename.
  final MongoNamespace? to;

  /// When it happened, on the clock of the replica set.
  final BsonTimestamp? clusterTime;

  /// When it happened, on the clock of the server.
  final DateTime? wallTime;
}

/// The name of a collection with its database.
final class MongoNamespace {
  const MongoNamespace(this.database, [this.collection]);

  final String database;

  /// Null for an event of the whole database.
  final String? collection;

  @override
  String toString() => collection == null ? database : '$database.$collection';
}

/// What an update changed. A field inside of another one has its path, eg.
/// `author.city` or `tags.0`.
final class MongoUpdateDescription {
  const MongoUpdateDescription({
    required this.updatedFields,
    required this.removedFields,
    required this.truncatedArrays,
  });

  /// The new values by their paths.
  final BsonDocument updatedFields;
  final List<String> removedFields;

  /// The lists that lost items at their end.
  final List<MongoTruncatedArray> truncatedArrays;
}

/// The list [field] has only its first [newSize] items now.
final class MongoTruncatedArray {
  const MongoTruncatedArray(this.field, this.newSize);

  final String field;
  final int newSize;
}

/// Reads the events, with the codec of the collection for the documents.
final class ChangeReader<T> extends RowReader<MongoChange<T>> {
  ChangeReader(this._codec);

  final BsonCodec<T> _codec;

  /// That of the last event, also of one that could not be read.
  BsonDocument? token;

  // in the order of the server
  static final BsonFields _fields = BsonFields(const <String>[
    '_id',
    'operationType',
    'clusterTime',
    'wallTime',
    'fullDocument',
    'ns',
    'to',
    'documentKey',
    'updateDescription',
    'fullDocumentBeforeChange',
  ]);

  static final Map<String, MongoOperationType> _types = MongoOperationType
      .values
      .asNameMap();

  @override
  MongoChange<T> read(BsonReader reader) {
    BsonDocument? token = this.token = null;
    String? type;
    BsonTimestamp? clusterTime;
    DateTime? wallTime;
    T? document;
    MongoNamespace? namespace;
    MongoNamespace? to;
    BsonDocument? key;
    MongoUpdateDescription? update;
    T? before;
    while (true) {
      int field = reader.nextField(_fields);
      if (field >= 0 && reader.isNull) continue;
      switch (field) {
        case 0:
          token = this.token = reader.readDocument();
        case 1:
          type = reader.readString();
        case 2:
          clusterTime = reader.readTimestamp();
        case 3:
          wallTime = reader.readDateTime();
        case 4:
          document = _document(reader);
        case 5:
          namespace = _namespace(reader);
        case 6:
          to = _namespace(reader);
        case 7:
          key = reader.readDocument();
        case 8:
          update = _update(reader.readDocument());
        case 9:
          before = _document(reader);
        case BsonFields.end:
          if (token == null) {
            throw const MongoException(
              'Cannot provide resume functionality when the resume token is '
              'missing: the pipeline must not remove the _id of an event',
            );
          }
          return MongoChange<T>(
            operationType: _types[type] ?? MongoOperationType.other,
            resumeToken: token,
            fullDocument: document,
            fullDocumentBeforeChange: before,
            documentKey: key,
            updateDescription: update,
            namespace: namespace,
            to: to,
            clusterTime: clusterTime,
            wallTime: wallTime,
          );
      }
    }
  }

  T _document(BsonReader reader) {
    reader.startDocument();
    T document = _codec.read(reader);
    reader.end();
    return document;
  }

  /// Null with no `db`: a new version of the server can have another form.
  static MongoNamespace? _namespace(BsonReader reader) {
    BsonDocument from = reader.readDocument();
    String? database = from.getStringOrNull('db');
    return database == null
        ? null
        : MongoNamespace(database, from.getStringOrNull('coll'));
  }

  static MongoUpdateDescription _update(BsonDocument from) =>
      MongoUpdateDescription(
        updatedFields:
            from.getDocumentOrNull('updatedFields') ?? BsonDocument(),
        removedFields: <String>[
          for (BsonValue name in _list(from, 'removedFields'))
            if (name case BsonString(:String value)) value else _bad(),
        ],
        truncatedArrays: <MongoTruncatedArray>[
          for (BsonValue one in _list(from, 'truncatedArrays'))
            if (one case BsonDocument one)
              MongoTruncatedArray(one.getString('field'), one.getInt('newSize'))
            else
              _bad(),
        ],
      );

  static List<BsonValue> _list(BsonDocument from, String name) =>
      from.getArrayOrNull(name)?.values ?? const <BsonValue>[];

  static Never _bad() =>
      throw const BsonException('The updateDescription has a bad list');
}
