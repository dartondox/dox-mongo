import 'package:dox_mongo/dox_mongo.dart';

/// Runs a write. When it is done on the primary, and only the other servers of
/// the write concern did not answer in time, that is no error here: a second
/// try would run a job again, or count it two times.
abstract final class Written {
  /// The write concern was too slow, or the replica set can not reach it. With
  /// any other code, eg. when the primary steps down, the write can be undone.
  static const Set<int> _isDone = <int>{64, 79, 100};

  static bool _has(MongoWriteException error) =>
      error.errors.isEmpty && _isDone.contains(error.concernError?.code);

  static Future<void> run(Future<void> Function() write) async {
    try {
      await write();
    } on MongoWriteException catch (error) {
      if (!_has(error)) rethrow;
    }
  }

  /// How many documents [delete] deleted.
  static Future<int> count(Future<MongoDeleteResult> Function() delete) async {
    try {
      return (await delete()).deletedCount;
    } on MongoWriteException catch (error) {
      if (!_has(error)) rethrow;
      return error.result.deletedCount;
    }
  }
}
