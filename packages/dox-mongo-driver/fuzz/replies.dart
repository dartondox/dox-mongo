import 'dart:math';
import 'dart:typed_data';

import 'src/async_fuzz_target.dart';
import 'src/scripted_server.dart';

/// Changed answers to the commands of a connection, through a socket: the read
/// loop needs the socket and the poller.
///
/// - Each command ends, with a result or with a `MongoException`. No other
///   error, and none that no code catches.
/// - The bytes all at once and in pieces give the same result.
///
/// Run: `dart run fuzz/replies.dart [random seed] [seconds]`.
final class RepliesTarget extends AsyncFuzzTarget {
  final ScriptedServer _server = ScriptedServer(greets: true);

  @override
  String get name => 'replies';

  @override
  List<String> get words => ScriptedServer.words;

  static const String _cursor =
      r'"id":{"$numberLong":"5"},"ns":"a.b"},"ok":1.0}';

  @override
  final List<Uint8List> seeds = <Uint8List>[
    for (int kind in <int>[
      ScriptedServer.find,
      ScriptedServer.stream,
      ScriptedServer.collections,
    ])
      ScriptedServer.seed(kind, <String>[
        '{"cursor":{"firstBatch":[{"name":"b","type":"view","options":{}}],'
            '$_cursor',
        '{"cursor":{"nextBatch":[{"name":"c","type":"d"}],$_cursor',
        '{"cursor":{"nextBatch":[],"id":0,"ns":"a.b"},"ok":1.0}',
      ]),
    ScriptedServer.seed(ScriptedServer.find, <String>[
      '{"ok":0.0,"errmsg":"no","code":13,"codeName":"Unauthorized",'
          '"errorLabels":["RetryableError"]}',
    ]),
    ScriptedServer.seed(ScriptedServer.insert, <String>['{"n":3,"ok":1.0}']),
    ScriptedServer.seed(ScriptedServer.insert, <String>[
      '{"n":1,"writeErrors":[{"index":1,"code":11000,"errmsg":"E11000 dup",'
          '"keyPattern":{"_id":1}},{"index":2,"code":121,"errmsg":"x",'
          '"errInfo":{"a":1}}],"writeConcernError":{"code":64,'
          '"codeName":"WriteConcernFailed","errmsg":"late"},"ok":1.0}',
    ]),
    ScriptedServer.seed(ScriptedServer.findAndModify, <String>[
      '{"lastErrorObject":{"n":1},"value":{"_id":1,"a":"x"},"ok":1.0}',
    ]),
    ScriptedServer.seed(ScriptedServer.command, <String>['{"ok":1.0}']),
    ScriptedServer.seed(ScriptedServer.distinct, <String>[
      '{"values":[1,"a",{"b":null}],"ok":1.0}',
    ]),
    ScriptedServer.seed(ScriptedServer.find, <String>[
      r'{"cursor":{"firstBatch":[],"id":0,"ns":"a.b"},"ok":1.0,'
          r'"$clusterTime":{"clusterTime":{"$timestamp":{"t":7,"i":1}},"s":1},'
          r'"operationTime":{"$timestamp":{"t":7,"i":1}}}',
    ]),
    ScriptedServer.seed(ScriptedServer.bulk, <String>[
      '{"n":1,"upserted":[{"index":0,"_id":1}],"nModified":0,"ok":1.0}',
      '{"n":1,"ok":1.0}',
    ]),
  ];

  @override
  Future<void> setUp() async {
    await _server.start();
    // else a target where each command fails looks clean too
    await _mustGive(0, '[{"name":"b","type":"view","options":{}}, {"name":"c"');
    await _mustGive(5, 'E11000 dup (code 11000), and 1 more');
    await _mustGive(seeds.length - 1, '1 1');
  }

  Future<void> _mustGive(int seed, String want) async {
    String got = await _server.check(seeds[seed]);
    if (!got.contains(want)) {
      throw StateError('the target is broken: seed $seed gives $got');
    }
  }

  @override
  Future<void> recover() async {
    await _server.stop();
    await _server.start();
  }

  @override
  Future<void> check(Uint8List input, Random random) => _server.check(input);
}

Future<void> main(List<String> args) => RepliesTarget().run(args);
