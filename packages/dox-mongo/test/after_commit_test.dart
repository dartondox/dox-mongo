import 'dart:async';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:test/test.dart';

import 'models/post.dart';
import 'mongo_server.dart';

/// An error of the app.
final class Stop implements Exception {
  const Stop([this.name = '']);

  final String name;
}

final Matcher throwsStop = throwsA(isA<Stop>());

const MongoException again = MongoException(
  'again',
  labels: <String>[MongoException.transient, 'Other'],
);

Post titled(String title, {String? connection}) {
  Post post = Post()..title = title;
  if (connection != null) post.withConnection(connection);
  return post;
}

/// How many there are for everybody.
Future<int> outside(String title) =>
    Zone.root.run(Post().where(PostFields.title, title).count);

void main() {
  late List<String> log;

  /// Logs [name] after the commit of [connection].
  Future<void> logLater(String name, {String connection = Mongo.defaultName}) =>
      Mongo.afterCommit(() => log.add(name), connection: connection);

  setUpAll(() async {
    String url = await MongoTestServer.open('after', isReplicaSet: true);
    Mongo.open(MongoConfig(url: url, name: 'other', database: 'after2'));
  });
  setUp(() async {
    log = <String>[];
    await Mongo.database().collection('posts').drop();
    await Mongo.database('other').collection('posts').drop();
  });
  tearDownAll(Mongo.close);

  group('outside of a transaction', () {
    test('it runs at once, and its error comes out', () async {
      Future<void> done = logLater('a');
      expect(log, <String>['a']);
      await done;
      await expectLater(
        Mongo.afterCommit(() async => throw const Stop()),
        throwsStop,
      );
    });

    test('a connection that is not open is an error', () async {
      await expectLater(logLater('a', connection: 'nope'), throwsStateError);
      await expectLater(
        Mongo.transaction(() => logLater('a', connection: 'nope')),
        throwsStateError,
      );
      expect(log, isEmpty);
    });
  });

  group('in a transaction', () {
    test('they run in order after the commit, which waits for them', () async {
      int result = await Mongo.transaction(() async {
        await titled('a').save();
        await Mongo.afterCommit(() async {
          expect(await outside('a'), 1);
          await Future<void>.delayed(const Duration(milliseconds: 20));
          log.add('first');
        });
        await logLater('second');
        expect(log, isEmpty);
        return 7;
      });
      expect(result, 7);
      expect(log, <String>['first', 'second']);
    });

    test('one without queries', () async {
      await Mongo.transaction(() => logLater('a'));
      expect(log, <String>['a']);
    });

    test('an abort drops them', () async {
      await expectLater(
        Mongo.transaction(() async {
          await titled('a').save();
          await logLater('a');
          throw const Stop();
        }),
        throwsStop,
      );
      // also an abort by the body
      await expectLater(
        Mongo.transaction(() async {
          await titled('a').save();
          await logLater('b');
          await Mongo.session()!.abortTransaction();
        }),
        throwsA(isA<MongoException>()),
      );
      expect(await outside('a'), 0);
      expect(log, isEmpty);
    });

    test('a commit by the body', () async {
      await Mongo.transaction(() async {
        await titled('a').save();
        await logLater('a');
        await Mongo.session()!.commitTransaction();
      });
      expect(await outside('a'), 1);
      expect(log, <String>['a']);
    });

    test('a write conflict: only those of the last run, one time', () async {
      Post hit = titled('hit')..views = 0;
      await hit.save();
      int runs = 0;
      await Mongo.transaction(() async {
        int run = ++runs;
        await logLater('run $run');
        await Post().count();
        if (run == 1) {
          await Zone.root.run(
            () => Post().where(PostFields.id, hit.id!).update(<Change<Post>>[
              PostFields.rating.set(1),
            ]),
          );
        }
        await Post().where(PostFields.id, hit.id!).update(<Change<Post>>[
          PostFields.views.increment(),
        ]);
      });
      expect(runs, 2);
      expect(log, <String>['run 2']);
    });

    test('a callback is not in the transaction any more', () async {
      await Mongo.transaction(() async {
        await titled('a').save();
        await Mongo.afterCommit(() async {
          expect(Mongo.session(), isNull);
          await titled('b').save();
          expect(await outside('b'), 1);
          // and one in a callback runs at once
          await logLater('inner');
          expect(log, <String>['inner']);
          await expectLater(
            Mongo.transaction(() async {
              await titled('c').save();
              await logLater('dropped');
              throw const Stop();
            }),
            throwsStop,
          );
          await Mongo.transaction(() async {
            await titled('d').save();
            await logLater('new');
            expect(log, <String>['inner']);
          });
        });
        await logLater('last');
      });
      expect(log, <String>['inner', 'new', 'last']);
      expect(await outside('b'), 1);
      expect(await outside('c'), 0);
      expect(await outside('d'), 1);
    });

    test('an error comes after the commit, and the others still run', () async {
      Post post = titled('a');
      int runs = 0;
      await expectLater(
        Mongo.transaction(() async {
          runs++;
          await post.save();
          await Mongo.afterCommit(() => throw const Stop('first'));
          await Mongo.afterCommit(() async => throw const Stop('second'));
          await logLater('last');
        }),
        throwsA(isA<Stop>().having((Stop e) => e.name, 'name', 'first')),
      );
      expect(runs, 1);
      expect(log, <String>['last']);
      expect(await outside('a'), 1);
      expect(post.exists, isTrue);
      expect(post.createdAt, isNotNull);
      expect(post.isDirty(), isFalse);
    });
  });

  group('a transaction in another one', () {
    test('waits for the commit of the outer one', () async {
      await Mongo.transaction(() async {
        await logLater('outer 1');
        await Mongo.transaction(() async {
          await titled('a').save();
          await logLater('inner');
        });
        await logLater('outer 2');
        expect(log, isEmpty);
      });
      expect(log, <String>['outer 1', 'inner', 'outer 2']);
    });

    test('an abort of one of them drops all', () async {
      await expectLater(
        Mongo.transaction(() async {
          await Mongo.transaction(() => logLater('inner'));
          throw const Stop();
        }),
        throwsStop,
      );
      await expectLater(
        Mongo.transaction(() async {
          await logLater('outer');
          try {
            await Mongo.transaction(() async {
              await logLater('inner');
              throw const Stop();
            });
          } on Stop {
            // the app goes on
          }
          await logLater('after');
        }),
        throwsStop,
      );
      expect(log, isEmpty);
    });
  });

  group('another connection', () {
    test('does not hold the callback back', () async {
      await Mongo.transaction(() async {
        await logLater('at once', connection: 'other');
        expect(log, <String>['at once']);
        await Mongo.transaction(() async {
          await logLater('default');
          await logLater('other', connection: 'other');
          expect(log, <String>['at once']);
        }, connection: 'other');
        expect(log, <String>['at once', 'other']);
      });
      expect(log, <String>['at once', 'other', 'default']);
    });

    test('an error of a callback does not run the outer body again', () async {
      int runs = 0;
      await expectLater(
        Mongo.transaction(() async {
          if (++runs > 3) throw const Stop();
          await Mongo.transaction(() async {
            await titled('o', connection: 'other').save();
            await Mongo.afterCommit(() => throw again, connection: 'other');
          }, connection: 'other');
        }),
        throwsA(
          isA<MongoException>()
              .having((MongoException e) => e.message, 'message', 'again')
              .having((MongoException e) => e.labels, 'labels', <String>[
                'Other',
              ]),
        ),
      );
      expect(runs, 1);
      expect(await Post().withConnection('other').count(), 1);
    });
  });

  group('a call without await, after the end', () {
    test('runs at once after the commit, outside of it', () async {
      Completer<void> isOver = Completer<void>();
      late Future<void> late;
      await Mongo.transaction(() async {
        await titled('a').save();
        late = isOver.future.then(
          (_) => Mongo.afterCommit(() async {
            expect(Mongo.session(), isNull);
            await titled('late').save();
            log.add('late');
          }),
        );
      });
      isOver.complete();
      await late;
      expect(log, <String>['late']);
      expect(await outside('late'), 1);
    });

    test('is dropped after an abort, also by the run after it', () async {
      Completer<void> isSecond = Completer<void>();
      late Future<void> late;
      int runs = 0;
      await Mongo.transaction(() async {
        if (++runs == 1) {
          late = isSecond.future.then((_) => logLater('run 1'));
          throw again;
        }
        isSecond.complete();
        await late;
        await logLater('run 2');
      });
      expect(log, <String>['run 2']);
    });
  });
}
