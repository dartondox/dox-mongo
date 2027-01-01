@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_queue/dox_queue.dart';
import 'package:test/test.dart';

import '../../dox-mongo-driver/test/replica_set.dart';
import 'fixtures/worker_main.dart';

/// The primary dies while jobs are pushed and run. Each job that `dispatch()`
/// took must run.
void main() {
  late ReplicaSet set;

  setUpAll(() async {
    set = await ReplicaSet.start();
    MarkApp.open(set.url(), retryAfter: const Duration(seconds: 8));
  });
  tearDownAll(Mongo.close);

  test('the primary dies under load: no job is lost', () async {
    Worker worker = Worker(
      driver: Queue.driver,
      jobs: Queue.config.jobs,
      options: const WorkerOptions(
        concurrency: 8,
        sleep: Duration(milliseconds: 100),
      ),
    );
    Future<void> working = worker.run();
    Set<int> pushed = <int>{};
    int next = 0;
    int refused = 0;
    bool isOver = false;
    Future<void> push() async {
      while (!isOver) {
        int number = next++;
        try {
          await MarkJob(number).dispatch();
          pushed.add(number);
        } on MongoException {
          refused++;
        }
      }
    }

    List<Future<void>> pushes = <Future<void>>[
      for (int i = 0; i < 4; i++) push(),
    ];
    await Future<void>.delayed(const Duration(seconds: 2));
    int dead = await set.primary();
    int before = pushed.length;
    await set.kill(dead);
    await Future<void>.delayed(const Duration(seconds: 8));
    isOver = true;
    await Future.wait(pushes);
    expect(pushed.length, greaterThan(before));

    MongoCollection<BsonDocument> jobs = Mongo.database().collection('jobs');
    Stopwatch wait = Stopwatch()..start();
    while (await jobs.countDocuments(BsonDocument()) > 0 &&
        wait.elapsed.inSeconds < 60) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    worker.stop();
    await working;
    Set<int> done = <int>{};
    int runs = 0;
    await for (BsonDocument row
        in Mongo.database().collection('done').find(BsonDocument())) {
      runs++;
      done.add(row.getInt('number'));
    }
    print(
      '${pushed.length} pushed, $refused refused, '
      '${runs - done.length} ran again',
    );
    expect(pushed.difference(done), isEmpty);
    expect(await Queue.driver.failed(), isEmpty);
  });
}
