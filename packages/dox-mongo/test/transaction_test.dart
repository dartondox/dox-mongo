import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_driver/src/engine/cluster.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:test/test.dart';

import 'models/author.dart';
import 'models/others.dart';
import 'models/post.dart';
import 'mongo_server.dart';
import 'workout.dart';

/// An error of the app.
final class Stop implements Exception {
  const Stop();
}

final Matcher throwsStop = throwsA(isA<Stop>());

Matcher throwsMongo(String text) => throwsA(
  isA<MongoException>().having(
    (MongoException e) => e.message,
    'message',
    contains(text),
  ),
);

Post titled(String title) => Post()..title = title;

/// How many there are for everybody: in the zone of the test, and so outside of
/// each transaction.
Future<int> outside(String title) =>
    Zone.root.run(Post().where(PostFields.title, title).count);

void main() {
  late String url;

  setUpAll(() async {
    url = await MongoTestServer.open('tx', isReplicaSet: true);
    Mongo.open(MongoConfig(url: url, name: 'other', database: 'tx2'));
  });
  setUp(() async {
    await Mongo.database().collection('posts').drop();
    await Mongo.database().collection('notes').drop();
    await Mongo.database().collection('hooked').drop();
    await Mongo.database('other').collection('posts').drop();
  });
  tearDownAll(Mongo.close);

  group('commit and abort', () {
    test('a commit', () async {
      Post post = titled('a');
      int seen = await Mongo.transaction(() async {
        await post.save();
        expect(await outside('a'), 0);
        post.views = 2;
        await post.save();
        return Post().where(PostFields.title, 'a').count();
      });
      expect(seen, 1);
      expect(await outside('a'), 1);
      expect(post.exists, isTrue);
      expect(post.isDirty(), isFalse);
      expect((await Post().find(post.id!))!.views, 2);
    });

    test('an error of the body aborts it, and comes out', () async {
      await expectLater(
        Mongo.transaction(() async {
          await titled('a').save();
          throw const Stop();
        }),
        throwsStop,
      );
      expect(await outside('a'), 0);
    });

    test('the options go to the driver', () async {
      await expectLater(
        Mongo.transaction(() async => Post().count(), readConcernLevel: 'bad'),
        throwsA(isA<MongoServerException>()),
      );
      await expectLater(
        Mongo.transaction(
          () async {},
          writeConcern: const WriteConcern(nodes: 0),
        ),
        throwsMongo('unacknowledged'),
      );
    });

    test('a query error that the body caught aborts it at once', () async {
      await Post().createIndexes();
      await (titled('same')..status = Status.live).save();
      int runs = 0;
      await expectLater(
        Mongo.transaction(() async {
          runs++;
          await titled('a').save();
          try {
            await (titled('same')..status = Status.live).save();
          } on MongoWriteException {
            // the app goes on
          }
        }),
        throwsA(
          isA<MongoWriteException>().having(
            (MongoWriteException e) => e.isDuplicateKey,
            'isDuplicateKey',
            isTrue,
          ),
        ),
      );
      expect(runs, 1);
      // and the app can make an error of its own of it
      await expectLater(
        Mongo.transaction(() async {
          try {
            await (titled('same')..status = Status.live).save();
          } on MongoWriteException {
            throw const Stop();
          }
        }),
        throwsStop,
      );
      expect(await outside('a'), 0);
    });
  });

  group('the body runs again', () {
    /// Runs [body] with a write conflict in its first run: another writer
    /// changes [hit] after the transaction started.
    Future<int> conflict(Post hit, Future<void> Function() body) async {
      int runs = 0;
      await Mongo.transaction(() async {
        runs++;
        await Post().count();
        if (runs == 1) {
          await Zone.root.run(
            () => Post().where(PostFields.id, hit.id!).update(<Change<Post>>[
              PostFields.rating.set(1),
            ]),
          );
        }
        await body();
        await Post().where(PostFields.id, hit.id!).update(<Change<Post>>[
          PostFields.views.increment(),
        ]);
      });
      return runs;
    }

    late Post hit;
    setUp(() async {
      hit = titled('hit')..views = 0;
      await hit.save();
    });

    test('a new model is inserted again', () async {
      Post post = titled('new');
      Hooked hooked = Hooked()..name = 'h';
      List<Post> many = <Post>[titled('m1'), titled('m2')];
      int runs = await conflict(hit, () async {
        expect(post.exists, isFalse);
        await post.save();
        post.views = 7;
        await post.save();
        await hooked.save();
        expect(many.first.exists, isFalse);
        await Post().insertMany(many);
      });
      expect(runs, 2);
      Post read = (await Post().find(post.id!))!;
      expect(read.views, 7);
      expect(read.createdAt, post.createdAt);
      expect(read.updatedAt, post.updatedAt);
      expect(post.isDirty(), isFalse);
      expect(await Hooked().count(), 1);
      expect(hooked.events.where((String e) => e == 'created'), hasLength(2));
      expect(await outside('m2'), 1);
      expect((await Post().find(hit.id!))!.views, 1);
    });

    test('a saved model sends its changes again', () async {
      Post post = titled('old')..views = 1;
      await post.save();
      Post gone = titled('gone');
      await gone.save();
      Note note = Note()..text = 'n';
      await note.save();
      int runs = await conflict(hit, () async {
        post.title = 'changed';
        expect(post.isDirty(), isTrue);
        await post.save();
        await post.update(<Change<Post>>[PostFields.views.increment()]);
        expect(gone.exists, isTrue);
        expect(await gone.delete(), 1);
        expect(note.trashed(), isFalse);
        expect(await note.delete(), 1);
      });
      expect(runs, 2);
      Post read = (await Post().find(post.id!))!;
      expect(read.title, 'changed');
      expect(read.views, 2);
      expect(post.views, 2);
      expect(await Post().find(gone.id!), isNull);
      expect(gone.exists, isFalse);
      expect(note.trashed(), isTrue);
      expect(await Note().onlyTrashed().count(), 1);
    });

    test('also when the app makes another error of the conflict', () async {
      int runs = 0;
      await Mongo.transaction(() async {
        runs++;
        await Post().count();
        if (runs == 1) {
          await Zone.root.run(
            () => Post().where(PostFields.id, hit.id!).update(<Change<Post>>[
              PostFields.rating.set(1),
            ]),
          );
        }
        try {
          hit.views = 5;
          await hit.save();
        } on MongoException {
          throw const Stop();
        }
      });
      expect(runs, 2);
    });
  });

  test('a conflict in a transaction of another connection', () async {
    Post hit = titled('hit')..views = 0;
    await hit.save();
    int outer = 0;
    int inner = 0;
    await Mongo.transaction(() async {
      outer++;
      await Post().count();
      if (outer == 1) {
        await Zone.root.run(
          () => Post().where(PostFields.title, 'hit').update(<Change<Post>>[
            PostFields.rating.set(1),
          ]),
        );
      }
      await Mongo.transaction(() async {
        inner++;
        Post other = titled('o')..withConnection('other');
        await other.save();
        await Post().where(PostFields.title, 'hit').update(<Change<Post>>[
          PostFields.views.increment(),
        ]);
      }, connection: 'other');
    }).timeout(const Duration(seconds: 10));
    // only the outer one can begin again with new data
    expect((outer, inner), (2, 2));
    expect((await Post().find(hit.id!))!.views, 1);
    expect(await Post().withConnection('other').count(), 1);
  });

  group('the models after an abort', () {
    Future<void> aborted(Future<void> Function() body) => expectLater(
      Mongo.transaction(() async {
        await body();
        throw const Stop();
      }),
      throwsStop,
    );

    test('a new one is new again, and can be saved', () async {
      Post post = titled('a')..tags = <String>['x'];
      await aborted(() async {
        await post.save();
        post.tags!.add('y');
        await post.save();
      });
      expect(post.exists, isFalse);
      expect(post.createdAt, isNull);
      expect(post.updatedAt, isNull);
      expect(post.tags, <String>['x', 'y']);
      await post.save();
      Post read = (await Post().find(post.id!))!;
      expect(read.tags, <String>['x', 'y']);
      expect(read.createdAt, isNotNull);
    });

    test('changes of the app stay and are dirty', () async {
      Post post = titled('a')
        ..views = 1
        ..author = const Author(name: 'Aye');
      await post.save();
      DateTime? saved = post.updatedAt;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await aborted(() async {
        post.title = 'b';
        await post.save();
        expect(post.updatedAt, isNot(saved));
        await post.update(<Change<Post>>[
          PostFields.views.increment(),
          PostFields.author.city.set('Yangon'),
        ]);
        expect(post.views, 2);
      });
      expect(post.exists, isTrue);
      expect(post.updatedAt, saved);
      // what the server gave is gone
      expect(post.views, 1);
      expect(post.author!.city, isNull);
      expect(post.title, 'b');
      expect(post.isDirty(), isTrue);
      await post.save();
      Post read = (await Post().find(post.id!))!;
      expect((read.title, read.views), ('b', 1));
      expect(read.updatedAt, isNot(saved));
    });

    test('a value that the app sets after update() stays', () async {
      Post post = titled('a')..views = 1;
      await post.save();
      await aborted(() async {
        await post.update(<Change<Post>>[PostFields.views.increment()]);
        post.views = 50;
      });
      expect(post.views, 50);
      await post.save();
      expect((await Post().find(post.id!))!.views, 50);
    });

    test('deleted, soft deleted and restored', () async {
      Post post = titled('a');
      await post.save();
      Note note = Note()..text = 'n';
      await note.save();
      Note old = Note()..text = 'o';
      await old.save();
      await old.delete();
      DateTime? deletedAt = old.deletedAt;
      await aborted(() async {
        await post.delete();
        expect(post.exists, isFalse);
        await note.delete();
        await old.restore();
        expect(old.trashed(), isFalse);
      });
      expect(post.exists, isTrue);
      expect(post.isDirty(), isFalse);
      expect(note.trashed(), isFalse);
      expect(note.isDirty(), isFalse);
      expect(old.deletedAt, deletedAt);
      expect(old.isDirty(), isFalse);
      post.views = 3;
      await post.save();
      expect((await Post().find(post.id!))!.views, 3);
      expect(await note.delete(), 1);
    });

    test('refresh() of a value that was never there', () async {
      Post post = titled('a')..views = 1;
      await post.save();
      await aborted(() async {
        await Post().where(PostFields.title, 'a').update(<Change<Post>>[
          PostFields.views.set(9),
        ]);
        await post.refresh();
        expect(post.views, 9);
      });
      expect(post.views, 1);
      expect(post.isDirty(), isFalse);
    });
  });

  group('each query is a part of it', () {
    test('no command goes out without the transaction', () async {
      Post post = titled('a')..views = 1;
      await post.save();
      Note note = Note()..text = 'n';
      await note.save();
      await Post().insertMany(<Post>[
        for (int i = 0; i < 5; i++) titled('row')..views = i,
      ]);
      List<String> sent = <String>[];
      Command.onSend = (Cluster _, Uint8List bytes) {
        String text = latin1.decode(bytes);
        // not those of the monitor, and of a cursor that ends early
        if (text.contains('hello\x00') || text.contains('killCursors\x00')) {
          return;
        }
        sent.add(text);
      };
      addTearDown(() => Command.onSend = null);
      Post rows() => Post()..where(PostFields.title, 'row');
      const BsonDocumentCodec codec = BsonDocumentCodec();
      List<(String, Future<Object?> Function())> all =
          <(String, Future<Object?> Function())>[
            ('get', () => rows().get()),
            ('getAs', () => Post().getAs(const PostTitleCodec())),
            ('cursor', () => rows().cursor(chunkSize: 2).toList()),
            ('cursor, left', () => rows().cursor(chunkSize: 2).first),
            ('getFirst', () => rows().getFirst()),
            ('firstOrFail', () => rows().firstOrFail()),
            ('find', () => Post().find(post.id!)),
            ('findByHex', () => Post().findByHex('${post.id}')),
            ('findOrFail', () => Post().findOrFail(post.id!)),
            ('paginate', () => rows().paginate(currentPage: 1, perPage: 2)),
            ('count', () => rows().count()),
            ('hasRows', () => rows().hasRows()),
            ('hasNoRows', () => rows().hasNoRows()),
            ('sum', () => rows().sum(PostFields.views)),
            ('avg', () => rows().avg(PostFields.views)),
            ('min', () => rows().min(PostFields.views)),
            ('max', () => rows().max(PostFields.views)),
            ('groupBy', () => Post().groupBy(PostFields.title).count()),
            ('aggregate', () => rows().aggregate(<BsonDocument>[], codec)),
            (
              'update',
              () => rows().update(<Change<Post>>[PostFields.views.set(2)]),
            ),
            (
              'upsert',
              () => Post().where(PostFields.title, 'up').update(<Change<Post>>[
                PostFields.views.set(2),
              ], upsert: true),
            ),
            ('insert', () => titled('new').save()),
            ('saveQuietly', () => titled('new').saveQuietly()),
            ('insertMany', () => Post().insertMany(<Post>[titled('many')])),
            ('save', () => (post..title = 'b').save()),
            ('refresh', () => post.refresh()),
            (
              'update of a model',
              () => post.update(<Change<Post>>[PostFields.views.increment()]),
            ),
            (
              'update with a condition',
              () => post.where(PostFields.title, 'b').update(<Change<Post>>[
                PostFields.views.increment(),
              ]),
            ),
            ('soft delete', () => note.delete()),
            ('restore', () => note.restore()),
            (
              'soft delete of a query',
              () => Note().where(NoteFields.text, 'n').delete(),
            ),
            (
              'restore of a query',
              () => Note().where(NoteFields.text, 'n').restore(),
            ),
            ('forceDelete', () => note.forceDelete()),
            ('delete', () => post.delete()),
            ('delete of a query', () => rows().delete()),
            (
              'hooks',
              () =>
                  (Hooked()
                        ..name = 'x'
                        ..hasNumber = true)
                      .save(),
            ),
            (
              'the driver',
              () => Mongo.database()
                  .collection('posts')
                  .countDocuments(BsonDocument(), session: Mongo.session()),
            ),
          ];
      await expectLater(
        Mongo.transaction(() async {
          for ((String, Future<Object?> Function()) one in all) {
            sent.clear();
            await one.$2();
            expect(sent, isNotEmpty, reason: one.$1);
            expect(
              sent,
              everyElement(contains('autocommit\x00')),
              reason: one.$1,
            );
          }
          throw const Stop();
        }),
        throwsStop,
      );
      Command.onSend = null;
      expect(await outside('row'), 5);
      expect(await outside('a'), 1);
      expect(await Post().count(), 6);
      expect(Mongo.session(), isNull);
    });

    test('a hook of a model', () async {
      await expectLater(
        Mongo.transaction(() async {
          await (Hooked()..name = 'a').save();
          // it sees the first one, which nobody else does
          Hooked second = Hooked()
            ..name = 'a'
            ..hasNumber = true;
          await second.save();
          expect(second.name, 'a-1');
          throw const Stop();
        }),
        throwsStop,
      );
      expect(await Hooked().count(), 0);
    });

    test('queries in the loop of a cursor with many batches', () async {
      await Post().insertMany(<Post>[
        for (int i = 0; i < 50; i++) titled('row')..views = i,
      ]);
      await Mongo.transaction(() async {
        await for (Post post
            in Post().where(PostFields.title, 'row').cursor(chunkSize: 7)) {
          post.views = post.views! + 100;
          await post.save();
        }
      });
      expect(await Post().min(PostFields.views), 100);
      expect(await Post().sum(PostFields.views), 50 * 100 + 50 * 49 ~/ 2);
    });

    test('not those of another connection', () async {
      await expectLater(
        Mongo.transaction(() async {
          await titled('a').save();
          Post other = titled('a')..withConnection('other');
          await other.save();
          expect(Mongo.session('other'), isNull);
          throw const Stop();
        }),
        throwsStop,
      );
      expect(await outside('a'), 0);
      expect(await Post().withConnection('other').count(), 1);

      // and a transaction there is another one
      await expectLater(
        Mongo.transaction(() async {
          await titled('b').save();
          await Mongo.transaction(() async {
            await titled('c').save();
            Post other = titled('c')..withConnection('other');
            await other.save();
          }, connection: 'other');
          throw const Stop();
        }),
        throwsStop,
      );
      expect(await Post().count(), 0);
      expect(await Post().withConnection('other').count(), 2);
    });
  });

  group('inside of another transaction', () {
    test('it is a part of the outer one', () async {
      Future<void> both({required bool fails}) => Mongo.transaction(() async {
        await titled('a').save();
        int seen = await Mongo.transaction(() async {
          await titled('a').save();
          return Post().count();
        });
        expect(seen, 2);
        if (fails) throw const Stop();
      });
      await expectLater(both(fails: true), throwsStop);
      expect(await outside('a'), 0);
      await both(fails: false);
      expect(await outside('a'), 2);
    });

    test('an error in it aborts all, also when it is caught', () async {
      Post post = titled('a');
      await expectLater(
        Mongo.transaction(() async {
          await post.save();
          try {
            await Mongo.transaction(() async {
              await titled('a').save();
              throw const Stop();
            });
          } on Stop {
            // the app goes on
          }
          await expectLater(Post().count(), throwsStop);
        }),
        throwsStop,
      );
      expect(await outside('a'), 0);
      expect(post.exists, isFalse);
    });
  });

  group('queries at the same time', () {
    test('give the right result, also the first ones', () async {
      for (int round = 0; round < 10; round++) {
        int runs = 0;
        List<int> counts = await Mongo.transaction(() async {
          runs++;
          await Future.wait(<Future<void>>[
            for (int i = 0; i < 10; i++) (titled('p$round')..views = i).save(),
          ]);
          Post query = Post()..where(PostFields.title, 'p$round');
          Future<int> all = query.count();
          // the first count waits for nobody, and the second for it
          Future<int> again = query.count();
          query.whereOp(PostFields.views, Op.gte, 5);
          return Future.wait(<Future<int>>[all, again, query.count()]);
        });
        expect(counts, <int>[10, 10, 5]);
        expect(runs, 1);
        expect(await outside('p$round'), 10);
      }
    });

    test('the app changes its list and its query while they wait', () async {
      Future<void> insert() {
        List<Post> batch = <Post>[];
        List<Future<void>> all = <Future<void>>[];
        for (int i = 0; i < 3; i++) {
          batch.addAll(<Post>[titled('batch'), titled('batch')]);
          all.add(Post().insertMany(batch));
          batch.clear();
        }
        return Future.wait(all);
      }

      await insert();
      expect(await outside('batch'), 6);
      await Mongo.transaction(insert);
      expect(await outside('batch'), 12);

      Post post = titled('a')..views = 1;
      await post.save();
      await Mongo.transaction(() async {
        Future<int> first = Post().count();
        QueryBuilder<Post> query = post.where(PostFields.views, 1);
        Future<int> changed = query.update(<Change<Post>>[
          PostFields.rating.set(2),
        ]);
        query.where(PostFields.title, 'nope');
        await first;
        expect(await changed, 1);
      });
    });

    test('the first error comes out, and nothing is written', () async {
      await Post().createIndexes();
      await expectLater(
        Mongo.transaction(
          () => Future.wait(<Future<void>>[
            for (int i = 0; i < 5; i++)
              (titled('same')..status = Status.live).save(),
          ]),
        ),
        throwsA(isA<MongoWriteException>()),
      );
      expect(await outside('same'), 0);
    });
  });

  group('a query without await', () {
    test('after the end it is an error', () async {
      Completer<void> isOver = Completer<void>();
      late Future<void> late;
      late Stream<Post> rows;
      await Mongo.transaction(() async {
        await titled('a').save();
        rows = Post().cursor();
        late = expectLater(
          isOver.future.then((_) => titled('late').save()),
          throwsMongo('has ended'),
        );
      });
      isOver.complete();
      await late;
      await expectLater(rows.toList(), throwsMongo('has ended'));
      expect(await outside('a'), 1);
      expect(await outside('late'), 0);
    });

    test('one that runs at the end aborts all', () async {
      Post post = titled('a');
      await expectLater(
        Mongo.transaction(() async {
          await titled('a').save();
          unawaited(post.saveQuietly());
        }),
        throwsMongo('still runs'),
      );
      expect(await outside('a'), 0);
      expect(post.exists, isFalse);
    });

    test('one of the first run does not join the second one', () async {
      Post hit = titled('hit');
      await hit.save();
      Completer<void> isSecond = Completer<void>();
      late Future<void> late;
      int runs = 0;
      await Mongo.transaction(() async {
        runs++;
        await Post().count();
        if (runs == 1) {
          late = expectLater(
            isSecond.future.then((_) => titled('late').save()),
            throwsMongo('has ended'),
          );
          await Zone.root.run(
            () => Post().where(PostFields.title, 'hit').update(<Change<Post>>[
              PostFields.views.set(1),
            ]),
          );
        } else {
          isSecond.complete();
          await late;
        }
        hit.views = 2;
        await hit.save();
      });
      expect(runs, 2);
      expect(await outside('late'), 0);
    });
  });

  test('indexes: only for a collection that has no documents yet', () async {
    await titled('a').save();
    await expectLater(
      Mongo.transaction(() => Post().createIndexes()),
      throwsMongo('in a multi-document transaction'),
    );
    await Mongo.database().collection('posts').drop();
    await Mongo.transaction(() => Post().createIndexes());
    expect(
      await Mongo.database().collection('posts').listIndexes(),
      hasLength(4),
    );
  });

  test('a server that is no replica set gives a clear error', () async {
    await MongoTestServer.open('alone');
    try {
      Post post = titled('a');
      await expectLater(
        Mongo.transaction(() => post.save()),
        throwsMongo('a transaction needs a replica set'),
      );
      expect(post.exists, isFalse);
      expect(await Post().count(), 0);
    } finally {
      await MongoTestServer.open('tx', isReplicaSet: true);
    }
  });

  test('many isolates, of one group and of others', () async {
    await (titled('all')..views = 0).save();
    String shared = '$url?maxPoolSize=4';
    List<String> results = await Future.wait(<Future<String>>[
      for (int i = 0; i < 3; i++) _spawn(shared, 'group$i'),
      for (int i = 0; i < 2; i++) _spawnUri(shared, 'other$i'),
    ]);
    expect(results, everyElement(Workout.good));
    Post all = await Post().where(PostFields.title, 'all').firstOrFail();
    expect(all.views, 5 * Workout.transactions);
    expect(await Post().count(), 5 * Workout.transactions + 1);
  });
}

Future<String> _spawn(String url, String name) =>
    Isolate.run(() => Workout.tryRun(url, name, inTransactions: true));

Future<String> _spawnUri(String url, String name) async {
  ReceivePort port = ReceivePort();
  await Isolate.spawnUri(
    File('test/workout.dart').absolute.uri,
    <String>[url, name, 'tx'],
    port.sendPort,
    onError: port.sendPort,
  );
  Object? answer = await port.first;
  return '$answer';
}
