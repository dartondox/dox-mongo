import 'dart:io';

import 'package:dox_mongo/dox_mongo.dart';

/// A MongoDB server in docker, for all test files of one `dart test`.
///
/// The first test file starts it, and the next ones find it by its name. A
/// small process waits for the end of the tests and removes it, so also a run
/// that was killed leaves nothing behind. `MONGO_VERSION` picks the version.
abstract final class MongoTestServer {
  static final String version = Platform.environment['MONGO_VERSION'] ?? '8.0';

  static const int _firstPort = 27300;

  /// Another one for each run: when a new server takes the port of one that
  /// docker removes at this moment, Docker Desktop closes the port for both.
  static final int _firstSetPort = 27750 + pid % 100;

  /// Starts the server, and opens [Mongo] with a database of its own for this
  /// test file. Gives the URL.
  ///
  /// [isReplicaSet]: another server, a replica set with one member. Only that
  /// one has transactions.
  static Future<String> open(
    String database, {
    bool isReplicaSet = false,
  }) async {
    String url = '${await _start(isReplicaSet)}/$database';
    Mongo.open(MongoConfig(url: url));
    await Mongo.database().runCommand(
      BsonDocument()..setInt('dropDatabase', 1),
    );
    return url;
  }

  static Future<String> _start(bool isSet) async {
    String name = isSet ? 'dox-mongo-cache-set-$pid' : 'dox-mongo-cache-$pid';
    String port = await _portOf(name) ?? await _create(name, isSet);
    if (isSet) await _initiate(port);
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

  /// Makes it a replica set. One that is there stays.
  static Future<void> _initiate(String port) async {
    Stopwatch time = Stopwatch()..start();
    while (true) {
      MongoClient client = MongoClient.open(
        'mongodb://127.0.0.1:$port/?directConnection=true'
        '&connectTimeoutMS=2000&serverSelectionTimeoutMS=2000',
      );
      try {
        await client
            .database('admin')
            .runCommand(
              BsonDocument()..setDocument(
                'replSetInitiate',
                BsonDocument()
                  ..setString('_id', 'dox')
                  ..setArray(
                    'members',
                    BsonArray(<BsonValue>[
                      BsonDocument()
                        ..setInt('_id', 0)
                        ..setString('host', '127.0.0.1:$port'),
                    ]),
                  ),
              ),
            );
        return;
      } on MongoException catch (e) {
        if (e is MongoServerException && e.codeName == 'AlreadyInitialized') {
          return;
        }
        if (time.elapsed.inSeconds > 60) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      } finally {
        client.close();
      }
    }
  }

  static Future<String> _create(String name, bool isSet) async {
    // from now on it is removed in any case
    await Process.start('sh', <String>[
      '-c',
      'while kill -0 $pid 2>/dev/null; do sleep 1; done; '
          'docker rm --force --volumes $name',
    ], mode: ProcessStartMode.detached);
    int first = isSet ? _firstSetPort : _firstPort;
    for (int port = first; port < first + 20; port++) {
      // a member has the same address for itself and for the tests
      int inside = isSet ? port : 27017;
      ProcessResult result = await Process.run('docker', <String>[
        'run',
        '--detach',
        '--rm',
        '--name=$name',
        '--publish=127.0.0.1:$port:$inside',
        // in memory: fast, and nothing stays on the disk
        '--tmpfs=/data/db',
        '--tmpfs=/data/configdb',
        'mongo:$version',
        if (isSet) ...<String>['--replSet=dox', '--port=$port'],
      ]);
      if (result.exitCode == 0) return '$port';
      await Process.run('docker', <String>['rm', '-f', '-v', name]);
      if (!'${result.stderr}'.contains('port')) {
        throw StateError('docker run failed: ${result.stderr}');
      }
    }
    throw StateError('no free port from $first up');
  }

  /// Null: there is no such container.
  static Future<String?> _portOf(String name) async {
    ProcessResult result = await Process.run('docker', <String>['port', name]);
    return result.exitCode == 0
        ? '${result.stdout}'.trim().split('\n').first.split(':').last
        : null;
  }
}
