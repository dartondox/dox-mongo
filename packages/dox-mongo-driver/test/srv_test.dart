import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';

void main() {
  test('mongodb+srv with a name that DNS does not have', () async {
    MongoClient client = MongoClient.open(
      'mongodb+srv://user:secret@db.dox.invalid/?serverSelectionTimeoutMS=1000',
    );
    addTearDown(client.close);
    Stopwatch time = Stopwatch()..start();
    await expectLater(
      client.database('admin').runCommand(Doc('{"ping":1}')),
      throwsA(
        isA<MongoConnectionException>().having(
          (MongoConnectionException e) => e.message,
          'message',
          allOf(contains('db.dox.invalid'), isNot(contains('secret'))),
        ),
      ),
    );
    expect(time.elapsed.inSeconds, lessThan(10));
  });
}
