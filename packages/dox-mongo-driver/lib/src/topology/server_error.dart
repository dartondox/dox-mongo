import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';

/// An error of a command that says something about its server: nothing else may
/// go there until the next check.
final class ServerError {
  const ServerError._(
    this.host,
    this.text, {
    required this.generation,
    required this.clears,
    required this.isState,
    this.version,
  });

  /// The connection broke. [generation]: of that connection.
  const ServerError.network(MongoHost host, String text, int generation)
    : this._(host, text, generation: generation, clears: true, isState: false);

  /// Null when [error] says nothing about the server. [version]: the
  /// `topologyVersion` that came with the error.
  static ServerError? of(
    MongoHost host,
    MongoException error,
    TopologyVersion? version,
    int generation,
  ) {
    if (error is MongoConnectionException) {
      return ServerError.network(host, error.message, generation);
    }
    if (error is! MongoServerException) return null;
    int code = error is MongoWriteException
        // the errors of single writes are never about the server
        ? error.concernError?.code ?? -1
        : error.code;
    if (!isStateChange(code, error.message)) return null;
    return ServerError._(
      host,
      error.message,
      generation: generation,
      clears: _shutdown.contains(code),
      isState: true,
      version: version,
    );
  }

  /// The server stops.
  static const Set<int> _shutdown = <int>{11600, 91};

  /// The server is no primary any more, or takes no commands now.
  static const Set<int> _state = <int>{
    ..._shutdown,
    ...<int>{11602, 13436, 189},
    ...<int>{10107, 13435, 10058},
  };

  /// Only an error with no [code] is judged by its text.
  static bool isStateChange(int code, String message) => code != 0
      ? _state.contains(code)
      : message.contains('not master') ||
            message.contains('node is recovering');

  final MongoHost host;
  final String text;

  /// Of the connection, see `PoolConnection.generation`.
  final int generation;

  /// The other connections to the server are bad too.
  final bool clears;

  /// The server said it. Else the connection broke.
  final bool isState;
  final TopologyVersion? version;

  /// What [topology] becomes, or null when the error is older than its news.
  /// For an error of the connection, the pool knows that.
  Topology? change(Topology topology) =>
      isState && topology.isOld(host, version) || topology[host] == null
      ? null
      : topology.update(
          ServerState.unknown(host, error: text, topologyVersion: version),
        );

  // ---- for the watch ----

  void write(BsonWriter out) {
    out
      ..writeString('host', host.host)
      ..writeInt('port', host.port)
      ..writeString('text', text)
      ..writeInt('generation', generation)
      ..writeBool('clears', clears)
      ..writeBool('isState', isState);
    version?.write(out);
  }

  factory ServerError.read(BsonDocument from) => ServerError._(
    MongoHost(from.getString('host'), from.getInt('port')),
    from.getString('text'),
    generation: from.getInt('generation'),
    clears: from.getBool('clears'),
    isState: from.getBool('isState'),
    version: TopologyVersion.of(from['topologyVersion']),
  );
}
