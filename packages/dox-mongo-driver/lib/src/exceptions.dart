import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/results.dart';

/// The server refused a command, or could not finish it.
class MongoServerException extends MongoException {
  const MongoServerException(
    super.message, {
    this.code = 0,
    this.codeName,
    super.labels,
  });

  /// The number of the error, eg. 11000 for a duplicate key. 0: the server
  /// gave none.
  final int code;

  /// The name of the [code], eg. `DuplicateKey`. Not all errors have one.
  final String? codeName;

  /// A document with the same value is there already, and an index is unique.
  bool get isDuplicateKey => _isDuplicateKey(code);

  static bool _isDuplicateKey(int code) =>
      code == 11000 || code == 11001 || code == 12582;

  @override
  MongoException relabeled(List<String> labels) => MongoServerException(
    message,
    code: code,
    codeName: codeName,
    labels: labels,
  );

  @override
  String toString() {
    String name = codeName == null ? '' : ' $codeName';
    return 'MongoServerException: $message (code $code$name)';
  }
}

/// Some of the writes of a call failed, or the servers did not confirm them in
/// time.
///
/// The others are done: [result] has what the server wrote.
final class MongoWriteException extends MongoServerException {
  MongoWriteException({
    required this.errors,
    required this.concernError,
    required this.result,
    this.document,
    super.labels,
  }) : super(
         errors.isEmpty ? concernError!.message : errors.first.message,
         code: errors.isEmpty ? concernError!.code : errors.first.code,
         codeName: errors.isEmpty ? concernError!.codeName : null,
       );

  /// The writes that failed. Empty when there is only a [concernError].
  final List<MongoWriteError> errors;

  /// The writes are done on one server, but the write concern was not reached.
  final MongoWriteConcernError? concernError;

  /// What was written before and besides the errors. It is empty for an
  /// `aggregate`, and for the `findOneAnd...` methods, which have the
  /// [document].
  final MongoBulkResult result;

  /// What `findOneAndUpdate`, `findOneAndReplace` or `findOneAndDelete` would
  /// give: the change is done, but the write concern was not reached. Null for
  /// all other writes, and when there was no document.
  final BsonDocument? document;

  /// True when one of the [errors] is a duplicate key.
  @override
  bool get isDuplicateKey {
    for (MongoWriteError error in errors) {
      if (error.isDuplicateKey) return true;
    }
    return false;
  }

  @override
  MongoException relabeled(List<String> labels) => MongoWriteException(
    errors: errors,
    concernError: concernError,
    result: result,
    document: document,
    labels: labels,
  );

  @override
  String toString() {
    String more = errors.length > 1 ? ', and ${errors.length - 1} more' : '';
    return 'MongoWriteException: $message (code $code)$more';
  }
}

/// A `bulkWrite` or an `insertMany` ended too early, after a part of it.
///
/// The driver can send a long list as more than one command. Here, one command
/// failed as a whole, eg. as the connection broke, and others were done
/// before. When the first command fails, you get its own error and not this
/// one.
///
/// After a timeout, a cancel or a broken connection, nobody knows what the
/// command that failed did: its writes can be done or not, and they are not in
/// [result]. The writes after it were not sent.
final class MongoBulkException extends MongoException {
  MongoBulkException({
    required this.cause,
    required this.result,
    required this.errors,
    this.concernError,
  }) : super(
         'the writes ended after a part of them: '
         // the text of another error can have values of the app
         '${cause is MongoException ? cause.message : cause.runtimeType}',
         // a transaction looks at them
         labels: cause is MongoException ? cause.labels : const <String>[],
       );

  /// Why it ended, eg. a [MongoTimeoutException] or a
  /// [MongoCancelledException]. It can also be an error of your `BsonCodec`.
  final Object cause;

  /// What the commands before it did.
  final MongoBulkResult result;

  /// The writes that the server refused before it.
  final List<MongoWriteError> errors;

  /// See [MongoWriteException.concernError].
  final MongoWriteConcernError? concernError;

  @override
  MongoException relabeled(List<String> labels) => MongoBulkException(
    cause: cause is MongoException
        ? (cause as MongoException).relabeled(labels)
        : cause,
    result: result,
    errors: errors,
    concernError: concernError,
  );

  @override
  String toString() => 'MongoBulkException: $message';
}

/// One write that failed.
final class MongoWriteError {
  const MongoWriteError({
    required this.index,
    required this.code,
    required this.message,
    this.details,
  });

  /// Its place in the list of the call. 0 for a call with one write.
  final int index;
  final int code;
  final String message;

  /// More of the server, eg. why a document does not pass the validator of its
  /// collection.
  final BsonDocument? details;

  bool get isDuplicateKey => MongoServerException._isDuplicateKey(code);

  @override
  String toString() => 'MongoWriteError: $message (code $code, index $index)';
}

/// The write concern was not reached, eg. in its time.
final class MongoWriteConcernError {
  const MongoWriteConcernError({
    required this.code,
    required this.message,
    this.codeName,
    this.details,
  });

  final int code;
  final String? codeName;
  final String message;
  final BsonDocument? details;

  @override
  String toString() => 'MongoWriteConcernError: $message (code $code)';
}

/// No connection: the server is not there, TLS did not work, the connection
/// broke, or no server could take the command in `serverSelectionTimeoutMS`. A
/// write that was on its way can be done or not.
final class MongoConnectionException extends MongoException {
  const MongoConnectionException(super.message, {super.labels});

  @override
  MongoException relabeled(List<String> labels) =>
      MongoConnectionException(message, labels: labels);

  @override
  String toString() => 'MongoConnectionException: $message';
}

/// No answer within the `requestTimeout` of the client, or a transaction that
/// did not work in its time. A write can be done or not.
final class MongoTimeoutException extends MongoException {
  const MongoTimeoutException(super.message, {super.labels, this.cause});

  /// The last error of a transaction that was tried again until its time was
  /// over. Null for all others.
  final MongoException? cause;

  @override
  MongoException relabeled(List<String> labels) =>
      MongoTimeoutException(message, labels: labels, cause: cause);

  @override
  String toString() => 'MongoTimeoutException: $message';
}

/// The app stopped the command with a `MongoCancelToken`. A write can be done
/// or not.
final class MongoCancelledException extends MongoException {
  const MongoCancelledException({super.labels})
    : super('the command was cancelled');

  @override
  MongoException relabeled(List<String> labels) =>
      MongoCancelledException(labels: labels);

  @override
  String toString() => 'MongoCancelledException: $message';
}
