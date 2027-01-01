import 'dart:convert';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:dox_mongo_driver/src/topology/server_error.dart';
import 'package:dox_mongo_driver/src/topology/server_monitor.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';
import 'package:dox_mongo_driver/src/url/mongo_url.dart';
import 'package:test/test.dart';

import 'specs.dart';

const String _folder = 'server-discovery-and-monitoring/tests';

const Map<String, TopologyKind> _topologies = <String, TopologyKind>{
  'Unknown': TopologyKind.unknown,
  'Single': TopologyKind.single,
  'ReplicaSetNoPrimary': TopologyKind.noPrimary,
  'ReplicaSetWithPrimary': TopologyKind.withPrimary,
  'Sharded': TopologyKind.sharded,
};

const Map<String, ServerKind> _servers = <String, ServerKind>{
  'Unknown': ServerKind.unknown,
  'PossiblePrimary': ServerKind.unknown,
  'Standalone': ServerKind.standalone,
  'Mongos': ServerKind.mongos,
  'RSPrimary': ServerKind.primary,
  'RSSecondary': ServerKind.secondary,
  'RSArbiter': ServerKind.arbiter,
  'RSOther': ServerKind.other,
  'RSGhost': ServerKind.ghost,
};

/// Why a file is not for this driver. Null: it is.
String? _skip(String name, Map<String, Object?> test) =>
    (name.contains('pre-6.0') || jsonEncode(test).contains('electionId')) &&
        RegExp(r'"(setVersion|electionId)".*"maxWireVersion":(9|16)\b')
            .hasMatch(jsonEncode(test))
    ? 'the order of elections of servers before 6.0'
    : null;

/// One file: the answers of servers, and what the client must know then.
final class _Case {
  _Case(this._test)
    : _topology = Topology(MongoSettings.fromUrl(_test['uri']! as String)) {
    _addPools();
  }

  final Map<String, Object?> _test;
  Topology _topology;

  /// The generation of the pool of each server.
  final Map<MongoHost, int> _pools = <MongoHost, int>{};

  void _addPools() {
    for (ServerState server in _topology.servers) {
      _pools[server.host] ??= 0;
    }
  }

  static MongoHost _hostOf(Object? text) =>
      MongoUrl.readHost(text! as String, 1);

  static BsonDocument _document(Object? json) =>
      BsonDocument.fromExtendedJson(jsonEncode(json));

  void run() {
    for (Object? value in _test['phases']! as List<Object?>) {
      Map<String, Object?> phase = value! as Map<String, Object?>;
      for (Object? response
          in phase['responses'] as List<Object?>? ?? const <Object?>[]) {
        _answer(response! as List<Object?>);
      }
      for (Object? error
          in phase['applicationErrors'] as List<Object?>? ??
              const <Object?>[]) {
        _error(error! as Map<String, Object?>);
      }
      // what the other isolates get must be the same
      BsonWriter out = BsonWriter()..startDocument();
      _topology.write(out);
      out.end();
      Topology copy = Topology.read(BsonDocument.fromBytes(out.toBytes()));
      Map<String, Object?> outcome = phase['outcome']! as Map<String, Object?>;
      _check(_topology, outcome, phase['description']);
      _check(copy, <String, Object?>{
        for (String name in outcome.keys)
          if (!name.startsWith('max')) name: outcome[name],
      }, phase['description']);
    }
  }

  void _answer(List<Object?> response) {
    MongoHost host = _hostOf(response[0]);
    Map<String, Object?> hello = response[1]! as Map<String, Object?>;
    // the monitor makes an error of an answer that is not ok
    bool isBad = hello.isEmpty || hello['ok'] == 0;
    _topology = _topology.update(
      isBad
          ? ServerState.unknown(host, error: 'no answer')
          : ServerState.fromHello(host, _document(hello)),
    );
    _addPools();
    if (isBad) _pools[host] = _pools[host]! + 1;
  }

  void _error(Map<String, Object?> error) {
    MongoHost host = _hostOf(error['address']);
    int generation = error['generation'] as int? ?? _pools[host]!;
    // the driver drops those of a connection that is not ready in the cluster
    if (error['when'] == 'beforeHandshakeCompletes') return;
    ServerError? change = switch (error['type']) {
      'network' => ServerError.network(host, 'broken', generation),
      'timeout' => ServerError.of(
        host,
        const MongoTimeoutException('late'),
        null,
        generation,
      ),
      _ => _ofAnswer(host, _document(error['response']), generation),
    };
    Topology? next = change?.change(_topology);
    if (next == null || generation < _pools[host]!) return;
    _topology = next;
    if (change!.clears) _pools[host] = generation + 1;
  }

