@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart' show AppConfig, DoxProvider;
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_queue/dox_queue.dart';
import 'package:test/test.dart';

import 'fixtures/worker_main.dart';
import 'mongo_server.dart';

Future<List<int>> _done() async {
  List<BsonDocument> rows = await Mongo.database()
      .collection('done')
      .find(BsonDocument(), sort: BsonDocument()..setInt('number', 1))
      .toList();
  return <int>[for (BsonDocument row in rows) row.getInt('number')];
}

Future<String> _spawn(String url, int first, int count) =>
    Isolate.run(() => MarkApp.pushAndWork(url, first, count));

/// In an isolate group of its own.
Future<String> _spawnGroup(String url, int first, int count) async {
  ReceivePort port = ReceivePort();
  await Isolate.spawnUri(
    File('test/fixtures/worker_main.dart').absolute.uri,
    <String>[url, '$first', '$count'],
    port.sendPort,
    onError: port.sendPort,
  );
  return '${await port.first}';
}

/// A worker process, when it runs its first job.
Future<Process> _process(String url, int retryAfter, StringBuffer log) async {
  Process process = await Process.start(Platform.resolvedExecutable, <String>[
    'run',
    'test/fixtures/worker_main.dart',
    url,
    '$retryAfter',
    'work',
    '--sleep=1',
  ]);
  Completer<void> started = Completer<void>();
  void listen(String text) {
    log.write(text);
    if (text.contains('running MarkJob') && !started.isCompleted) {
      started.complete();
    }
  }

  process.stdout.transform(utf8.decoder).listen(listen);
  process.stderr.transform(utf8.decoder).listen(listen);
  await started.future.timeout(const Duration(seconds: 60));
  return process;
}

void main() {
  late String url;

  setUpAll(
    () async => url = '${await MongoTestServer.start(false)}/many_workers',
  );

  setUp(() async {
    MarkApp.open(url, retryAfter: const Duration(seconds: 1));
    // so the first isolates all ask for the index at the same time
    await Mongo.database().runCommand(
      BsonDocument()..setInt('dropDatabase', 1),
    );
  });

  tearDown(() async {
    await Queue.close();
    Mongo.close();
  });

  for (bool isGroups in <bool>[false, true]) {
    test('8 isolates, isolateGroups: $isGroups: each job runs once', () async {
      const int each = 100;
      List<String> ends = await Future.wait(<Future<String>>[
        for (int i = 0; i < 8; i++)
          isGroups
              ? _spawnGroup(url, i * each, each)
              : _spawn(url, i * each, each),
      ]);
      expect(ends, everyElement('ok'));
      expect(await _done(), <int>[for (int i = 0; i < 8 * each; i++) i]);
      expect(await Queue.driver.failed(), isEmpty);
      List<BsonDocument> indexes = await Mongo.database()
          .collection('jobs')
          .listIndexes();
      expect(indexes, hasLength(2));
    });
  }

  test('the job of a killed worker runs in another one', () async {
    await MarkJob(1, millis: 60000).dispatch();
    StringBuffer log = StringBuffer();
    Process process = await _process(url, 1000, log);
    process.kill(ProcessSignal.sigkill);
    await process.exitCode;
    expect(await _done(), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    ReservedJob again = (await Queue.driver.pop('default'))!;
    expect(again.attempts, 2);
    expect(again.payload.data, contains('"number":1'));
  }, skip: Platform.isWindows);

  test('SIGTERM stops a worker after the running job', () async {
    await MarkJob(1, millis: 1500).dispatch();
    await MarkJob(2).dispatch();
    StringBuffer log = StringBuffer();
    Process process = await _process(url, 90000, log);
    process.kill();
    expect(
      await process.exitCode.timeout(const Duration(seconds: 15)),
      0,
      reason: '$log',
    );
    expect(await _done(), <int>[1], reason: '$log');
    expect(
      (await Queue.driver.pop('default'))?.payload.data,
      contains('"number":2'),
    );
  }, skip: Platform.isWindows);

  test('inProcess: with the queue provider first, the running job ends '
      'before the connection closes', () async {
    AppConfig app = MarkApp.app(url, const Duration(seconds: 90), true);
    for (DoxProvider provider in app.providers) {
      await provider.setup();
    }
    for (DoxProvider provider in app.providers) {
      await provider.boot();
    }
    await MarkJob(1, millis: 4000).dispatch();
    await Future<void>.delayed(const Duration(milliseconds: 3500));
    for (DoxProvider provider in app.providers) {
      await provider.shutdown();
    }
    MarkApp.open(url);
    expect(await _done(), <int>[1]);
    expect(
      await Mongo.database().collection('jobs').findOne(BsonDocument()),
      isNull,
    );
  });

  test('a pop reads only the job that it takes', () async {
    for (int i = 0; i < 50; i++) {
      await MarkJob(i).dispatch();
      await MarkJob(i).dispatch(delay: const Duration(hours: 1));
      await MarkJob(i).dispatch(queue: 'other');
    }
    await Queue.driver.pop('default');
    BsonDocument plan = await Mongo.database().runCommand(
      BsonDocument()
        ..setDocument(
          'explain',
          BsonDocument()
            ..setString('findAndModify', 'jobs')
            ..setDocument(
              'query',
              BsonDocument()
                ..setString('queue', 'default')
                ..setDocument(
                  'available_at',
                  BsonDocument()..setDateTime(r'$lte', DateTime.now()),
                ),
            )
            ..setDocument(
              'sort',
              BsonDocument()
                ..setInt('available_at', 1)
                ..setInt('_id', 1),
            )
            ..setDocument(
              'update',
              BsonDocument()
                ..setDocument(r'$inc', BsonDocument()..setInt('attempts', 1)),
            ),
        )
        ..setString('verbosity', 'executionStats'),
    );
    BsonDocument stats = plan.getDocument('executionStats');
    expect(stats.getInt('totalKeysExamined'), 1);
    expect(stats.getInt('totalDocsExamined'), 1);
  });
}
