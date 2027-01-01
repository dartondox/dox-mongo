import 'dart:isolate';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

import 'mongo_server.dart';

/// Writes all the time, and counts what the server said it did. It is also an
/// app, which `Isolate.spawnUri` starts in an isolate group of its own.
///
/// Its arguments: the handle of a client, a name, and for how many milliseconds
/// it runs.
Future<void> main(List<String> arguments, SendPort to) async => to.send(
  (await Failover.run(
    int.parse(arguments[0]),
    arguments[1],
    int.parse(arguments[2]),
  )).toList(),
);

final class Failover {
  Failover(this.name);

  static const String database = 'failover';

  final String name;

  /// How many of each are done.
  int inserts = 0;
  int updates = 0;
  int transactions = 0;
  int reads = 0;

  /// The longest wait for a write and for a read, in milliseconds.
  int longest = 0;
  int longestRead = 0;
  String error = '';

  /// For a `SendPort` to another isolate group.
  List<Object> toList() => <Object>[
    name,
    inserts,
    updates,
    transactions,
    reads,
    longest,
    longestRead,
    error,
  ];

  factory Failover.fromList(List<Object?> from) => Failover(from[0]! as String)
    ..inserts = from[1]! as int
    ..updates = from[2]! as int
    ..transactions = from[3]! as int
    ..reads = from[4]! as int
    ..longest = from[5]! as int
    ..longestRead = from[6]! as int
    ..error = from[7]! as String;

  static Future<Failover> run(int handle, String name, int time) async {
    Failover result = Failover(name);
    MongoClient client = MongoClient.fromHandle(handle);
    try {
      await Future.wait(<Future<void>>[
        for (Future<void> Function(MongoClient client, int i) work
            in <Future<void> Function(MongoClient client, int i)>[
              result._insert,
              result._update,
              result._transaction,
              result._read,
            ])
          result._repeat(client, work, Duration(milliseconds: time)),
      ]);
    } on Object catch (e, stack) {
      result.error = '$e\n$stack';
    } finally {
      client.close();
    }
    return result;
  }

  Future<void> _repeat(
    MongoClient client,
    Future<void> Function(MongoClient client, int i) work,
    Duration time,
  ) async {
    Stopwatch all = Stopwatch()..start();
    for (int i = 0; all.elapsed < time; i++) {
      Stopwatch one = Stopwatch()..start();
      await work(client, i);
      int wait = one.elapsedMilliseconds;
      if (work == _read) {
        if (wait > longestRead) longestRead = wait;
      } else if (wait > longest) {
        longest = wait;
      }
    }
  }

  BsonDocument get _id => BsonDocument()..setString('_id', name);

  static MongoCollection<BsonDocument> rows(MongoClient client, String name) =>
      client.database(database).collection(name);

  Future<void> _insert(MongoClient client, int i) async {
    await rows(client, 'inserts').insertOne(
      BsonDocument()
        ..setString('_id', '$name $i')
        ..setString('name', name),
    );
    inserts++;
  }

  Future<void> _update(MongoClient client, int i) async {
    await rows(
      client,
      'updates',
    ).updateOne(_id, Doc(r'{"$inc":{"n":1}}'), upsert: true);
    updates++;
  }

  /// One document more and one count more, or none of both.
  Future<void> _transaction(MongoClient client, int i) async {
    await client.transaction((MongoSession session) async {
      await rows(
        client,
        'parts',
      ).insertOne(BsonDocument()..setString('name', name), session: session);
      await rows(client, 'counts').updateOne(
        _id,
        Doc(r'{"$inc":{"n":1}}'),
        upsert: true,
        session: session,
      );
    });
    transactions++;
  }

  Future<void> _read(MongoClient client, int i) async {
    await rows(client, 'updates').findOne(_id);
    reads++;
  }
}
