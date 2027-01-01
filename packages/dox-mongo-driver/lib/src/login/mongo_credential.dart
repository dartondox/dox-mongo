/// Who logs in, and where.
final class MongoCredential {
  const MongoCredential({
    required this.user,
    required this.password,
    required this.source,
  });

  final String user;

  /// Null when the app gave none. A login then fails.
  final String? password;

  /// The database that knows the user.
  final String source;

  /// Never the user or the password.
  @override
  String toString() => 'MongoCredential(<hidden>)';
}
