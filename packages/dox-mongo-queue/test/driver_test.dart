import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_queue/dox_mongo_queue.dart';
import 'package:dox_queue/dox_queue.dart';
import 'package:test/test.dart';

import 'support.dart';

JobPayload _payload(String id, {String queue = 'default'}) {
  return JobPayload(id: id, job: 'SendWelcomeEmail', queue: queue, data: '{}');
}

Future<void> _wait(int millis) {
  return Future<void>.delayed(Duration(milliseconds: millis));
}

enum _WorkerAct { fails, stops }

/// Something happens between the push and the next step of `retry()`: a worker
/// takes the job and it fails again, or the process stops.
class _FastWorker extends MongoQueueDriver {
  _FastWorker(String connection, this.act) : super(connection: connection);

  final _WorkerAct act;

  @override
  Future<void> push(
    JobPayload payload, {
    Duration delay = Duration.zero,
  }) async {
    await super.push(payload, delay: delay);
    if (act == _WorkerAct.stops) throw StateError('stopped');
    await this.fail((await pop(payload.queue))!, 'second');
  }
}

void main() {
  setUpAll(setUpTestApp);

  for (TestStore store in testStores) {
    group('${store.name} driver', () {
      late QueueDriver driver;

      setUp(() async {
        await store.reset();
        driver = store
            .config(retryAfter: const Duration(milliseconds: 400))
            .createDriver();
      });

      tearDown(() async {
        await driver.close();
      });

      test('push, pop and delete', () async {
        await driver.push(_payload('a'));
        await driver.push(_payload('b'));
        ReservedJob? first = await driver.pop('default');
        expect(first!.payload.id, 'a');
        expect(first.attempts, 1);
        expect(first.payload.data, '{}');
        await driver.delete(first);
        ReservedJob? second = await driver.pop('default');
        expect(second!.payload.id, 'b');
        await driver.delete(second);
        expect(await driver.pop('default'), isNull);
      });

      test('queues are apart', () async {
        await driver.push(_payload('a', queue: 'emails'));
        expect(await driver.pop('default'), isNull);
        expect((await driver.pop('emails'))!.payload.id, 'a');
      });

      test('a delayed job comes after its delay', () async {
        await driver.push(
          _payload('a'),
          delay: const Duration(milliseconds: 300),
        );
        expect(await driver.pop('default'), isNull);
        await _wait(400);
        expect((await driver.pop('default'))!.payload.id, 'a');
      });

      test('release puts the job back with one more attempt', () async {
        await driver.push(_payload('a'));
        ReservedJob first = (await driver.pop('default'))!;
        await driver.release(first, const Duration(milliseconds: 200));
        expect(await driver.pop('default'), isNull);
        await _wait(300);
        ReservedJob again = (await driver.pop('default'))!;
        expect(again.payload.id, 'a');
        expect(again.attempts, 2);
      });

      test('the job of a crashed worker comes back after retryAfter', () async {
        await driver.push(_payload('a'));
        ReservedJob first = (await driver.pop('default'))!;
        expect(first.attempts, 1);
        // the worker crashed: no delete, no release
        expect(await driver.pop('default'), isNull);
        await _wait(500);
        ReservedJob again = (await driver.pop('default'))!;
        expect(again.payload.id, 'a');
        expect(again.attempts, 2);
      });

      test('popAny takes the first queue first, then the oldest job', () async {
        MultiQueuePop many = driver as MultiQueuePop;
        await driver.push(_payload('d1'));
        await driver.push(_payload('h1', queue: 'high'));
        await driver.push(_payload('d2'));
        await driver.push(_payload('h2', queue: 'high'));
        await driver.push(
          _payload('h0', queue: 'high'),
          delay: const Duration(seconds: 30),
        );
        List<String> order = <String>[];
        for (int i = 0; i < 4; i++) {
          ReservedJob job = (await many.popAny(<String>['high', 'default']))!;
          expect(job.attempts, 1);
          order.add(job.payload.id);
        }
        // the delayed job is not due yet
        expect(order, <String>['h1', 'h2', 'd1', 'd2']);
        expect(await many.popAny(<String>['high', 'default']), isNull);
        expect(await many.popAny(<String>[]), isNull);
      });

      test('popAny gives back a job of a crashed worker', () async {
        MultiQueuePop many = driver as MultiQueuePop;
        await driver.push(_payload('a', queue: 'emails'));
        ReservedJob first = (await many.popAny(<String>['x', 'emails']))!;
        expect(first.attempts, 1);
        expect(await many.popAny(<String>['x', 'emails']), isNull);
        await _wait(500);
        ReservedJob again = (await many.popAny(<String>['x', 'emails']))!;
        expect(again.payload.id, 'a');
        expect(again.attempts, 2);
        await driver.delete(again);
        expect(await driver.pop('emails'), isNull);
      });

      test('two workers never get the same job with popAny', () async {
        MultiQueuePop many = driver as MultiQueuePop;
        for (int i = 0; i < 20; i++) {
          await driver.push(_payload('job$i', queue: i.isEven ? 'a' : 'b'));
        }
        List<ReservedJob?> taken = await Future.wait(<Future<ReservedJob?>>[
          for (int i = 0; i < 25; i++) many.popAny(<String>['a', 'b']),
        ]);
        List<String> ids = <String>[
          for (ReservedJob? job in taken)
            if (job != null) job.payload.id,
        ];
        expect(ids.length, 20);
        expect(ids.toSet().length, 20);
      });

      test('two workers never get the same job', () async {
        for (int i = 0; i < 20; i++) {
          await driver.push(_payload('job$i'));
        }
        List<ReservedJob?> taken = await Future.wait(<Future<ReservedJob?>>[
          for (int i = 0; i < 25; i++) driver.pop('default'),
        ]);
        List<String> ids = <String>[
          for (ReservedJob? job in taken)
            if (job != null) job.payload.id,
        ];
        expect(ids.length, 20);
        expect(ids.toSet().length, 20);
      });

      test('failed jobs: list, retry, forget and flush', () async {
        await driver.push(_payload('a'));
        await driver.push(_payload('b'));
        await driver.push(_payload('c'));
        for (int i = 0; i < 3; i++) {
          ReservedJob job = (await driver.pop('default'))!;
          await driver.fail(job, 'boom ${job.payload.id}\nstack');
        }
        expect(await driver.pop('default'), isNull);
        List<FailedJob> failed = await driver.failed();
        expect(failed.map(_id), unorderedEquals(<String>['a', 'b', 'c']));
        FailedJob a = failed.firstWhere(_isA);
        expect(a.error, 'boom a\nstack');
        expect(a.queue, 'default');
        expect(a.job, 'SendWelcomeEmail');
        expect(JobPayload.decode(a.payload).attempts, 1);

        expect(await driver.retry('a'), isTrue);
        expect(await driver.retry('a'), isFalse);
        ReservedJob again = (await driver.pop('default'))!;
        expect(again.payload.id, 'a');
        expect(again.attempts, 1);

        expect(await driver.forget('b'), isTrue);
        expect(await driver.forget('b'), isFalse);
        expect((await driver.failed()).map(_id), <String>['c']);
        await driver.flush();
        expect(await driver.failed(), isEmpty);
      });

      test(
        'a retried job that fails at once stays in the failed jobs',
        () async {
          await driver.push(_payload('a'));
          await driver.fail((await driver.pop('default'))!, 'first');
          expect(
            await _FastWorker(store.name, _WorkerAct.fails).retry('a'),
            isTrue,
          );
          expect((await driver.failed()).single.error, 'second');
        },
      );

      test('a retry that stops after the push keeps both jobs', () async {
        await driver.push(_payload('a'));
        await driver.fail((await driver.pop('default'))!, 'first');
        await expectLater(
          _FastWorker(store.name, _WorkerAct.stops).retry('a'),
          throwsStateError,
        );
        expect(await driver.failed(), hasLength(1));
        expect((await driver.pop('default'))?.payload.id, 'a');
      });

      test('a pop that only the write concern refused gives the job', () async {
        await driver.push(_payload('a'));
        await store.failConcernOf('findAndModify');
        expect((await driver.pop('default'))?.payload.id, 'a');
      });

      group('only the write concern refused', () {
        test('an insert', () async {
          await store.failConcernOf('insert');
          await driver.push(_payload('a'));
          expect((await driver.pop('default'))?.payload.id, 'a');
        });

        test('a push of many', () async {
          // a replica set does it in a transaction
          await store.failConcernOf(
            store.isReplicaSet ? 'commitTransaction' : 'insert',
            code: 100,
          );
          await (driver as BulkPush).pushAll(<JobPayload>[_payload('a')]);
          expect((await driver.pop('default'))?.payload.id, 'a');
        });

        test('an update', () async {
          await driver.push(_payload('a'));
          await store.failConcernOf('update');
          await driver.release((await driver.pop('default'))!, Duration.zero);
          ReservedJob job = (await driver.pop('default'))!;
          await store.failConcernOf('update');
          await driver.fail(job, 'boom');
          expect(await driver.failed(), hasLength(1));
          expect(await driver.clear('default'), 0);
        });

        test('a delete', () async {
          await driver.push(_payload('a'));
          ReservedJob job = (await driver.pop('default'))!;
          await store.failConcernOf('delete');
          await driver.delete(job);
          expect(await driver.clear('default'), 0);
        });

        test('a delete with a count', () async {
          await driver.push(_payload('a'));
          await driver.fail((await driver.pop('default'))!, 'boom');
          await store.failConcernOf('delete');
          expect(await driver.forget('a'), isTrue);
          await driver.push(_payload('b'));
          await store.failConcernOf('delete');
          expect(await driver.clear('default'), 1);
        });
      });

      test('a write that can be rolled back is an error', () async {
        // the primary steps down. On a replica set the driver tries two times.
        int times = store.isReplicaSet ? 2 : 1;
        await store.failConcernOf('delete', code: 11602, times: times);
        await expectLater(
          driver.forget('a'),
          throwsA(isA<MongoWriteException>()),
        );
      });

      test('clear deletes the jobs of one queue', () async {
        await driver.push(_payload('a'));
        await driver.push(_payload('b'), delay: const Duration(minutes: 1));
        await driver.push(_payload('c'));
        await driver.pop('default');
        await driver.push(_payload('d', queue: 'emails'));
        // one ready, one delayed, one reserved
        expect(await driver.clear('default'), 3);
        expect(await driver.pop('default'), isNull);
        expect(await driver.clear('default'), 0);
        expect((await driver.pop('emails'))!.payload.id, 'd');
      });

      test('pruneFailed deletes the old failed jobs', () async {
        await driver.push(_payload('a'));
        await driver.fail((await driver.pop('default'))!, 'boom');
        DateTime past = DateTime.now().subtract(const Duration(hours: 1));
        expect(await driver.pruneFailed(past), 0);
        expect(await driver.failed(), hasLength(1));
        DateTime later = DateTime.now().add(const Duration(seconds: 1));
        expect(await driver.pruneFailed(later), 1);
        expect(await driver.failed(), isEmpty);
      });

      test('release saves the new exception count', () async {
        await driver.push(_payload('a'));
        ReservedJob job = (await driver.pop('default'))!;
        ReservedJob next = ReservedJob(
          job.payload.withExceptions(2),
          attempts: job.attempts,
          ref: job.ref,
        );
        await driver.release(next, Duration.zero);
        ReservedJob again = (await driver.pop('default'))!;
        expect(again.payload.exceptions, 2);
        expect(again.attempts, 2);
      });

      test(
        'pushAll adds many jobs in order, in more than one insert',
        () async {
          // more than one insert of 400 rows: they run in a transaction
          List<JobPayload> jobs = <JobPayload>[
            for (int i = 0; i < 450; i++)
              _payload('job$i', queue: i == 449 ? 'emails' : 'default'),
          ];
          await (driver as BulkPush).pushAll(jobs);
          await (driver as BulkPush).pushAll(<JobPayload>[]);
          for (int i = 0; i < 449; i++) {
            ReservedJob job = (await driver.pop('default'))!;
            expect(job.payload.id, 'job$i');
            expect(job.attempts, 1);
            // the reservation is short here: do not let it come back
            await driver.delete(job);
          }
          expect(await driver.pop('default'), isNull);
          expect((await driver.pop('emails'))!.payload.id, 'job449');
        },
      );

      test('pushAll adds no job when one of them fails', () async {
        // over the 16 MB limit of a document
        JobPayload tooBig = JobPayload(
          id: 'big',
          job: 'SendWelcomeEmail',
          queue: 'default',
          data: 'x' * (17 << 20),
        );
        await expectLater(
          (driver as BulkPush).pushAll(<JobPayload>[
            _payload('a'),
            _payload('b'),
            tooBig,
          ]),
          throwsA(isA<MongoException>()),
        );
        expect(await store.collection('jobs').findOne(BsonDocument()), isNull);
      });

      test('release does nothing when another worker has the job', () async {
        await driver.push(_payload('a'));
        ReservedJob slow = (await driver.pop('default'))!;
        await _wait(500);
        ReservedJob other = (await driver.pop('default'))!;
        await driver.release(slow, Duration.zero);
        expect(await driver.pop('default'), isNull);
        await driver.release(other, Duration.zero);
        expect((await driver.pop('default'))!.attempts, 3);
      });

      test(
        'pushAll keeps big non-ASCII payloads, in more than one insert',
        () async {
          // 20 jobs of 100000 Burmese letters: 300 KB each in UTF-8, so
          // the 1 MB limit of one insert is passed many times
          String text = 'က' * 100000;
          List<JobPayload> jobs = <JobPayload>[
            for (int i = 0; i < 20; i++)
              JobPayload(
                id: 'big$i',
                job: 'SendWelcomeEmail',
                queue: 'default',
                data: '"$text"',
              ),
          ];
          await (driver as BulkPush).pushAll(jobs);
          for (int i = 0; i < 20; i++) {
            ReservedJob job = (await driver.pop('default'))!;
            expect(job.payload.id, 'big$i');
            expect(job.payload.data, '"$text"');
            await driver.delete(job);
          }
          expect(await driver.pop('default'), isNull);
        },
      );
    });
  }
}

String _id(FailedJob job) => job.id;

bool _isA(FailedJob job) => job.id == 'a';
