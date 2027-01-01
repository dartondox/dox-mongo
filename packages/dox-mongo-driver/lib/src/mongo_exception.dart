/// The base of all errors of this driver, so one `on` can catch them all.
class MongoException implements Exception {
  const MongoException(this.message, {this.labels = const <String>[]});

  /// What went wrong. Never a password or a connection string.
  final String message;

  /// What can be done about it, from the server and the driver, eg.
  /// `RetryableWriteError` or [transient].
  final List<String> labels;

  /// The whole transaction can run again, and it can work then.
  static const String transient = 'TransientTransactionError';

  /// Nobody knows if the transaction was committed. The commit can run again.
  static const String unknownCommit = 'UnknownTransactionCommitResult';

  bool hasLabel(String label) => labels.contains(label);

  /// For the driver. The same error with one more label.
  MongoException withLabel(String label) =>
      hasLabel(label) ? this : relabeled(<String>[...labels, label]);

  /// For the driver. The same error with other labels.
  MongoException relabeled(List<String> labels) =>
      MongoException(message, labels: labels);

  @override
  String toString() => 'MongoException: $message';
}
