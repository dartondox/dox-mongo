import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// What the servers are together.
enum TopologyKind { unknown, single, noPrimary, withPrimary, sharded }

/// All that is known of the servers of a client, with the rules of the MongoDB
/// spec `server-discovery-and-monitoring`. It never changes: [update] gives
/// another one.
final class Topology {
  Topology._(
    this._kind,
    this._setName,
    this._servers, [
    this._maxSetVersion,
    this._maxElectionId,
  ]);

  /// Before the first answer.
  factory Topology(MongoSettings settings) => Topology._(
    settings.directConnection
        ? TopologyKind.single
        : settings.replicaSet != null
        ? TopologyKind.noPrimary
        : TopologyKind.unknown,
    settings.replicaSet,
    <MongoHost, ServerState>{
      for (MongoHost host in settings.hosts) host: ServerState.unknown(host),
    },
  );

  TopologyKind _kind;
  String? _setName;
  int? _maxSetVersion;
  ObjectId? _maxElectionId;
  final Map<MongoHost, ServerState> _servers;

  TopologyKind get kind => _kind;
  String? get setName => _setName;
  int? get maxSetVersion => _maxSetVersion;
  ObjectId? get maxElectionId => _maxElectionId;
  Iterable<ServerState> get servers => _servers.values;
  ServerState? operator [](MongoHost host) => _servers[host];

  bool get isReplicaSet =>
      _kind == TopologyKind.noPrimary || _kind == TopologyKind.withPrimary;

  ServerState? get primary {
    for (ServerState server in servers) {
      if (server.kind == ServerKind.primary) return server;
    }
    return null;
  }

  /// How long a session can be idle: the shortest time of all servers with
  /// data. Null: one of them has no sessions.
  late final int? sessionMinutes = _sessionMinutes();

  int? _sessionMinutes() {
    int? least;
    for (ServerState server in servers) {
      if (!server.kind.hasData) continue;
      int? minutes = server.sessionMinutes;
      if (minutes == null) return null;
      if (least == null || minutes < least) least = minutes;
    }
    return least;
  }

  /// 7.0 and 9.0, see `wireversion-featurelist` of the specs.
  static const int oldestWire = 21;
  static const int newestWire = 29;

  /// Why this driver can not work with one of the servers. Null: it can.
  String? incompatible({int oldest = oldestWire, int newest = newestWire}) {
    for (ServerState server in servers) {
      if (server.kind == ServerKind.unknown) continue;
      if (server.newestWire < oldest) {
        return 'the server is too old: MongoDB 7.0 or newer is needed '
            '(${server.host} has the wire version ${server.newestWire}, and '
            '$oldest is needed)';
      }
      if (server.oldestWire > newest) {
        return 'the server ${server.host} is too new for this version of the '
            'driver: it needs the wire version ${server.oldestWire}, and the '
            'driver has $newest';
      }
    }
    return null;
  }

  // ---- changes ----

  /// With the news of one server. News of a server that is not in it change
  /// nothing, and old news too.
  Topology update(ServerState news) {
    ServerState? known = _servers[news.host];
    TopologyVersion? version = known?.topologyVersion;
    if (known == null ||
        version != null && version.compareTo(news.topologyVersion) > 0) {
      return this;
    }
    return Topology._(
        _kind,
        _setName,
        Map<MongoHost, ServerState>.of(_servers),
        _maxSetVersion,
        _maxElectionId,
      )
      .._wrong = _wrong
      .._apply(news);
  }

  /// With the [hosts] that DNS has now, while no server answered yet.
  Topology withSeeds(List<MongoHost> hosts) =>
      Topology._(_kind, _setName, <MongoHost, ServerState>{
        for (MongoHost host in hosts)
          host: _servers[host] ?? ServerState.unknown(host),
      });

  /// An error that came with [version] is from before the last news of [host].
  bool isOld(MongoHost host, TopologyVersion? version) {
    TopologyVersion? known = _servers[host]?.topologyVersion;
    return known != null && known.compareTo(version) >= 0;
  }

