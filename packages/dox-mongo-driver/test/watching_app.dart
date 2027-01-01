import 'dart:io';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// Waits for changes, and closes the client: the process must end then.
///
/// Its arguments: the url, and the name of a collection.
Future<void> main(List<String> arguments) async {
  MongoClient client = MongoClient.open(arguments[0]);
  MongoChangeStream<BsonDocument> stream = client
      .database('streams')
      .collection(arguments[1])
      .watch(maxAwaitTime: const Duration(seconds: 20));
  Future<void> end = stream.drain<void>();
  await stream.ready;
  await Future<void>.delayed(const Duration(milliseconds: 200));
  client.close();
  stdout.writeln('closed');
  await end;
}
