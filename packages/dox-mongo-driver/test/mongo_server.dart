import 'dart:io';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// A MongoDB server in docker, for all test files of one `dart test`.
///
/// The first test file that needs it starts it, and the next ones find it by
/// its name. A small process waits for the end of the tests and removes it, so
/// also a run that was killed leaves nothing behind. `MONGO_VERSION` picks the
/// version.
///
/// It has the user [user], takes plain text and TLS on the same port, and has
/// the test commands of MongoDB, eg. `failCommand`.
final class MongoTestServer {
  MongoTestServer._(this.port, this.folder);

  static final String version = Platform.environment['MONGO_VERSION'] ?? '8.0';

  static const String user = 'tester';
  static const String password = 'p@ss:wörd/1';

  final int port;

  /// It has `ca.pem`, the authority of the server, and `other.pem`, another
  /// one.
  final Directory folder;

  String get caFile => '${folder.path}/ca.pem';
  String get otherCaFile => '${folder.path}/other.pem';

  /// A connection string with the login. [options]: eg. `maxPoolSize=2`.
  String url([String options = '', String host = 'localhost']) =>
      urlOf(port, options, host);

  static String urlOf(
    int port, [
    String options = '',
    String host = 'localhost',
  ]) =>
      'mongodb://$user:${Uri.encodeComponent(password)}@$host:$port/test'
      '?authSource=admin${options.isEmpty ? '' : '&$options'}';

  static Future<MongoTestServer>? _started;

  static Future<MongoTestServer> start() => _started ??= _start();

  static Future<MongoTestServer> _start() async {
    String name = 'dox-mongo-test-$pid';
    Directory folder = Directory('${Directory.systemTemp.path}/$name');
    String? port = await _portOf(name);
    if (port == null) {
      if (folder.existsSync()) folder.deleteSync(recursive: true);
      folder.createSync();
      await certificates(folder);
      await run('docker', <String>[
        'create',
        '--rm',
        '--name=$name',
        '--publish=127.0.0.1::27017',
        // in memory: fast, and nothing stays on the disk
        '--tmpfs=/data/db',
        '--tmpfs=/data/configdb',
        '--env=MONGO_INITDB_ROOT_USERNAME=$user',
        '--env=MONGO_INITDB_ROOT_PASSWORD=$password',
        'mongo:$version',
        '--tlsMode=preferTLS',
        '--tlsCertificateKeyFile=/certs/server.pem',
        '--tlsCAFile=/certs/ca.pem',
        '--tlsAllowConnectionsWithoutCertificates',
        '--setParameter=enableTestCommands=1',
      ]);
      // from now on it is removed in any case
      await Process.start('sh', <String>[
        '-c',
        'while kill -0 $pid 2>/dev/null; do sleep 1; done; '
            'docker rm --force --volumes $name; rm -rf "${folder.path}"',
      ], mode: ProcessStartMode.detached);
      await run('docker', <String>['cp', folder.path, '$name:/certs']);
      await run('docker', <String>['start', name]);
      port = await _portOf(name);
    }
    MongoTestServer server = MongoTestServer._(int.parse(port!), folder);
    await server._isReady(name);
    return server;
  }

  /// Null: there is no such container.
  static Future<String?> _portOf(String name) async {
    ProcessResult result;
    try {
      result = await Process.run('docker', <String>['port', name, '27017']);
    } on ProcessException {
      throw StateError('these tests need docker, and it is not installed');
    }
    return result.exitCode == 0
        ? '${result.stdout}'.trim().split('\n').first.split(':').last
        : null;
  }

  Future<void> _isReady(String name) async {
    Stopwatch time = Stopwatch()..start();
    while (true) {
      MongoClient client = MongoClient.open(url('connectTimeoutMS=2000'));
      try {
        await client
            .database('admin')
            .runCommand(BsonDocument()..setInt('ping', 1));
        return;
      } on MongoException catch (e) {
        if (time.elapsed.inSeconds > 60) {
          ProcessResult logs = await Process.run('docker', <String>[
            'logs',
            '--tail=20',
            name,
          ]);
          throw StateError('mongo:$version did not start: $e\n${logs.stdout}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      } finally {
        client.close();
      }
    }
  }

  static Future<void> run(String program, List<String> arguments) async {
    ProcessResult result = await Process.run(program, arguments);
    if (result.exitCode == 0) return;
    throw StateError(
      '$program ${arguments.first} failed. Is docker running?\n'
      '${result.stderr}',
    );
  }

  /// An authority with a certificate for `localhost`, and another authority.
  static Future<void> certificates(Directory folder) async {
    String at = folder.path;
    for (String name in <String>['ca', 'other']) {
      await run('openssl', <String>[
        ...<String>['req', '-x509', '-newkey', 'rsa:2048', '-nodes'],
        ...<String>['-days', '30', '-subj', '/CN=dox test $name'],
        ...<String>['-keyout', '$at/$name.key', '-out', '$at/$name.pem'],
      ]);
    }
    await run('openssl', <String>[
      ...<String>['req', '-newkey', 'rsa:2048', '-nodes'],
      ...<String>['-subj', '/CN=localhost'],
      ...<String>['-keyout', '$at/server.key', '-out', '$at/server.csr'],
    ]);
    File('$at/server.ext').writeAsStringSync('subjectAltName=DNS:localhost\n');
    await run('openssl', <String>[
      ...<String>['x509', '-req', '-days', '30', '-in', '$at/server.csr'],
      ...<String>['-CA', '$at/ca.pem', '-CAkey', '$at/ca.key'],
      ...<String>['-CAcreateserial', '-extfile', '$at/server.ext'],
      ...<String>['-out', '$at/server.crt'],
    ]);
    File('$at/server.pem').writeAsStringSync(
      File('$at/server.key').readAsStringSync() +
          File('$at/server.crt').readAsStringSync(),
    );
    await run('chmod', <String>['-R', 'a+rX', at]);
  }
}

/// Short forms for the tests.
extension type const Doc._(BsonDocument document) implements BsonDocument {
  /// From Extended JSON.
  Doc(String json) : document = BsonDocument.fromExtendedJson(json);
}

/// Passes the bytes of each connection on to a server.
final class Proxy {
  Proxy._(this._server, this._to, this._delay) {
    _server.listen(_forward);
  }

  final ServerSocket _server;
  final int _to;
  final Duration _delay;

  int get port => _server.port;

  /// [host]: an address, or a path for a Unix socket. [delay]: how long it
  /// holds each answer of the server.
  static Future<Proxy> start(
    Object host,
    int to, {
    Duration delay = Duration.zero,
  }) async => Proxy._(await ServerSocket.bind(host, 0), to, delay);

  Future<void> stop() => _server.close();

  Future<void> _forward(Socket client) async {
    Socket server = await Socket.connect('127.0.0.1', _to);
    server.addStream(client).whenComplete(server.destroy).ignore();
    client
        .addStream(_delay == Duration.zero ? server : server.asyncMap(_hold))
        .whenComplete(client.destroy)
        .ignore();
  }

  Future<List<int>> _hold(List<int> answer) =>
      Future<List<int>>.delayed(_delay, () => answer);
}

/// Waits until [isTrue], for 10 seconds at most.
Future<void> until(Future<bool> Function() isTrue) async {
  Stopwatch time = Stopwatch()..start();
  while (!await isTrue()) {
    if (time.elapsed.inSeconds >= 10) throw StateError('it did not happen');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