  void _apply(ServerState news) {
    _servers[news.host] = news;
    ServerKind kind = news.kind;
    switch (_kind) {
      case TopologyKind.single:
        String? wanted = _setName;
        if (wanted != null &&
            kind != ServerKind.unknown &&
            news.setName != wanted) {
          _servers[news.host] = ServerState.unknown(
            news.host,
            error: _wrongSet(news),
          );
        }
      case TopologyKind.unknown when kind == ServerKind.standalone:
        // one of many seeds: it is no member of the set that we look for
        _servers.length == 1
            ? _kind = TopologyKind.single
            : _servers.remove(news.host);
      case TopologyKind.unknown when kind == ServerKind.mongos:
        _kind = TopologyKind.sharded;
      case TopologyKind.sharded:
        if (kind != ServerKind.unknown && kind != ServerKind.mongos) {
          _servers.remove(news.host);
        }
      case TopologyKind.unknown
          when kind == ServerKind.unknown || kind == ServerKind.ghost:
        break;
      case TopologyKind.unknown ||
          TopologyKind.noPrimary ||
          TopologyKind.withPrimary:
        _applyMember(news);
        _kind = primary == null
            ? TopologyKind.noPrimary
            : TopologyKind.withPrimary;
    }
  }

  void _applyMember(ServerState news) {
    switch (news.kind) {
      case ServerKind.unknown || ServerKind.ghost:
        break;
      case ServerKind.standalone || ServerKind.mongos:
        _servers.remove(news.host);
      case ServerKind.primary:
        _applyPrimary(news);
      case ServerKind.secondary || ServerKind.arbiter || ServerKind.other:
        if (!_isOfSet(news)) return;
        // the list of the primary is the right one
        if (_kind != TopologyKind.withPrimary) _addMembers(news);
        if (news.me != null && news.me != '${news.host}') {
          _servers.remove(news.host);
        }
    }
  }

  /// A member of another set is removed.
  bool _isOfSet(ServerState news) {
    _setName ??= news.setName;
    if (_setName == news.setName) return true;
    _servers.remove(news.host);
    _wrong = _wrongSet(news);
    return false;
  }

  /// The last server that was removed as it has another set, for the error
  /// when no server is left.
  String? get wrong => _wrong;
  String? _wrong;

  String _wrongSet(ServerState news) =>
      'the server ${news.host} is '
      '${news.setName == null ? 'in no replica set' : 'in the replica set '
                '"${news.setName}"'}, '
      'and not in "$_setName"';

  void _addMembers(ServerState news) {
    for (MongoHost host in news.members) {
      if (_servers.length >= ServerState.maxMembers) return;
      _servers[host] ??= ServerState.unknown(host);
    }
  }

  void _applyPrimary(ServerState news) {
    if (!_isOfSet(news)) return;
    if (_isStalePrimary(news)) {
      _servers[news.host] = ServerState.unknown(
        news.host,
        error:
            'primary marked stale due to electionId/setVersion mismatch, '
            '(${news.electionId}, ${news.setVersion}) is stale compared to '
            '($_maxElectionId, $_maxSetVersion)',
      );
      return;
    }
    _maxElectionId = news.electionId;
    _maxSetVersion = news.setVersion;
    for (ServerState server in _servers.values.toList()) {
      if (server.kind == ServerKind.primary && server.host != news.host) {
        _servers[server.host] = ServerState.unknown(
          server.host,
          error: 'primary marked stale due to discovery of newer primary',
        );
      }
    }
    _servers.removeWhere(
      (MongoHost host, ServerState _) => !news.members.contains(host),
    );
    _addMembers(news);
  }

  /// Of an election before the last one that we know: it does not know yet that
  /// it lost. A missing number is less than each other one.
  bool _isStalePrimary(ServerState news) {
    int order = _compareIds(news.electionId, _maxElectionId);
    return order < 0 ||
        order == 0 && (news.setVersion ?? -1) < (_maxSetVersion ?? -1);
  }

  static int _compareIds(ObjectId? a, ObjectId? b) => a == null || b == null
      ? (a == null ? 0 : 1) - (b == null ? 0 : 1)
      : a.compareTo(b);

  // ---- for the other isolates ----

  void write(BsonWriter out) {
    out.writeString('kind', _kind.name);
    if (_setName != null) out.writeString('setName', _setName!);
    if (_wrong != null) out.writeString('wrong', _wrong!);
    out.startArray('servers');
    for (ServerState server in servers) {
      server.write(out);
    }
    out.end();
  }

  /// It can only be read, as it has no [maxElectionId].
  factory Topology.read(BsonDocument from) => Topology._(
    TopologyKind.values.byName(from.getString('kind')),
    from.getStringOrNull('setName'),
    <MongoHost, ServerState>{
      for (BsonValue value in from.getArray('servers').values)
        if (ServerState.read(value as BsonDocument) case ServerState server)
          server.host: server,
    },
  ).._wrong = from.getStringOrNull('wrong');
}
