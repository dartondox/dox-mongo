import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'replica_set.dart';

void main() {
  late ReplicaSet set;
  Doc all = Doc('{}');

  setUpAll(() async => set = await ReplicaSet.start());

  test('first', () async {
    MongoClient client = MongoClient.open(set.url());
    MongoCollection<BsonDocument> rows = client
        .database('sets')
        .collection('a');
    await rows.insertOne(Doc('{"_id":1}'));
    expect(await rows.countDocuments(all), 1);
    await client.transaction((MongoSession session) async {
      await rows.insertOne(Doc('{"_id":2}'), session: session);
      expect(await rows.countDocuments(all), 1);
      expect(await rows.countDocuments(all, session: session), 2);
    });
    expect(await rows.countDocuments(all), 2);
    await rows.drop();
    client.close();
  });
}
