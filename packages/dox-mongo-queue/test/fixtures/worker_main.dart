import 'dart:io';
import 'dart:isolate';

import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_queue/dox_mongo_queue.dart';
import 'package:dox_queue/dox_queue.dart';

/// Writes its number into the `done` collection, after [millis].
class MarkJob extends DoxJob {
  MarkJob(this.number, {this.millis = 0});

  final int number;
  final int millis;

  @override
  int get tries => 5;

  @override
  Future<void> handle() async {
    if (millis > 0) await Future<void>.delayed(Duration(milliseconds: millis));
    await Mongo.database()
        .collection('done')
        .insertOne(BsonDocument()..setInt('number', number));
  }

  static Map<String, Object?> encode(DoxJob job) {
    MarkJob value = job as MarkJob;
    return <String, Object?>{'number': value.number, 'millis': value.millis};
  }

  static DoxJob decode(Map<String, Object?> data) =>
      MarkJob(data['number']! as int, millis: data['millis']! as int);
}

/// An app with a queue in MongoDB, as a process or as an isolate.
abstract final class MarkApp {
  static QueueConfig config(Duration retryAfter, {bool inProcess = false}) =>
      QueueConfig(
        driver: 'mongo',
        inProcess: inProcess,
        jobs: const JobRegistry(<JobCodec>[
          JobCodec('MarkJob', MarkJob, MarkJob.encode, MarkJob.decode),
        ]),
        retryAfter: retryAfter,
      );

  /// The queue provider is the first one, as the README says.
  static AppConfig app(
    String url,
    Duration retryAfter, [
    bool inProcess = false,
  ]) => AppConfig(
    appKey: 'k' * 32,
    totalIsolate: 1,
    logger: const LoggerConfig(enabled: true),
    providers: <DoxProvider>[
      MongoQueueProvider(config(retryAfter, inProcess: inProcess)),
      MongoProvider(url),
    ],
  );

  /// Opens the queue in this isolate.
  static void open(String url, {Duration? retryAfter}) {
    Dox().initialize(AppConfig(appKey: 'k' * 32, totalIsolate: 1));
    QueueMongo.register();
    Mongo.open(MongoConfig(url: url));
    Queue.configure(config(retryAfter ?? const Duration(seconds: 90)));
  }

  /// Pushes [count] jobs from number [first] on, then works until the queue is
  /// empty.
  static Future<String> pushAndWork(String url, int first, int count) async {
    open(url);
    try {
      await Future.wait(<Future<void>>[
        for (int i = 0; i < count; i++) MarkJob(first + i).dispatch(),
      ]);
      await Worker(
        driver: Queue.driver,
        jobs: Queue.config.jobs,
        options: const WorkerOptions(concurrency: 4, stopWhenEmpty: true),
      ).run();
      return 'ok';
    } catch (error, stack) {
      return '$error\n$stack';
    } finally {
      Mongo.close();
    }
  }
}

class MongoProvider extends DoxProvider {
  MongoProvider(this.url);

  final String url;

  @override
  void setup() => Mongo.open(MongoConfig(url: url));

  @override
  void shutdown() => Mongo.close();
}

/// As a process: `<url> <retryAfter in ms> <queue args>`. As an isolate, with
/// [to]: `<url> <first> <count>`, see [MarkApp.pushAndWork].
Future<void> main(List<String> args, [SendPort? to]) async {
  if (to != null) {
    to.send(
      await MarkApp.pushAndWork(
        args[0],
        int.parse(args[1]),
        int.parse(args[2]),
      ),
    );
    return;
  }
  Duration retryAfter = Duration(milliseconds: int.parse(args[1]));
  exitCode = await QueueWorker(app: MarkApp.app(args[0], retryAfter))
      .run(args.skip(2).toList());
}
