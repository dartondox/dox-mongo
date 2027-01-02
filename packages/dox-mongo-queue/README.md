# dox_mongo_queue

This package keeps the jobs of [dox_queue](https://pub.dev/packages/dox_queue) in MongoDB. It uses the MongoDB connection that your app has with [dox_mongo](https://pub.dev/packages/dox_mongo).

It gives you:

- The `mongo` driver for jobs and failed jobs.
- The store for `Queue.batch()`.
- Jobs that are a part of `Mongo.transaction()`.

It works with MongoDB 7.0 or newer. Only transactions need a replica set.

## Install

```bash
dart pub add dox_mongo_queue dox_queue dox_mongo
```

## Set up a Dox app

1. Open the MongoDB connection in a provider, as the [dox_mongo README](https://pub.dev/packages/dox_mongo) shows.

2. Set the driver in `lib/config/queue.dart`:

   ```dart
   import 'package:dox_queue/dox_queue.dart';

   import '../generated/jobs.g.dart';

   QueueConfig queueConfig = QueueConfig(
     driver: 'mongo',
     jobs: jobRegistry,
   );
   ```

3. Extend `MongoQueueProvider` in `lib/providers/queue_provider.dart`:

   ```dart
   import 'package:dox_mongo_queue/dox_mongo_queue.dart';

   import '../config/queue.dart';

   class AppQueueProvider extends MongoQueueProvider {
     AppQueueProvider() : super(queueConfig);
   }
   ```

4. Write the worker file `bin/queue.dart`:

   ```dart
   import 'dart:io';

   import 'package:dox_queue/dox_queue.dart';
   import 'package:my_app/config/app.dart';

   Future<void> main(List<String> args) async {
     exitCode = await QueueWorker(app: appConfig).run(args);
   }
   ```

There are no migrations. The queue makes its collections and its index when you use it for the first time.

## Use it

Write a job:

```dart
@Job()
class SendWelcomeEmail extends DoxJob {
  SendWelcomeEmail({required this.email});

  final String email;

  @override
  Future<void> handle() async {
    // send the email
  }
}
```

Run the build, so that the queue knows the job:

```bash
dart run build_runner build
```

Dispatch the job:

```dart
await SendWelcomeEmail(email: 'ann@example.com').dispatch();
```

Start a worker:

```bash
dart run bin/queue.dart work
```

Delays, retries, unique jobs, chains, batches and the worker commands are the same for all drivers. The [dox_queue README](https://pub.dev/packages/dox_queue) explains them.

## Dispatch a job in a transaction

A job that you dispatch in `Mongo.transaction()` is a part of the transaction. Workers get the job only after the commit. If the transaction stops with an error, the job is not in the queue.

```dart
await Mongo.transaction(() async {
  User user = User()..email = email;
  await user.save();
  await SendWelcomeEmail(email: email).dispatch();
});
```

You do not have to set `afterCommit`. A batch and a chain are also a part of the transaction.

In a transaction, `await` each dispatch alone. Do not put a dispatch in one `Future.wait` with model queries.

### If a queue cannot be a part of the transaction

The job is a part of the transaction only when the queue uses the `mongo` driver and the MongoDB connection of the transaction. For all other queues, set `afterCommit: true`. The queue then gets the job after the commit:

```dart
await SendWelcomeEmail(email: email)
    .dispatch(connection: 'redis', afterCommit: true);
```

This is possible in a transaction of the default MongoDB connection, or of a connection that one of your `mongo` queues uses. For a transaction of a different connection, use `Mongo.afterCommit()`:

```dart
await Mongo.afterCommit(
  () => SendWelcomeEmail(email: email).dispatch(),
  connection: 'name',
);
```

A job that waits for the commit is only in memory. If the app crashes immediately after the commit, the job is lost. Thus, do not set `afterCommit: true` for a job that can be a part of the transaction.

### Dispatch a unique job

A `ShouldBeUnique` job has a lock in the cache, and the lock cannot be a part of the transaction. Dispatch the job after the commit:

```dart
await Mongo.transaction(() async {
  await order.save();
  await Mongo.afterCommit(() => SendInvoice(order.id!).dispatch());
});
```

If the transaction uses a different connection, add its name: `Mongo.afterCommit(callback, connection: 'name')`.

A `mongo` queue throws a `StateError` if it must write a unique job as a part of the transaction.

## Use another MongoDB connection

Give the connection a name in `MongoConfig`. Then use the name in the queue config:

```dart
QueueConfig queueConfig = QueueConfig(
  driver: 'mongo',
  connection: 'jobs',
  jobs: jobRegistry,
);
```

A job is then a part of a transaction only if the transaction uses the same connection: `Mongo.transaction(body, connection: 'jobs')`. In a transaction of the default connection, set `afterCommit: true`.

If you have two queue connections, give each one its own database. Queue connections with the same database share their jobs.

### If the connection string has a `readPreference`

With a `readPreference`, a read can go to a server that does not have the last write. Then `retry` can miss a new failed job, and `Queue.batch()` can throw an error. Open a second connection without this option for the queue:

```dart
Mongo.open(mongoConfig);
Mongo.open(
  const MongoConfig(
    name: 'jobs',
    url: 'mongodb://db1,db2,db3/blog?replicaSet=rs0',
  ),
);
```

## Run the worker in the web server

A small app can run its worker in the web server, with `inProcess: true` in the queue config. Dox stops the providers in their order. Put the queue provider before the MongoDB provider, so that the last jobs can end before the connection closes:

```dart
AppConfig appConfig = AppConfig(
  // your other settings
  providers: <DoxProvider>[AppQueueProvider(), MongoProvider()],
);
```

## The collections

| Collection | What it has |
| --- | --- |
| `jobs` | The jobs that wait, and the jobs that a worker runs now |
| `failed_jobs` | The jobs that failed all their tries |
| `job_batches` | The batches of `Queue.batch()` |

## Use it without a provider

Call `QueueMongo.register()` before `Queue.configure()`:

```dart
Mongo.open(mongoConfig);
QueueMongo.register();
Queue.configure(queueConfig);
```
