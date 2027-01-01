import 'dart:io';
import 'dart:math';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

import 'mongo_server.dart';

/// A replica set of 3 servers in docker, for all test files of one `dart test`.
///
/// The members have the names `localhost:<port>`, and these must work on this
/// machine and for the members. So all of them share the network of one more
/// container, which has the three ports and does nothing else.
///
/// It has the user of [MongoTestServer], takes plain text and TLS, and has the
/// test commands. An election takes about 2 seconds, and not 10 as usual.
final class ReplicaSet {
  ReplicaSet._(this._name, this.firstPort, this._folder);

  static const String name = 'dox';
  static const int size = 3;

  final String _name;
  final int firstPort;
  final Directory _folder;

  String get caFile => '${_folder.path}/ca.pem';

  List<int> get ports => <int>[for (int i = 0; i < size; i++) firstPort + i];

  /// A connection string with the login and all members. [only]: the members
  /// that are in it.
  String url([String options = '', List<int>? only]) {
    String hosts = <String>[for (int port in only ?? ports) 'localhost:$port']
        .join(',');
    return 'mongodb://${MongoTestServer.user}:'
        '${Uri.encodeComponent(MongoTestServer.password)}@$hosts/test'
        '?authSource=admin&replicaSet=$name'
        '${options.isEmpty ? '' : '&$options'}';
  }

  /// Only the member at [port].
  String urlOf(int port, [String options = '']) => MongoTestServer.urlOf(
    port,
    'directConnection=true${options.isEmpty ? '' : '&$options'}',
  );

  // ---- start ----

  static Future<ReplicaSet>? _started;

  static Future<ReplicaSet> start() => _started ??= _start();

  static Future<ReplicaSet> _start() async {
    String name = 'dox-mongo-replica-$pid';
    Directory folder = Directory('${Directory.systemTemp.path}/$name');
    ProcessResult known = await Process.run('docker', <String>['port', name]);
    if (known.exitCode == 0) {
      int port = <int>[
        for (Match match in RegExp(r':(\d+)').allMatches('${known.stdout}'))
          int.parse(match[1]!),
      ].reduce(min);
      ReplicaSet set = ReplicaSet._(name, port, folder);
      await set.isReady();
      return set;
    }
    if (folder.existsSync()) folder.deleteSync(recursive: true);
    folder.createSync();
    await MongoTestServer.certificates(folder);
    File('${folder.path}/key').writeAsStringSync('dox' * 20);
    ReplicaSet set = ReplicaSet._(name, await _freePorts(), folder);
    await _docker(<String>[
      ...<String>['run', '--detach', '--rm', '--name=$name'],
      ...<String>['--tmpfs=/data/db', '--tmpfs=/data/configdb'],
      for (int port in set.ports) '--publish=127.0.0.1:$port:$port',
      ...<String>['--entrypoint=sleep', _image, 'infinity'],
    ]);
    // from now on it is removed in any case
    await Process.start('sh', <String>[
      '-c',
      'while kill -0 $pid 2>/dev/null; do sleep 1; done; '
          'docker rm --force --volumes '
          '${set.ports.map(set._member).join(' ')} $name; '
          'rm -rf "${folder.path}"',
    ], mode: ProcessStartMode.detached);
    await Future.wait(set.ports.map(set.startMember));
    await set._initiate();
    await set.isReady();
    return set;
  }

  static String get _image => 'mongo:${MongoTestServer.version}';

  /// The first ones from 27210 that nobody uses.
  static Future<int> _freePorts() async {
    for (int first = 27210; first < 27400; first += size) {
      try {
        for (int i = 0; i < size; i++) {
          await (await ServerSocket.bind('127.0.0.1', first + i)).close();
        }
        return first;
      } on SocketException {
        continue;
      }
    }
    throw StateError('no free ports');
  }

  String _member(int port) => '$_name-$port';

  static Future<String> _docker(List<String> arguments) async {
    ProcessResult result = await Process.run('docker', arguments);
    if (result.exitCode == 0) return '${result.stdout}';
    throw StateError('docker ${arguments.first} failed: ${result.stderr}');
  }

