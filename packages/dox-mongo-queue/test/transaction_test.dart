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

final JobRegistry registry = JobRegistry(<JobCodec>[
  ...jobRegistry.codecs,
  const JobCodec(
    'UniqueEmail',
    UniqueEmail,
    UniqueEmail.encode,
    UniqueEmail.decode,
  ),
]);

final Matcher throwsStop = throwsA(
  isA<StateError>().having((StateError e) => e.message, 'message', 'stop'),
);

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
              allOf(
                contains('ShouldBeUnique'),
                contains(
                  "Mongo.afterCommit(() => job.dispatch(), connection: 'set')",
                ),
              ),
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
    await _transaction(() async {
      await SendWelcomeEmail(userId: 1).dispatch(afterCommit: false);
      expect(await Queue.driver.pop('default'), isNull);
      expect(
        await set
            .collection('jobs')
            .countDocuments(BsonDocument(), session: Mongo.session(set.name)),
        1,
      );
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

  group('with a queue that can not join, a job waits for the commit:', () {
    TestStore alone = testStores.first;

    /// The main queue is in the connection of the transaction, `sync` runs its
    /// jobs in the push, and `alone` is on another server.
    setUp(() async {
      await alone.reset();
      Queue.configure(
        QueueConfig(
          driver: 'mongo',
          jobs: registry,
          connection: set.name,
          afterCommit: true,
          connections: <String, QueueConfig>{
            'sync': QueueConfig(),
            'alone': QueueConfig(driver: 'mongo', connection: alone.name),
          },
        ),
      );
    });

    Future<int> countAlone() =>
        alone.collection('jobs').countDocuments(BsonDocument());

    /// One job for each queue.
    Future<void> dispatchAll(int userId) async {
      for (String? queue in <String?>[null, 'sync', 'alone']) {
        String id = await SendWelcomeEmail(userId: userId)
            .dispatch(connection: queue);
        expect(id, isNotEmpty);
      }
      expect(JobLog.handled, isEmpty);
      expect(await countAlone(), 0);
    }

    test('a commit', () async {
      await _transaction(() => dispatchAll(1));
      expect(JobLog.handled, <String>['welcome 1']);
      expect(await _count('jobs'), 1);
      expect(await countAlone(), 1);
    });

    test('an abort drops the jobs', () async {
      await expectLater(
        _transaction(() async {
          await dispatchAll(1);
          throw StateError('stop');
        }),
        throwsStop,
      );
      expect(JobLog.handled, isEmpty);
      expect(await _count('jobs'), 0);
      expect(await countAlone(), 0);
    });

    test('a body that runs two times pushes each job one time', () async {
      int runs = 0;
      await SendWelcomeEmail(userId: 0).dispatch();
      await set.failTransactionOf('insert');
      await _transaction(() async {
        await dispatchAll(++runs);
        await set
            .collection('job_batches')
            .insertOne(
              BsonDocument()..setString('_id', 'x'),
              session: Mongo.session(set.name),
            );
      });
      expect(runs, 2);
      expect(JobLog.handled, <String>['welcome 2']);
      expect(await _count('jobs'), 2);
      expect(await countAlone(), 1);
    });

    test('a batch', () async {
      Batch batch = await _transaction(() async {
        Batch batch = await Queue.batch(<DoxJob>[
          SendWelcomeEmail(userId: 1),
          SendWelcomeEmail(userId: 2),
        ]).dispatch(connection: 'sync');
        expect(JobLog.handled, isEmpty);
        return batch;
      });
      expect(JobLog.handled, <String>['welcome 1', 'welcome 2']);
      expect((await Queue.findBatch(batch.id))?.finished, isTrue);
    });

    test('a unique job takes its lock after the commit', () async {
      for (String? queue in <String?>[null, 'alone']) {
        await expectLater(
          _transaction(() async {
            await UniqueEmail().dispatch(connection: queue);
            throw StateError('stop');
          }),
          throwsStop,
        );
        int runs = 0;
        await _transaction(() async {
          await UniqueEmail().dispatch(connection: queue);
          if (++runs == 1) {
            throw const MongoException(
              'again',
              labels: <String>[MongoException.transient],
            );
          }
        });
        expect(runs, 2);
        // the lock is there now, until the job is done
        expect(await UniqueEmail().dispatch(connection: queue), isEmpty);
        await Worker(
          driver: Queue.driverOf(queue),
          jobs: registry,
          options: const WorkerOptions(stopWhenEmpty: true),
        ).run();
      }
      expect(await UniqueEmail().dispatch(), isNotEmpty);
      expect(await _count('jobs'), 1);
      expect(await countAlone(), 0);
    });

    test('with two transactions, for the last commit', () async {
      // the default connection is another database on the same server
      Mongo.open(MongoConfig(url: '${testUrls[set.name]}2'));
      Future<void> both({required bool outerIsDefault, bool fails = false}) {
        String outer = outerIsDefault ? Mongo.defaultName : set.name;
        String inner = outerIsDefault ? set.name : Mongo.defaultName;
        return Mongo.transaction(() async {
          try {
            await Mongo.transaction(() async {
              await SendWelcomeEmail(userId: 1).dispatch(connection: 'sync');
              if (fails) throw StateError('stop');
            }, connection: inner);
          } on StateError {
            // only the inner one aborts
          }
          expect(JobLog.handled, isEmpty);
        }, connection: outer);
      }

      for (bool outerIsDefault in <bool>[true, false]) {
        await both(outerIsDefault: outerIsDefault, fails: true);
        expect(JobLog.handled, isEmpty);
        await both(outerIsDefault: outerIsDefault);
        expect(JobLog.handled, <String>['welcome 1']);
        JobLog.clear();
      }
    });
  });

  group('a transaction on the connection of a second queue:', () {
    /// Another database on the same server.
    const String second = 'second';

    setUp(() async {
      Mongo.open(MongoConfig(url: '${testUrls[set.name]}3', name: second));
      await Mongo.database(second)
          .collection('jobs')
          .deleteMany(BsonDocument());
      Queue.configure(
        QueueConfig(
          driver: 'mongo',
          jobs: registry,
          connection: set.name,
          afterCommit: true,
          connections: <String, QueueConfig>{
            'sync': QueueConfig(),
            'second': QueueConfig(driver: 'mongo', connection: second),
            // no such MongoDB connection, and nobody uses it
            'closed': QueueConfig(driver: 'mongo', connection: 'missing'),
          },
        ),
      );
    });

    Future<int> countSecond() =>
        Mongo.database(second)
            .collection('jobs')
            .countDocuments(BsonDocument());

    for (String? queue in <String?>[null, 'sync', 'second']) {
      test('a job for the queue ${queue ?? 'main'}', () async {
        Future<void> dispatch({required bool fails}) =>
            Mongo.transaction(() async {
              await SendWelcomeEmail(userId: 1).dispatch(connection: queue);
              expect(JobLog.handled, isEmpty);
              expect(await _count('jobs') + await countSecond(), 0);
              if (fails) throw StateError('stop');
            }, connection: second);

        await expectLater(dispatch(fails: true), throwsStop);
        expect(JobLog.handled, isEmpty);
        expect(await _count('jobs') + await countSecond(), 0);

        // also in another one that is committed
        await _transaction(
          () => expectLater(dispatch(fails: true), throwsStop),
        );
        expect(JobLog.handled, isEmpty);
        expect(await _count('jobs') + await countSecond(), 0);

        await dispatch(fails: false);
        expect(JobLog.handled, hasLength(queue == 'sync' ? 1 : 0));
        expect(await _count('jobs'), queue == null ? 1 : 0);
        expect(await countSecond(), queue == 'second' ? 1 : 0);
      });
    }
  });

  test('a unique job in Mongo.afterCommit()', () async {
    Queue.configure(_config(jobs: registry, afterCommit: true));
    Future<void> dispatch() =>
        Mongo.afterCommit(() => UniqueEmail().dispatch(), connection: set.name);
    await expectLater(
      _transaction(() async {
        await dispatch();
        throw StateError('stop');
      }),
      throwsStop,
    );
    int runs = 0;
    await _transaction(() async {
      await dispatch();
      if (++runs == 1) {
        throw const MongoException(
          'again',
          labels: <String>[MongoException.transient],
        );
      }
    });
    expect(runs, 2);
    expect(await _count('jobs'), 1);
    expect(await UniqueEmail().dispatch(), isEmpty);
  });
}
