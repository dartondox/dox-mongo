import 'dart:math';
import 'dart:typed_data';

import 'src/async_fuzz_target.dart';
import 'src/scripted_server.dart';

/// Changed answers from the first message of a connection on: `hello` with the
/// start of a login, and the messages after it. The checks are those of the
/// replies target.
///
/// Run: `dart run fuzz/login.dart [random seed] [seconds]`.
// ponytail: the server does not know the nonce of the client, so SCRAM ends at
// the challenge. test/bad_server_test.dart has the steps after it.
final class LoginTarget extends AsyncFuzzTarget {
  final ScriptedServer _server = ScriptedServer(greets: false);

  @override
  String get name => 'login';

  @override
  List<String> get words => ScriptedServer.words;

  static const String _hello =
      '"maxWireVersion":25,"maxBsonObjectSize":16777216,'
      '"maxMessageSizeBytes":48000000,"maxWriteBatchSize":100000,"ok":1.0';

  /// r=abc,s=BQUF,i=4096
  static const String _challenge =
      '"conversationId":1,"done":false,"payload":{"\$binary":'
      '{"base64":"cj1hYmMscz1CUVVGLGk9NDA5Ng==","subType":"00"}}';

  @override
  final List<Uint8List> seeds = <Uint8List>[
    ScriptedServer.seed(ScriptedServer.find, <String>[
      '{"isWritablePrimary":true,"saslSupportedMechs":["SCRAM-SHA-256"],'
          '"speculativeAuthenticate":{$_challenge},$_hello}',
    ]),
    ScriptedServer.seed(ScriptedServer.find, <String>[
      '{$_hello}',
      '{$_challenge,"ok":1.0}',
    ]),
    ScriptedServer.seed(ScriptedServer.find, <String>[
      '{$_hello}',
      '{"ok":0.0,"errmsg":"Authentication failed.","code":18,'
          '"codeName":"AuthenticationFailed"}',
    ]),
    ScriptedServer.seed(ScriptedServer.find, <String>[
      '{"saslSupportedMechs":["SCRAM-SHA-1"],$_hello}',
    ]),
    ScriptedServer.seed(ScriptedServer.find, <String>[
      '{"msg":"isdbgrid",$_hello}',
    ]),
  ];

  /// What each seed gives: else a target that never gets so far looks clean
  /// too.
  static const List<String> _wanted = <String>[
    'the nonce of another login',
    'the nonce of another login',
    'Authentication failed.',
    'no SCRAM-SHA-256 password',
    'mongos',
  ];

  @override
  Future<void> setUp() async {
    await _server.start();
    for (int i = 0; i < seeds.length; i++) {
      String got = await _server.check(seeds[i]);
      if (!got.contains(_wanted[i])) {
        throw StateError('the target is broken: seed $i gives $got');
      }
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

Future<void> main(List<String> args) => LoginTarget().run(args);
