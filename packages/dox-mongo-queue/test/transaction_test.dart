import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_queue/dox_queue.dart';
import 'package:test/test.dart';

import 'fixtures/jobs.g.dart';
import 'fixtures/test_jobs.dart';
import 'support.dart';

class UniqueEmail extends DoxJob with ShouldBeUnique {
  @override
  String get uniqueId => 'a';

  @override
  Future<void> handle() async {}

  static Map<String, Object?> encode(DoxJob job) => <String, Object?>{};
  static DoxJob decode(Map<String, Object?> data) => UniqueEmail();
}

const JobRegistry registry = JobRegistry(<JobCodec>[
  JobCodec('UniqueEmail', UniqueEmail, UniqueEmail.encode, UniqueEmail.decode),
]);

final TestStore set = testStores.last;

QueueConfig _config({
  bool afterCommit = false,
  JobRegistry jobs = jobRegistry,
}) => QueueConfig(
  driver: 'mongo',
  jobs: jobs,
  connection: set.name,
  afterCommit: afterCommit,
);

Future<R> _transaction<R>(Future<R> Function() body) =>
    Mongo.transaction(body, connection: set.name);

Future<int> _count(String collection) =>
    set.collection(collection).countDocuments(BsonDocument());

void main() {
  setUpAll(setUpTestApp);
  setUp(() async {
    JobLog.clear();
    await useTestCache();
    await set.reset();
    Queue.configure(_config());
  });
  tearDown(Queue.close);

  for (bool afterCommit in <bool>[true, false]) {
    group('afterCommit: $afterCommit', () {
      test('the job is there after the commit', () async {
        String id = await _transaction(() async {
          String id = await SendWelcomeEmail(userId: 1)
              .dispatch(afterCommit: afterCommit);
          expect(await Queue.driver.pop('default'), isNull);
          return id;
        });
        expect((await Queue.driver.pop('default'))?.payload.id, id);
        expect(await Queue.driver.pop('default'), isNull);
      });

      test('an abort drops the job', () async {
        await expectLater(
          _transaction(() async {
            await SendWelcomeEmail(userId: 1)
                .dispatch(afterCommit: afterCommit);
            throw StateError('stop');
          }),
          throwsStateError,
        );
        expect(await _count('jobs'), 0);
      });

      test('a body that runs two times pushes one job', () async {
        int runs = 0;
        await _transaction(() async {
          runs++;
          await SendWelcomeEmail(userId: runs)
              .dispatch(afterCommit: afterCommit);
          if (runs == 1) {
            throw const MongoException(
              'again',
              labels: <String>[MongoException.transient],
            );
          }
        });
        expect(runs, 2);
        expect(
          (await Queue.driver.pop('default'))?.payload.data,
          '{"userId":2}',
        );
        expect(await _count('jobs'), 1);
      });

      test('a batch and its jobs are a part of it', () async {
        Future<Batch> dispatch() => Queue.batch(<DoxJob>[
          SendWelcomeEmail(userId: 1),
          SendWelcomeEmail(userId: 2),
        ]).dispatch(afterCommit: afterCommit);
        await expectLater(
          _transaction(() async {
            await dispatch();
            throw StateError('stop');
          }),
          throwsStateError,
        );
        expect(await _count('jobs'), 0);
        expect(await _count('job_batches'), 0);
        Batch batch = await _transaction(dispatch);
        expect(batch.totalJobs, 2);
        expect(await _count('jobs'), 2);
        await Worker(
          driver: Queue.driver,
          jobs: jobRegistry,
          options: const WorkerOptions(stopWhenEmpty: true),
        ).run();
        expect((await Queue.findBatch(batch.id))?.finished, isTrue);
      });

      test('a unique job throws and leaves no lock', () async {
        Queue.configure(_config(jobs: registry));
        await expectLater(
          _transaction(() => UniqueEmail().dispatch(afterCommit: afterCommit)),
          throwsA(
            isA<StateError>().having(
              (StateError e) => e.message,
              'message',
              contains('ShouldBeUnique'),
            ),
          ),
        );
        expect(await _count('jobs'), 0);
        expect(await UniqueEmail().dispatch(), isNotEmpty);
      });
    });
  }

  test('outside of a transaction afterCommit pushes at once', () async {
    Queue.configure(_config(afterCommit: true));
    await SendWelcomeEmail(userId: 1).dispatch();
    expect(await _count('jobs'), 1);
  });

  test('a retry of a failed job in an aborted transaction stays', () async {
    String id = await SendWelcomeEmail(userId: 1).dispatch();
    await Queue.driver.fail((await Queue.driver.pop('default'))!, 'boom');
    await expectLater(
      _transaction(() async {
        expect(await Queue.driver.retry(id), isTrue);
        throw StateError('stop');
      }),
      throwsStateError,
    );
    expect(await Queue.driver.failed(), hasLength(1));
    expect(await _count('jobs'), 0);
  });

  test('dispatches at the same time do not run the body again', () async {
    int runs = 0;
    for (int i = 0; i < 30; i++) {
      await _transaction(() async {
        runs++;
        await Future.wait(<Future<void>>[
          for (int n = 0; n < 4; n++) SendWelcomeEmail(userId: n).dispatch(),
          Queue.batch(<DoxJob>[
            SendWelcomeEmail(userId: 4),
            SendWelcomeEmail(userId: 5),
          ]).dispatch(),
        ]);
      });
    }
    expect(runs, 30);
    expect(await _count('jobs'), 180);
    expect(await _count('job_batches'), 30);
  });

  group('a server that refuses the jobs', () {
    Future<void> validate(BsonDocument validator) async {
      await Mongo.database(set.name).runCommand(
        BsonDocument()
          ..setString('collMod', 'jobs')
          ..setDocument('validator', validator),
      );
    }

    setUp(() async {
      await SendWelcomeEmail(userId: 1).dispatch();
      await validate(BsonDocument()..setString('queue', 'no'));
    });
    tearDown(() => validate(BsonDocument()));

    test('ends the transaction with that error', () async {
      int runs = 0;
      await expectLater(
        _transaction(() async {
          if (++runs > 3) throw StateError('the body runs again and again');
          await Queue.batch(<DoxJob>[SendWelcomeEmail(userId: 1)]).dispatch();
        }),
        throwsA(
          isA<MongoWriteException>().having(
            (MongoWriteException e) => e.code,
            'code',
            121,
          ),
        ),
      );
      expect(runs, 1);
      expect(await _count('job_batches'), 0);
    });
  });

  test('a command that can go again runs the body again', () async {
    await SendWelcomeEmail(userId: 1).dispatch();
    int runs = 0;
    await set.failTransactionOf('insert');
    await _transaction(() async {
      runs++;
      await Future.wait(<Future<void>>[
        SendWelcomeEmail(userId: 2).dispatch(),
        SendWelcomeEmail(userId: 3).dispatch(),
      ]);
    });
    expect(runs, 2);
    expect(await _count('jobs'), 3);
  });

  test('afterCommit: false works next to a redis connection', () async {
    Queue.configure(
      QueueConfig(
        driver: 'mongo',
        jobs: jobRegistry,
        connection: set.name,
        afterCommit: true,
        connections: <String, QueueConfig>{'r': QueueConfig(driver: 'redis')},
      ),
    );
    await expectLater(
      _transaction(() => SendWelcomeEmail(userId: 1).dispatch()),
      throwsStateError,
    );
    await _transaction(() async {
      await SendWelcomeEmail(userId: 1).dispatch(afterCommit: false);
      expect(await Queue.driver.pop('default'), isNull);
    });
    expect(await _count('jobs'), 1);
  });

  test('the fake works in a transaction', () async {
    QueueFake fake = Queue.fake();
    addTearDown(Queue.restore);
    Queue.configure(QueueConfig(jobs: jobRegistry, afterCommit: true));
    await _transaction(() => SendWelcomeEmail(userId: 1).dispatch());
    fake.assertPushed<SendWelcomeEmail>();
  });

  test('a queue that can not join the transaction throws', () async {
    for (QueueConfig config in <QueueConfig>[
      // sync would run the job before the commit
      QueueConfig(jobs: jobRegistry, connection: set.name),
      // the jobs are on another server
      QueueConfig(
        driver: 'mongo',
        jobs: jobRegistry,
        connection: set.name,
        connections: <String, QueueConfig>{
          'other': QueueConfig(
            driver: 'mongo',
            connection: testStores.first.name,
          ),
        },
      ),
    ]) {
      Queue.configure(config);
      await expectLater(
        _transaction(
          () => SendWelcomeEmail(userId: 1).dispatch(afterCommit: true),
        ),
        throwsStateError,
      );
      expect(JobLog.handled, isEmpty);
      expect(await _count('jobs'), 0);
    }
  });
}
