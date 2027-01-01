import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';

/// Which servers can take a command, with the rules of the MongoDB specs
/// `server-selection` and `max-staleness`.
// ponytail: no list of servers to avoid in a retry. The specs want one only for
// sharded clusters, and for an option that is off by default.
final class ServerSelector {
  const ServerSelector({required this.heartbeat, required this.threshold});

  /// `heartbeatFrequencyMS`.
  final Duration heartbeat;

  /// `localThresholdMS`.
  final Duration threshold;

  /// The servers for a command, without the ones that answer much later than
  /// the fastest. [preference]: null for a write. Empty: there is none now.
  ///
  /// Throws a [MongoException] when there can never be one.
  List<ServerState> near(Topology topology, ReadPreference? preference) {
    List<ServerState> servers = suitable(topology, preference);
    if (servers.length < 2) return servers;
    int fastest = servers.first.roundTrip;
    for (ServerState server in servers) {
      if (server.roundTrip < fastest) fastest = server.roundTrip;
    }
    int latest = fastest + threshold.inMicroseconds;
    return <ServerState>[
      for (ServerState server in servers)
        if (server.roundTrip <= latest) server,
    ];
  }

  /// Like [near], with the late ones.
  List<ServerState> suitable(Topology topology, ReadPreference? preference) {
    String? why = topology.incompatible();
    if (why != null) throw MongoException(why);
    switch (topology.kind) {
      case TopologyKind.unknown:
        return const <ServerState>[];
      case TopologyKind.sharded:
        throw const MongoException(
          'the server is a mongos: sharded clusters are not supported',
        );
      case TopologyKind.single:
        ServerState server = topology.servers.single;
        if (server.kind == ServerKind.mongos) {
          throw const MongoException(
            'the server is a mongos: sharded clusters are not supported',
          );
        }
        return <ServerState>[if (server.kind != ServerKind.unknown) server];
      case TopologyKind.noPrimary || TopologyKind.withPrimary:
        return _ofSet(topology, preference ?? const ReadPreference());
    }
  }

  List<ServerState> _ofSet(Topology topology, ReadPreference preference) {
    _checkStaleness(preference.maxStaleness);
    ServerState? primary = topology.primary;
    List<ServerState> primaries = <ServerState>[?primary];
    switch (preference.mode) {
      case ReadMode.primary:
        return primaries;
      case ReadMode.primaryPreferred:
        return primary != null ? primaries : _secondaries(topology, preference);
      case ReadMode.secondary:
        return _secondaries(topology, preference);
      case ReadMode.secondaryPreferred:
        List<ServerState> found = _secondaries(topology, preference);
        return found.isEmpty ? primaries : found;
      case ReadMode.nearest:
        return _tagged(preference, <ServerState>[
          ...primaries,
          ..._fresh(topology, preference.maxStaleness),
        ]);
    }
  }

  List<ServerState> _secondaries(
    Topology topology,
    ReadPreference preference,
  ) => _tagged(preference, _fresh(topology, preference.maxStaleness));

  /// The servers of the first set of tags that has some.
  static List<ServerState> _tagged(
    ReadPreference preference,
    List<ServerState> servers,
  ) {
    if (preference.tagSets.isEmpty) return servers;
    for (List<ReadTag> tags in preference.tagSets) {
      List<ServerState> found = <ServerState>[
        for (ServerState server in servers)
          if (tags.every(server.tags.contains)) server,
      ];
      if (found.isNotEmpty) return found;
    }
    return const <ServerState>[];
  }

  // ---- staleness ----

  static const Duration _leastStaleness = Duration(seconds: 90);

  /// How often a primary with no work writes.
  static const Duration _idleWrite = Duration(seconds: 10);

  void _checkStaleness(Duration? most) {
    if (most == null) return;
    if (most < _leastStaleness || most < heartbeat + _idleWrite) {
      throw const MongoException(
        'maxStalenessSeconds must be at least 90, and 10 s more than '
        'heartbeatFrequencyMS',
      );
    }
  }

  /// The secondaries that are not more behind than [most].
  List<ServerState> _fresh(Topology topology, Duration? most) {
    List<ServerState> servers = <ServerState>[
      for (ServerState server in topology.servers)
        if (server.kind == ServerKind.secondary) server,
    ];
    if (most == null) return servers;
    ServerState? primary = topology.primary;
    int newest = 0;
    for (ServerState server in servers) {
      if (server.lastWrite > newest) newest = server.lastWrite;
    }
    return <ServerState>[
      for (ServerState server in servers)
        if ((primary == null
                    ? newest - server.lastWrite
                    : (server.checkedAt - server.lastWrite) -
                          (primary.checkedAt - primary.lastWrite)) +
                heartbeat.inMilliseconds <=
            most.inMilliseconds)
          server,
    ];
  }
}