  static ServerError? _ofAnswer(
    MongoHost host,
    BsonDocument answer,
    int generation,
  ) {
    BsonDocument? concern = answer.getDocumentOrNull('writeConcernError');
    return ServerError.of(
      host,
      concern == null
          ? MongoServerException(
              answer.getStringOrNull('errmsg') ?? '',
              code: answer.getIntOrNull('code') ?? 0,
            )
          : MongoWriteException(
              errors: const <MongoWriteError>[],
              concernError: MongoWriteConcernError(
                code: concern.getInt('code'),
                message: concern.getStringOrNull('errmsg') ?? '',
              ),
              result: const MongoBulkResult(),
            ),
      TopologyVersion.of(answer['topologyVersion']),
      generation,
    );
  }

  void _check(Topology topology, Map<String, Object?> outcome, Object? phase) {
    String reason = '$phase';
    expect(topology.kind, _topologies[outcome['topologyType']], reason: reason);
    expect(topology.setName, outcome['setName'], reason: reason);
    expect(
      topology.sessionMinutes,
      outcome['logicalSessionTimeoutMinutes'],
      reason: reason,
    );
    if (outcome.containsKey('maxSetVersion')) {
      expect(topology.maxSetVersion, outcome['maxSetVersion'], reason: reason);
    }
    if (outcome.containsKey('maxElectionId')) {
      expect(
        topology.maxElectionId?.toString(),
        _idOf(outcome['maxElectionId']),
        reason: reason,
      );
    }
    bool? isCompatible = outcome['compatible'] as bool?;
    if (isCompatible != null) {
      // the versions that the files were made for
      expect(
        topology.incompatible(newest: 25) == null,
        isCompatible,
        reason: reason,
      );
    }
    Map<String, Object?> servers = outcome['servers']! as Map<String, Object?>;
    expect(
      topology.servers.map((ServerState server) => server.host).toSet(),
      servers.keys.map(_hostOf).toSet(),
      reason: reason,
    );
    for (MapEntry<String, Object?> e in servers.entries) {
      Map<String, Object?> wanted = e.value! as Map<String, Object?>;
      MongoHost host = _hostOf(e.key);
      ServerState server = topology[host]!;
      String why = '$reason, $host';
      expect(server.kind, _servers[wanted['type']], reason: why);
      expect(server.setName, wanted['setName'], reason: why);
      for (String name in wanted.keys) {
        Object? value = wanted[name];
        switch (name) {
          case 'setVersion':
            expect(server.setVersion, value, reason: why);
          case 'electionId':
            expect(server.electionId?.toString(), _idOf(value), reason: why);
          case 'topologyVersion':
            TopologyVersion? version = value == null
                ? null
                : TopologyVersion.of(_document(value));
            expect(
              server.topologyVersion?.process,
              version?.process,
              reason: why,
            );
            expect(
              server.topologyVersion?.counter,
              version?.counter,
              reason: why,
            );
          case 'pool':
            expect(
              _pools[host],
              (value! as Map<String, Object?>)['generation'],
              reason: why,
            );
          case 'error':
            expect(server.error, contains('marked stale'), reason: why);
        }
      }
    }
  }

  static String? _idOf(Object? value) =>
      value == null ? null : (value as Map<String, Object?>)[r'$oid'] as String;
}

void main() {
  for (String name in const <String>['single', 'rs', 'sharded', 'errors']) {
    group(name, () {
      Map<String, Map<String, Object?>> files = Specs.read('$_folder/$name');
      for (MapEntry<String, Map<String, Object?>> file in files.entries) {
        test(
          file.key,
          () => _Case(file.value).run(),
          skip: _skip(file.key, file.value),
        );
      }
    });
  }

  group('the average time of an answer', () {
    Map<String, Map<String, Object?>> files = Specs.read(
      'server-selection/tests/rtt',
    );
    for (MapEntry<String, Map<String, Object?>> file in files.entries) {
      test(file.key, () {
        Map<String, Object?> json = file.value;
        AverageTime time = AverageTime();
        Object? before = json['avg_rtt_ms'];
        if (before is num) time.add((before * 1000).round());
        time.add(((json['new_rtt_ms']! as num) * 1000).round());
        expect(time.value, closeTo((json['new_avg_rtt']! as num) * 1000, 1));
      });
    }
  });
}
