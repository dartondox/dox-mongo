import 'package:dox_mongo/dox_mongo.dart' show BsonDocument;
import 'package:dox_core/dox_core.dart' show AppConfig, DoxProvider;
import 'package:dox_queue/dox_queue.dart';
import 'package:dox_mongo_queue/dox_mongo_queue.dart';
import 'package:test/test.dart';

import 'fixtures/jobs.g.dart';
import 'fixtures/test_jobs.dart';
import 'support.dart';

/// the main connection is `sync`, `db` is a `jobs` collection
QueueConfig config = QueueConfig(
  jobs: jobRegistry,
  connections: <String, QueueConfig>{
    'db': QueueConfig(driver: 'mongo', connection: testStores.first.name),
  },
);

/// fail the next job of [driver]
Future<void> failNext(QueueDriver driver) async {
  ReservedJob job = (await driver.pop('default'))!;
  await driver.fail(job, 'boom');
}

void main() {
  setUpAll(setUpTestApp);

  setUp(() async {
    JobLog.clear();
    await testStores.first.reset();
    Queue.configure(config);
  });

  tearDown(Queue.close);

  group('connections', () {
    test('no connection: the main one (here sync, runs at once)', () async {
      await SendWelcomeEmail(userId: 1).dispatch();
      expect(JobLog.handled, <String>['welcome 1']);
      // sync has no job store
      expect(() => Queue.driverOf(null), throwsArgumentError);
    });

    test('dispatch(connection:) puts the job on that connection', () async {
      String id = await SendWelcomeEmail(userId: 2).dispatch(connection: 'db');
      expect(JobLog.handled, isEmpty);
      QueueDriver driver = Queue.driverOf('db');
      expect(driver, isA<MongoQueueDriver>());
      expect(Queue.driverOf('db'), same(driver));
      await Worker(
        driver: driver,
        jobs: jobRegistry,
        options: const WorkerOptions(stopWhenEmpty: true),
      ).run();
      expect(JobLog.handled, <String>['welcome 2']);
      expect(id, hasLength(32));
    });

    test('dispatchIf and dispatchUnless take a connection', () async {
      await SendWelcomeEmail(userId: 3).dispatchIf(true, connection: 'db');
      await SendWelcomeEmail(userId: 4).dispatchUnless(false, connection: 'db');
      expect(JobLog.handled, isEmpty);
      expect(await Queue.driverOf('db').pop('default'), isNotNull);
      expect(await Queue.driverOf('db').pop('default'), isNotNull);
    });

    test('an unknown connection throws', () {
      expect(
        SendWelcomeEmail(userId: 1).dispatch(connection: 'nope'),
        throwsArgumentError,
      );
      expect(() => Queue.driverOf('nope'), throwsArgumentError);
    });

    test('a single-driver config works as before', () async {
      Queue.configure(
        QueueConfig(
          driver: 'mongo',
          jobs: jobRegistry,
          connection: testStores.first.name,
        ),
      );
      await SendWelcomeEmail(userId: 5).dispatch();
      expect(Queue.driverOf(null), same(Queue.driver));
      expect(await Queue.driver.pop('default'), isNotNull);
    });

    test('the fake keeps the connection', () async {
      QueueFake fake = Queue.fake();
      try {
        await SendWelcomeEmail(userId: 1).dispatch(connection: 'db');
        await SendWelcomeEmail(userId: 2).dispatch();
        expect(fake.pushed.first.connection, 'db');
        expect(fake.pushed.last.connection, isNull);
      } finally {
        Queue.restore();
      }
    });
  });

  group('queue command --connection', () {
    Future<int> run(List<String> args) {
      return QueueWorker(
        app: AppConfig(
          appKey: 'k' * 32,
          totalIsolate: 1,
          providers: <DoxProvider>[QueueProvider(config)],
        ),
      ).run(args);
    }

    test('parse reads it, null when not given', () {
      expect(QueueCommand.parse(<String>['work']).connection, isNull);
      expect(
        QueueCommand.parse(<String>['work', '--connection=db']).connection,
        'db',
      );
      expect(
        () => QueueCommand.parse(<String>['--connection=']),
        throwsFormatException,
      );
    });

    test('work --connection runs the jobs of that connection', () async {
      await SendWelcomeEmail(userId: 6).dispatch(connection: 'db');
      expect(await run(<String>['work', '--stop-when-empty']), 0);
      expect(JobLog.handled, isEmpty, reason: 'the main one is sync');
      Queue.configure(config);
      expect(
        await run(<String>['work', '--connection=db', '--stop-when-empty']),
        0,
      );
      expect(JobLog.handled, <String>['welcome 6']);
    });

    test('failed --connection reads that connection', () async {
      expect(await run(<String>['failed', '--connection=db']), 0);
      expect(await run(<String>['failed']), 1, reason: 'sync has no store');
      expect(await run(<String>['failed', '--connection=nope']), 1);
    });
  });

  test('a failed job saves the name of its queue connection', () async {
    for (int i = 0; i < 2; i++) {
      await SendWelcomeEmail(userId: i).dispatch(connection: 'db');
    }
    await failNext(Queue.driverOf('db'));
    await failNext(MongoQueueDriver(connection: testStores.first.name));
    List<BsonDocument> rows = await testStores.first
        .collection('failed_jobs')
        .find(BsonDocument(), sort: BsonDocument()..setInt('failed_at', 1))
        .toList();
    expect(
      rows.map((BsonDocument row) => row.getStringOrNull('connection')),
      unorderedEquals(<String?>['db', null]),
    );
  });
}
