import 'package:dox_mongo_queue/dox_mongo_queue.dart';
import 'package:dox_queue/dox_queue.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  const MongoBatchRepository batches = MongoBatchRepository();
  DateTime start = DateTime.fromMillisecondsSinceEpoch(1700000000000);
  DateTime later = start.add(const Duration(minutes: 1));

  setUpAll(setUpTestApp);
  setUp(() async {
    await testStores.first.reset();
    Queue.configure(testStores.first.config());
    await batches.create(
      Batch(
        id: 'b',
        name: 'import',
        totalJobs: 100,
        pendingJobs: 100,
        failedJobs: 0,
        createdAt: start,
        options: const <String, Object?>{'queue': 'emails'},
      ),
    );
  });

  test('find gives the batch as it was saved', () async {
    Batch batch = (await batches.find('b'))!;
    expect(batch.name, 'import');
    expect(batch.createdAt, start);
    expect(batch.options, <String, Object?>{'queue': 'emails'});
    expect(batch.finished, isFalse);
    expect(await batches.find('x'), isNull);
  });

  test('one of many changes at once sees the end', () async {
    List<Batch?> after = await Future.wait(<Future<Batch?>>[
      for (int i = 0; i < 100; i++) batches.change('b', pending: -1),
    ]);
    expect(after.where((Batch? b) => b!.pendingJobs == 0), hasLength(1));
  });

  test('failed jobs never go below 0, no change is lost', () async {
    await Future.wait(<Future<Batch?>>[
      for (int i = 0; i < 20; i++) ...<Future<Batch?>>[
        batches.change('b', pending: -1, failed: -1),
        batches.change('b', failed: 1),
      ],
    ]);
    Batch batch = (await batches.find('b'))!;
    expect(batch.pendingJobs, 80);
    expect(batch.failedJobs, inInclusiveRange(0, 20));
    expect((await batches.change('b', failed: -50))!.failedJobs, 0);
    expect(await batches.change('x', failed: -1), isNull);
  });

  test('cancel works once and keeps the finish time', () async {
    await batches.finish('b', start);
    await batches.finish('b', later);
    expect((await batches.cancel('b', later))!.finishedAt, start);
    expect(await batches.cancel('b', later), isNull);
    expect(await batches.change('b', total: 1, onlyOpen: true), isNull);
  });

  test('a count that only the write concern refused is not lost', () async {
    await testStores.first.failConcernOf('findAndModify');
    expect((await batches.change('b', pending: -1))!.pendingJobs, 99);
  });

  test('a finish that only the write concern refused is done', () async {
    await testStores.first.failConcernOf('update');
    await batches.finish('b', start);
    expect((await batches.find('b'))!.finishedAt, start);
  });

  test('a prune that only the write concern refused is counted', () async {
    await batches.finish('b', start);
    await testStores.first.failConcernOf('delete');
    expect(await batches.prune(later), 1);
  });

  test('a create that only the write concern refused is done', () async {
    Batch batch = (await batches.find('b'))!;
    await testStores.first.reset();
    await testStores.first.failConcernOf('insert');
    await batches.create(batch);
    expect((await batches.find('b'))?.name, 'import');
  });
}
