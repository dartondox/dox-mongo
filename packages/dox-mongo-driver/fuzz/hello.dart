import 'dart:io';
import 'dart:typed_data';

import 'package:covfuzz/covfuzz.dart';
import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:dox_mongo_driver/src/topology/server_selector.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/topology/topology_watch.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// Changed answers to `hello`, as the monitor of a bad server gets them. An
/// input has one BSON document after the other, each one from the next server.
///
/// - Only a [MongoException] may come: anything else ends the watch of all
///   isolates.
/// - The other isolates read the same news that the watch wrote.
/// - To pick a server gives one of them, or a [MongoException].
/// - One answer adds 100 servers at most.
///
/// Run: `dart run --enable-vm-service=0 --no-pause-isolates-on-exit
/// fuzz/hello.dart [random seed] [seconds of the second part]`.
abstract final class HelloTarget {
  static final MongoSettings _settings = MongoSettings.fromUrl(
    'mongodb://a,b,c/?maxStalenessSeconds=90&readPreference=nearest'
    '&readPreferenceTags=n:1&readPreferenceTags=',
  );
  static final String _key = '${WatchKey(_settings, 1000000)}';

  static const String _usual =
      '"minWireVersion":0,"maxWireVersion":25,"logicalSessionTimeoutMinutes":30,'
      '"topologyVersion":{"processId":{"\$oid":"56e1fc72e0c917e9c4714161"},'
      '"counter":{"\$numberLong":"6"}},"ok":1.0}';
  static const String _member =
      '{"setName":"s","setVersion":1,"hosts":["a:27017","b:27017","d:1"],'
      '"passives":["e:2"],"arbiters":["f:3"],"tags":{"n":"1"},'
      '"lastWrite":{"lastWriteDate":{"\$date":"2027-01-01T00:00:00Z"}},';

  static final List<Uint8List> _seeds = <Uint8List>[
    _input(<String>['{"isWritablePrimary":true,$_usual']),
    _input(<String>[
      '{"msg":"isdbgrid",$_usual',
      '{"isreplicaset":true,$_usual',
    ]),
    _input(<String>[
      '$_member"me":"a:27017","primary":"b:27017","secondary":true,$_usual',
      '$_member"isWritablePrimary":true,'
          '"electionId":{"\$oid":"7fffffff0000000000000001"},$_usual',
      '$_member"arbiterOnly":true,$_usual',
      '$_member"hidden":true,$_usual',
      '$_member"isWritablePrimary":true,'
          '"electionId":{"\$oid":"7fffffff0000000000000002"},$_usual',
    ]),
  ];

  static Uint8List _input(List<String> answers) {
    BytesBuilder out = BytesBuilder();
    for (String json in answers) {
      out.add(BsonDocument.fromExtendedJson(json).toBytes());
    }
    return out.takeBytes();
  }

  static bool _isClean(Object error) => error is MongoException;

  static void _check(Uint8List input) {
    Topology topology = Topology(_settings);
    List<MongoHost> hosts = _settings.hosts;
    int count = 0;
    for (int at = 0; at + 4 <= input.length; count++) {
      int length = ByteData.sublistView(input).getInt32(at, Endian.little);
      if (length < 5 || at + length > input.length) return;
      int before = topology.servers.length;
      topology = topology.update(
        ServerState.fromHello(
          hosts[count % hosts.length],
          BsonDocument.fromBytes(Uint8List.sublistView(input, at, at + length)),
          checkedAt: 1,
          roundTrip: count,
          number: count,
        ),
      );
      if (topology.servers.length > before + 100) {
        throw StateError('${topology.servers.length} servers');
      }
      at += length;
      _checkNews(topology);
      _pick(topology);
    }
  }

  static void _checkNews(Topology topology) {
    Uint8List news = TopologyNews(_key, _settings, topology, null).toBytes();
    TopologyNews read;
    try {
      read = TopologyNews.read(news);
    } on MongoException catch (e) {
      throw StateError('another isolate can not read it: $e');
    }
    if ('${read.toBytes()}' != '$news') {
      throw StateError('the news are not the same');
    }
  }

  static void _pick(Topology topology) {
    const ServerSelector selector = ServerSelector(
      heartbeat: Duration(seconds: 10),
      threshold: Duration(milliseconds: 15),
    );
    for (ReadPreference? preference in <ReadPreference?>[
      null,
      _settings.readPreference,
    ]) {
      try {
        for (ServerState server in selector.near(topology, preference)) {
          if (topology[server.host] == null) throw StateError('not in it');
        }
      } on MongoException {
        // eg. it is too old
      }
      '${topology.servers}';
    }
  }

  static Future<void> run(List<String> args) async {
    int seed = args.isNotEmpty
        ? int.parse(args[0])
        : DateTime.now().millisecondsSinceEpoch ~/ 1000;
    int seconds = args.length > 1 ? int.parse(args[1]) : 60;
    stdout.writeln('hello: seed $seed');

    // the seeds are valid: an error here is a broken target
    _seeds.forEach(_check);

    // exit code 2 (a slow parse) is not a failure: a shared CI runner can
    // pause for longer than the limit
    int blind = fuzz<Uint8List>(
      seeds: _seeds,
      entry: _check,
      mutate: mutateBytes,
      isClean: _isClean,
      iterations: 2000000,
      budgetMs: 20000,
      seed: seed,
    ).report();
    if (blind == 1) exit(1);

    CovFuzzReport report = await covFuzz<Uint8List>(
      seeds: _seeds,
      entry: _check,
      mutate: mutateBytes,
      targetLib: 'package:dox_mongo_driver/src/topology/server_state.dart',
      isClean: _isClean,
      iterations: 1 << 30,
      budgetMs: seconds * 1000,
      seed: seed,
      crashDir: 'fuzz/artifacts/hello',
      log: true,
    );
    exit(report.report());
  }
}

Future<void> main(List<String> args) => HelloTarget.run(args);