  /// Starts the member at [port], with no data. In a set that runs, it gets
  /// them from the others.
  Future<void> startMember(int port) async {
    String member = _member(port);
    // one that was killed can need a moment to go
    await until(
      () async =>
          (await Process.run('docker', <String>['inspect', member])).exitCode !=
          0,
    );
    // the key must belong to the user of the server
    const String start =
        'cp /certs/key /tmp/key && chmod 400 /tmp/key && '
        r'chown mongodb /tmp/key && exec docker-entrypoint.sh mongod "$@"';
    await _docker(<String>[
      ...<String>['create', '--rm', '--name=$member'],
      '--network=container:$_name',
      ...<String>['--tmpfs=/data/db', '--tmpfs=/data/configdb'],
      ...<String>['--entrypoint=bash', _image, '-c', start, 'mongod'],
      ...<String>['--port=$port', '--bind_ip_all', '--replSet=$name'],
      ...<String>['--keyFile=/tmp/key', '--oplogSize=64'],
      '--wiredTigerCacheSizeGB=0.25',
      '--tlsMode=preferTLS',
      '--tlsCertificateKeyFile=/certs/server.pem',
      '--tlsCAFile=/certs/ca.pem',
      '--tlsAllowConnectionsWithoutCertificates',
      '--setParameter=enableTestCommands=1',
      // the spec `transactions` asks for it
      '--setParameter=transactionLifetimeLimitSeconds=30',
    ]);
    await _docker(<String>['cp', _folder.path, '$member:/certs']);
    await _docker(<String>['start', member]);
  }

  /// The servers allow this with no login only from their own machine, and only
  /// while there is no user.
  Future<void> _initiate() async {
    String members = <String>[
      for (int i = 0; i < size; i++)
        '{_id: $i, host: "localhost:${ports[i]}", tags: {n: "$i"}}',
    ].join(', ');
    String script =
        'rs.initiate({_id: "$name", members: [$members], settings: '
        '{electionTimeoutMillis: 2000, heartbeatIntervalMillis: 500}}); '
        'while (!db.hello().isWritablePrimary) sleep(50); '
        'db.getSiblingDB("admin").createUser({user: "${MongoTestServer.user}",'
        ' pwd: "${MongoTestServer.password}", roles: ["root"]})';
    Stopwatch time = Stopwatch()..start();
    while (true) {
      ProcessResult result = await Process.run('docker', <String>[
        ...<String>['exec', _member(firstPort), 'mongosh', '--quiet'],
        ...<String>['--port=$firstPort', '--eval', script],
      ]);
      if (result.exitCode == 0) return;
      // another member can win the first election
      if ('${result.stderr}${result.stdout}'.contains('already initialized') ||
          time.elapsed.inSeconds > 60) {
        throw StateError('no replica set: ${result.stdout}${result.stderr}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  // ---- what a test does with it ----

  /// Waits until all members are there, one as the primary.
  Future<void> isReady() async {
    Stopwatch time = Stopwatch()..start();
    String last = '';
    while (time.elapsed.inSeconds < 60) {
      try {
        List<String> states = await this.states();
        last = '$states';
        if (states.where((String s) => s == 'PRIMARY').length == 1 &&
            states.where((String s) => s == 'SECONDARY').length == size - 1) {
          return;
        }
      } on MongoException catch (e) {
        last = '$e';
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('the replica set is not ready: $last');
  }

  /// What the first member that answers says of all of them.
  Future<List<String>> states() async {
    BsonDocument status = await _ask('{"replSetGetStatus":1}');
    return <String>[
      for (BsonValue member in status.getArray('members').values)
        (member as BsonDocument).getString('stateStr'),
    ];
  }

  Future<BsonDocument> _ask(String command) async {
    MongoException? last;
    for (int port in ports) {
      try {
        return await commandOn(port, command);
      } on MongoException catch (e) {
        last = e;
      }
    }
    throw last!;
  }

  /// Runs [command] on the member at [port], with a client of its own.
  Future<BsonDocument> commandOn(int port, String command) async {
    MongoClient client = MongoClient.open(
      urlOf(port, 'serverSelectionTimeoutMS=2000&appName=helper'),
    );
    try {
      return await client.database('admin').runCommand(Doc(command));
    } finally {
      client.close();
    }
  }

  /// The port of the primary.
  Future<int> primary() async {
    while (true) {
      BsonDocument hello = await _ask('{"hello":1}');
      String? primary = hello.getStringOrNull('primary');
      if (primary != null) return int.parse(primary.split(':').last);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// As a crash or a loss of power.
  Future<void> kill(int port) => _docker(<String>['kill', _member(port)]);

  /// A clean shutdown, as for an upgrade: first it gives its work to another
  /// one. Ends when the server is gone.
  Future<void> shutDown(int port) async {
    await _docker(<String>['kill', '--signal=TERM', _member(port)]);
    await _docker(<String>['wait', _member(port)]);
  }

  /// It does not answer, and its connections stay.
  Future<void> pause(int port) => _docker(<String>['pause', _member(port)]);
  Future<void> unpause(int port) => _docker(<String>['unpause', _member(port)]);

  /// The primary lets another one take over.
  Future<void> stepDown([int seconds = 5]) async => commandOn(
    await primary(),
    '{"replSetStepDown":$seconds,"secondaryCatchUpPeriodSecs":2,"force":true}',
  );
}
