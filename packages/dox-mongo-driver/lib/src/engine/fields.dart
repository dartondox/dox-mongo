import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';

/// Fields that many commands have.
abstract final class Fields {
  static const String noAnswer =
      'the write concern w=0 is not supported: use w=1 or more';

  /// A write with `w: 0` has no errors and no counts, and the results here
  /// would be wrong.
  static void checkConcern(BsonDocument options) {
    BsonValue? concern = options['writeConcern'];
    BsonValue? nodes = concern is BsonDocument ? concern['w'] : null;
    bool isZero = switch (nodes) {
      BsonInt32(:int value) || BsonInt64(:int value) => value == 0,
      BsonDouble(:double value) => value == 0,
      _ => false,
    };
    if (isZero) throw const MongoException(noAnswer);
  }

  static void document(BsonWriter out, String name, BsonWritable value) {
    out.startDocument(name);
    value.writeFields(out);
    out.end();
  }

  static void optionalDocument(
    BsonWriter out,
    String name,
    BsonWritable? value,
  ) {
    if (value != null) document(out, name, value);
  }

  static void documents(
    BsonWriter out,
    String name,
    List<BsonWritable>? values,
  ) {
    if (values == null) return;
    out.startArray(name);
    for (BsonWritable value in values) {
      out.startDocument();
      value.writeFields(out);
      out.end();
    }
    out.end();
  }

  /// The options that most commands have.
  static void options(
    BsonWriter out,
    String? hint,
    BsonWritable? collation,
    Duration? maxTime,
    String? comment,
  ) {
    if (hint != null) out.writeString('hint', hint);
    optionalDocument(out, 'collation', collation);
    if (maxTime != null) {
      // rounded up: 0 means no limit
      out.writeInt('maxTimeMS', (maxTime.inMicroseconds + 999) ~/ 1000);
    }
    if (comment != null) out.writeString('comment', comment);
  }

  static const int _dollar = 0x24;

  /// Looks at the first name of the open document, whose fields start at
  /// [start]. The server sees `{title: 'x'}` in an update as a whole new
  /// document, and all other fields would be lost.
  static void checkUpdate(
    BsonWriter out,
    int start, {
    required bool isReplace,
  }) {
    bool isOperator = out.len > start && out.out[start + 1] == _dollar;
    if (isOperator != isReplace) return;
    throw ArgumentError(
      isReplace
          ? r'A document to replace another one can not start with an operator '
                r'like $set'
          : r'An update must start with an operator like $set. To change the '
                'whole document, use a replace',
    );
  }
}
