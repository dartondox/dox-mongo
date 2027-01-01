/// The base of all errors of this driver, so one `on` can catch them all.
class MongoException implements Exception {
  const MongoException(this.message);

  /// What went wrong. Never a password or a connection string.
  final String message;

  @override
  String toString() => 'MongoException: $message';
}
