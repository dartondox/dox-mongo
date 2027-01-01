import 'dart:async';

import 'package:dox_mongo_driver/dox_mongo_driver.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';

/// It can not read the row with the `_id` 150.
final class PickyCodec implements BsonCodec<int> {
  const PickyCodec();

  @override
  int read(BsonReader reader) {
    int id = 0;
    while (reader.next()) {
      if (reader.name == '_id') id = reader.readInt();
    }
    if (id == 150) throw const FormatException('not this one');
    return id;
  }

  @override
  void write(BsonWriter writer, int value) => writer.writeInt('_id', value);
}

void main() {
  late MongoClient client;
  late MongoDatabase admin;
  late MongoCollection<BsonDocument> rows;
  Doc all = Doc('{}');

  /// One connection: a cursor that holds it would stop all other work.
  setUpAll(() async {
    MongoTestServer server = await MongoTestServer.start();
    client = MongoClient.open(
      server.url('maxPoolSize=1'),
      requestTimeout: const Duration(seconds: 20),
    );
    admin = client.database('admin');
    rows = client.database('cursors').collection('rows');
    await rows.drop();
    await rows.insertMany(<BsonDocument>[
      for (int i = 0; i < 10000; i++)
        BsonDocument()
          ..setInt('_id', i)
          ..setString('name', 'row $i'),
    ]);
  });

  tearDownAll(() => client.close());

  Future<BsonDocument> metrics() async =>
      (await admin.runCommand(Doc('{"serverStatus":1}')))
          .getDocument('metrics');

  Future<int> open() async => (await metrics())
      .getDocument('cursor')
      .getDocument('open')
      .getInt('total');

  Future<int> fetches() async => (await metrics())
      .getDocument('commands')
      .getDocument('getMore')
      .getInt('total');

  Future<void> noneIsOpen() => until(() async => await open() == 0);

  test('10000 rows over many batches, as a list and as a stream', () async {
    List<BsonDocument> list = await rows
        .find(all, sort: Doc('{"_id":1}'), batchSize: 700)
        .toList();
    expect(list, hasLength(10000));
    expect(list.last.getString('name'), 'row 9999');
    int next = 0;
    await for (BsonDocument row in rows.find(all, sort: Doc('{"_id":1}'))) {
      expect(row.getInt('_id'), next++);
    }
    expect(next, 10000);
    expect(
      await rows.aggregate(<BsonWritable>[
        Doc(r'{"$match":{"_id":{"$lt":5000}}}'),
      ], batchSize: 300).length,
      5000,
    );
    await noneIsOpen();
  });

  test('the limit holds over the batches', () async {
    for (int limit in <int>[1, 100, 101, 250, 300]) {
      expect(
        await rows.find(all, limit: limit, batchSize: 100).toList(),
        hasLength(limit),
      );
    }
    await noneIsOpen();
  });

  test('other commands run between two batches', () async {
    int count = 0;
    await for (BsonDocument row in rows.find(all, limit: 30, batchSize: 10)) {
      expect(await rows.findOne(row), isNotNull);
      count++;
    }
    expect(count, 30);
  });

  test('a loop that ends early closes the cursor on the server', () async {
    await for (BsonDocument _ in rows.find(all)) {
      break;
    }
    await noneIsOpen();
    expect(await rows.find(all).first, isNotNull);
    await noneIsOpen();
    await rows.find(all).listen(null).cancel();
    await noneIsOpen();
  });

  test('a paused listener gets no new batch', () async {
    List<BsonDocument> got = <BsonDocument>[];
    Completer<void> done = Completer<void>();
    late StreamSubscription<BsonDocument> listener;
    listener = rows.find(all, limit: 25, batchSize: 10).listen((
      BsonDocument row,
    ) {
      got.add(row);
      if (got.length == 3) listener.pause();
    }, onDone: done.complete);
    await until(() async => got.length == 3);
    int before = await fetches();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await fetches(), before);
    expect(got, hasLength(3));
    listener.resume();
    await done.future;
    expect(got, hasLength(25));
  });

  test('a row that the codec can not read', () async {
    MongoCollection<int> picky = rows.withCodec(const PickyCodec());
    await expectLater(
      picky.find(all, sort: Doc('{"_id":1}')).toList(),
      throwsFormatException,
    );
    List<int> got = <int>[];
    await expectLater(
      picky.find(all, sort: Doc('{"_id":1}')).forEach(got.add),
      throwsFormatException,
    );
    expect(got, <int>[for (int i = 0; i < 150; i++) i]);
    await noneIsOpen();
    expect(await picky.findOne(Doc('{"_id":3}')), 3);
  });

  test('a cursor that the server lost', () async {
    StreamIterator<BsonDocument> cursor = StreamIterator<BsonDocument>(
      rows.find(all, batchSize: 2),
    );
    expect(await cursor.moveNext(), isTrue);
    BsonDocument idle = (await admin.aggregate(<BsonWritable>[
      Doc(r'{"$currentOp":{"allUsers":true,"idleCursors":true}}'),
      Doc(r'{"$match":{"type":"idleCursor","ns":"cursors.rows"}}'),
    ]).toList()).single;
    await client
        .database('cursors')
        .runCommand(
          Doc('{"killCursors":"rows"}')..set(
            'cursors',
            BsonArray(<BsonValue>[idle.getDocument('cursor')['cursorId']!]),
          ),
        );
    await expectLater(() async {
      while (await cursor.moveNext()) {}
    }(), throwsA(isA<MongoServerException>()));
  });

  test('a cursor can be read only once', () async {
    MongoCursor<BsonDocument> cursor = rows.find(all, limit: 1);
    await cursor.toList();
    expect(() => cursor.listen(null), throwsStateError);
    await expectLater(cursor.toList(), throwsStateError);
  });

  test('close while the next rows are on their way', () async {
    MongoTestServer server = await MongoTestServer.start();
    for (bool asList in <bool>[true, false]) {
      // one connection: the last command waits for the one of the rows
      MongoClient other = MongoClient.open(
        server.url('maxPoolSize=1&appName=late$asList'),
      );
      await admin.runCommand(
        Doc(
          '{"configureFailPoint":"failCommand","mode":{"times":1},"data":'
          '{"failCommands":["getMore"],"appName":"late$asList",'
          '"blockConnection":true,"blockTimeMS":300}}',
        ),
      );
      MongoCursor<BsonDocument> cursor = other
          .database('cursors')
          .collection('rows')
          .find(all, batchSize: 2);
      Future<Object?> work = expectLater(
        asList ? cursor.toList() : cursor.drain<void>(),
        throwsA(isA<MongoException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(await open(), 1);
      other.close();
      await work;
      await noneIsOpen();
    }
  });

  test('close ends an open cursor, here and on the server', () async {
    MongoTestServer server = await MongoTestServer.start();
    MongoClient other = MongoClient.open(server.url('appName=other'));
    StreamIterator<BsonDocument> cursor = StreamIterator<BsonDocument>(
      other.database('cursors').collection('rows').find(all, batchSize: 2),
    );
    expect(await cursor.moveNext(), isTrue);
    other.close();
    await expectLater(() async {
      while (await cursor.moveNext()) {}
    }(), throwsA(isA<MongoException>()));
    await noneIsOpen();
  });
}
