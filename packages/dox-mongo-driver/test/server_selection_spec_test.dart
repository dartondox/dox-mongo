import 'dart:convert';
import 'dart:io';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:dox_mongo_driver/src/topology/server_selector.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_url.dart';
import 'package:test/test.dart';

import 'specs.dart';

const Map<String, String> _kinds = <String, String>{
  'Unknown': 'unknown',
  'Single': 'single',
  'ReplicaSetNoPrimary': 'noPrimary',
  'ReplicaSetWithPrimary': 'withPrimary',
};

/// The fields of `hello` that make a server of this kind.
const Map<String, Map<String, Object?>> _hellos =
    <String, Map<String, Object?>>{
      'RSPrimary': <String, Object?>{'setName': 's', 'isWritablePrimary': true},
      'RSSecondary': <String, Object?>{'setName': 's', 'secondary': true},
      'RSArbiter': <String, Object?>{'setName': 's', 'arbiterOnly': true},
      'RSOther': <String, Object?>{'setName': 's', 'hidden': true},
      'RSGhost': <String, Object?>{'isreplicaset': true},
      'Standalone': <String, Object?>{},
    };

MongoHost _hostOf(Object? server) => MongoUrl.readHost(
  (server! as Map<String, Object?>)['address']! as String,
  1,
);

ServerState _stateOf(Object? json) {
  Map<String, Object?> server = json! as Map<String, Object?>;
  Map<String, Object?>? hello = _hellos[server['type']];
  if (hello == null) return ServerState.unknown(_hostOf(server));
  return ServerState.fromHello(
    _hostOf(server),
    BsonDocument.fromExtendedJson(
      jsonEncode(<String, Object?>{
        ...hello,
        'tags': ?server['tags'],
        'lastWrite': ?_lastWrite(server['lastWrite']),
        'maxWireVersion': 21,
      }),
    ),
    checkedAt: server['lastUpdateTime'] as int? ?? 0,
    roundTrip: ((server['avg_rtt_ms'] as num? ?? 0) * 1000).round(),
  );
}

/// The files write the date as a number.
Object? _lastWrite(Object? json) => json == null
    ? null
    : <String, Object?>{
        'lastWriteDate': <String, Object?>{
          r'$date': (json as Map<String, Object?>)['lastWriteDate'],
        },
      };

ReadPreference _preferenceOf(Map<String, Object?> json) {
  String mode = json['mode'] as String? ?? 'Primary';
  int? staleness = json['maxStalenessSeconds'] as int?;
  return ReadPreference(
    mode: ReadMode.values.byName(mode[0].toLowerCase() + mode.substring(1)),
    maxStaleness: staleness == null ? null : Duration(seconds: staleness),
    tagSets: <List<ReadTag>>[
      for (Object? tags in json['tag_sets'] as List<Object?>? ?? <Object?>[])
        <ReadTag>[
          for (MapEntry<String, Object?> tag
              in (tags! as Map<String, Object?>).entries)
            ReadTag(tag.key, tag.value! as String),
        ],
    ],
  );
}

Topology _topologyOf(Map<String, Object?> json) {
  BsonWriter out = BsonWriter()
    ..startDocument()
    ..writeString('kind', _kinds[json['type']]!)
    ..startArray('servers');
  for (Object? server in json['servers']! as List<Object?>) {
    _stateOf(server).write(out);
  }
  out
    ..end()
    ..end();
  return Topology.read(BsonDocument.fromBytes(out.toBytes()));
}

void _run(Map<String, Object?> json) {
  Topology topology = _topologyOf(
    json['topology_description']! as Map<String, Object?>,
  );
  ReadPreference? preference = json['operation'] == 'write'
      ? null
      : _preferenceOf(json['read_preference']! as Map<String, Object?>);
  ServerSelector selector = ServerSelector(
    heartbeat: Duration(
      milliseconds: json['heartbeatFrequencyMS'] as int? ?? 10000,
    ),
    threshold: const Duration(milliseconds: 15),
  );
  if (json['error'] == true) {
    expect(
      () => selector.near(topology, preference),
      throwsA(isA<MongoException>()),
    );
    return;
  }
  Set<MongoHost> hosts(List<ServerState> servers) => <MongoHost>{
    for (ServerState server in servers) server.host,
  };
  Set<MongoHost> wanted(String name) =>
      (json[name]! as List<Object?>).map(_hostOf).toSet();
  expect(
    hosts(selector.suitable(topology, preference)),
    wanted('suitable_servers'),
  );
  expect(
    hosts(selector.near(topology, preference)),
    wanted('in_latency_window'),
  );
}

String? _skip(Map<String, Object?> json) {
  String type =
      (json['topology_description']! as Map<String, Object?>)['type']!
          as String;
  if (type == 'Sharded' || type == 'LoadBalanced') {
    return 'the driver has no sharded clusters and load balancers';
  }
  if (json['deprioritized_servers'] != null) {
    return 'only for sharded clusters and enableOverloadRetargeting';
  }
  Map<String, Object?> preference =
      json['read_preference']! as Map<String, Object?>;
  if ((preference['mode'] ?? 'Primary') == 'Primary' &&
      preference['maxStalenessSeconds'] != null) {
    return 'the connection string refuses it, see mongo_url_test.dart';
  }
  return null;
}

void main() {
  for (String root in const <String>[
    'server-selection/tests/server_selection',
    'max-staleness/tests',
  ]) {
    Directory folder = Specs.folder(root);
    List<String> paths = <String>[
      for (FileSystemEntity entry in folder.listSync(recursive: true))
        if (entry is Directory) entry.path.substring(folder.path.length),
    ]..sort();
    for (String path in paths) {
      Map<String, Map<String, Object?>> files = Specs.read('$root$path');
      if (files.isEmpty) continue;
      group('$root$path', () {
        for (MapEntry<String, Map<String, Object?>> file in files.entries) {
          test(file.key, () => _run(file.value), skip: _skip(file.value));
        }
      });
    }
  }
}
