/// The address of one MongoDB server.
final class MongoHost {
  const MongoHost(this.host, [this.port = defaultPort]);

  /// A server on this machine, at the Unix socket [path].
  const MongoHost.socket(String path) : host = path, port = 0;

  static const int defaultPort = 27017;

  /// A name, an IP address with no brackets, or the path of a Unix socket.
  final String host;

  /// 0 for a Unix socket.
  final int port;

  /// Only a path can have a slash, see [MongoHost.socket].
  bool get isSocket => host.contains('/');

  @override
  bool operator ==(Object other) =>
      other is MongoHost && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  /// As in a connection string, eg. `[::1]:27017`.
  @override
  String toString() {
    if (isSocket) return host;
    return host.contains(':') ? '[$host]:$port' : '$host:$port';
  }
}
