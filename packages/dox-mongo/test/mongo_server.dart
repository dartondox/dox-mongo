import 'dart:io';

import 'package:dox_mongo/dox_mongo.dart';

/// A MongoDB server in docker, for all test files of one `dart test`.
///
/// The first test file starts it, and the next ones find it by its name. A
/// small process waits for the end of the tests and removes it, so also a run
/// that was killed leaves nothing behind. `MONGO_VERSION` picks the version.
abstract final class MongoTestServer {
  static final String version = Platform.environment['MONGO_VERSION'] ?? '8.0';

  static const int _firstPort = 27250;

  /// Starts the server, and opens [Mongo] with a database of its own for this
  /// test file. Gives the URL.
  static Future<String> open(String database) async {
    String url = '${await _start()}/$database';
    Mongo.open(MongoConfig(url: url));
    await Mongo.database().runCommand(
      BsonDocument()..setInt('dropDatabase', 1),
    );
    return url;
  }

  static Future<String> _start() async {
    String name = 'dox-mongo-models-$pid';
    String port = await _portOf(name) ?? await _create(name);
    String url = 'mongodb://127.0.0.1:$port';
    Stopwatch time = Stopwatch()..start();
    while (true) {
      MongoClient client = MongoClient.open('$url/?connectTimeoutMS=2000');
      try {
        await client
            .database('admin')
            .runCommand(BsonDocument()..setInt('ping', 1));
        return url;
      } on MongoException {
        if (time.elapsed.inSeconds > 60) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      } finally {
        client.close();
      }
    }
  }

  static Future<String> _create(String name) async {
    // from now on it is removed in any case
    await Process.start('sh', <String>[
      '-c',
      'while kill -0 $pid 2>/dev/null; do sleep 1; done; '
          'docker rm --force --volumes $name',
    ], mode: ProcessStartMode.detached);
    for (int port = _firstPort; port < _firstPort + 20; port++) {
      ProcessResult result = await Process.run('docker', <String>[
        'run',
        '--detach',
        '--rm',
        '--name=$name',
        '--publish=127.0.0.1:$port:27017',
        // in memory: fast, and nothing stays on the disk
        '--tmpfs=/data/db',
        '--tmpfs=/data/configdb',
        'mongo:$version',
      ]);
      if (result.exitCode == 0) return '$port';
      await Process.run('docker', <String>['rm', '-f', '-v', name]);
      if (!'${result.stderr}'.contains('port')) {
        throw StateError('docker run failed: ${result.stderr}');
      }
    }
    throw StateError('no free port from $_firstPort up');
  }

  /// Null: there is no such container.
  static Future<String?> _portOf(String name) async {
    ProcessResult result = await Process.run('docker', <String>[
      'port',
      name,
      '27017',
    ]);
    return result.exitCode == 0
        ? '${result.stdout}'.trim().split('\n').first.split(':').last
        : null;
  }
}
