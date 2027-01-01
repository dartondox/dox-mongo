import 'dart:async';
import 'dart:isolate';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';

/// Gets all inserts of a collection, until the `_id` is -1. It is also an app,
/// which `Isolate.spawnUri` starts in an isolate group of its own.
///
/// Its arguments: the handle of a client, and the name of a collection.
Future<void> main(List<String> arguments, SendPort to) =>
    Watcher.run(int.parse(arguments[0]), arguments[1], to);

abstract final class Watcher {
  /// Says `ready`, and then `good <count>` or what is wrong.
  static Future<void> run(int handle, String name, SendPort to) async {
    MongoClient client = MongoClient.fromHandle(handle);
    MongoChangeStream<BsonDocument> stream = client
        .database('streams')
        .collection(name)
        .watch();
    stream.ready.then((_) => to.send('ready')).ignore();
    try {
      int next = 0;
      await for (MongoChange<BsonDocument> change in stream) {
        int id = change.documentKey!.getInt('_id');
        if (id == -1) break;
        if (id != next) throw StateError('got $id, not $next');
        next++;
      }
      to.send('good $next');
    } on Object catch (e, stack) {
      to.send('$e\n$stack');
    } finally {
      client.close();
    }
  }
}
