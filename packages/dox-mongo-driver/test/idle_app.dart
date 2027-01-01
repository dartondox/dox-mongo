import 'dart:io';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// Opens a server two times and closes nothing: the process must end.
Future<void> main(List<String> arguments) async {
  MongoClient client = MongoClient.open(arguments.single);
  MongoClient.open(arguments.single);
  await client.database('admin').runCommand(BsonDocument()..setInt('ping', 1));
  stdout.writeln('done');
}
