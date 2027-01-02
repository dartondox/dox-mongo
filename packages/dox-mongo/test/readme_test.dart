import 'dart:async';
import 'dart:io';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';
import 'readme/post.dart';

/// Runs the examples of the README files.
void main() {
  setUpAll(() => MongoTestServer.open('readme', isReplicaSet: true));
  tearDownAll(Mongo.close);

  test('the examples of the README run', () async {
    await Post().createIndexes();
    await Session().createIndexes();

    Post post = Post()
      ..title = 'Hello'
      ..author = const Author(name: 'Aye', city: 'Yangon');
    await post.save();

    post.views = 101;
    await post.save(); // sends only views and updated_at

    Post? one = await Post().find(post.id!);
    expect(one?.author?.city, 'Yangon');
    expect(one?.views, 101);

    List<Post> posts = await Post()
        .where(PostFields.title, 'Hello')
        .whereOp(PostFields.views, Op.gt, 100)
        .where(PostFields.author.city, 'Yangon') // the path "author.city"
        .orderBy(PostFields.createdAt, 'desc')
        .get();
    expect(posts.single.id, post.id);

    String? title = post.title;
    Post query = Post();
    if (title != null) query.where(PostFields.title, title);
    List<Post> found = await query.get();
    expect(found.single.id, post.id);

    List<Post> either = await Post().whereNotNull(PostFields.author).whereGroup(
      (WhereGroup<Post> group) {
        group
            .where(PostFields.title, 'Hello')
            .orWhereContains(PostFields.tags, 'dart');
      },
    ).get();
    expect(either, hasLength(1));

    Post? first = await Post().where(PostFields.title, 'Hello').getFirst();
    expect(first?.id, post.id);

    Pagination<Post> page = await Post().paginate(currentPage: 1, perPage: 10);
    expect(page.total, 1);

    await for (Post post in Post().cursor()) {
      print(post.title);
    }

    List<PostTitle> titles = await Post().getAs(const PostTitleCodec());
    expect(titles.single.views, 101);

    int? views = await Post().sum(PostFields.views);
    List<Group<String, int>> cities = await Post()
        .groupBy(PostFields.author.city)
        .count();
    expect(views, 101);
    expect((cities.single.key, cities.single.value), ('Yangon', 1));

    List<BsonDocument> random = await Post()
        .where(PostFields.author.city, 'Yangon')
        .aggregate(<BsonDocument>[
          BsonDocument()
            ..setDocument(r'$sample', BsonDocument()..setInt('size', 1)),
        ], const BsonDocumentCodec());
    expect(random.single.getString('title'), 'Hello');

    int liked = await Post().where(PostFields.title, 'Hello').update(
      <Change<Post>>[
        PostFields.views.increment(),
        PostFields.tags.push('dart'),
        PostFields.categoryId.unset(),
      ],
    );
    expect(liked, 1);

    int changed = await Post().where(PostFields.title, 'Hello').update(
      <Change<Post>>[PostFields.views.set(0)],
    );
    expect(changed, 1);

    Note note = Note()..text = 'Hello';
    await note.save();

    await note.delete(); // sets deleted_at
    List<Note> deleted = await Note().onlyTrashed().get();
    await note.restore();
    expect(deleted.single.id, note.id);
    expect(await Note().count(), 1);

    int filled = await Post().whereNull(PostFields.views).update(<Change<Post>>[
      PostFields.views.set(0),
    ]);
    expect(filled, 0);

    int taken = await post.where(PostFields.views, 0).update(<Change<Post>>[
      PostFields.views.set(1),
    ]);
    expect(taken, 1);

    await Mongo.transaction(() async {
      Post current = await Post().findOrFail(post.id!);
      current.views = current.views! + 10;
      await current.save();
      await (Note()..text = 'Hello got 10 views').save();
    });
    expect((await Post().find(post.id!))?.views, 11);
    expect(await Note().count(), 2);

    List<String?> sent = <String?>[];
    void sendEmail(Note note) => sent.add(note.text);
    await Mongo.transaction(() async {
      Note note = Note()..text = 'Hello is popular';
      await note.save();
      await Mongo.afterCommit(() => sendEmail(note));
    });
    expect(sent, <String>['Hello is popular']);

    await post.delete();
    await Post().where(PostFields.title, 'Hello').delete();
    expect(await Post().count(), 0);
  });

  test('the change stream of the README', () async {
    List<String> printed = <String>[];
    Future<void> loop = runZoned(
      () async {
        await for (MongoChange<Post> change in Post().watch()) {
          print('${change.operationType.name} ${change.id}');
          print(change.fullDocument?.title);
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (Zone _, ZoneDelegate _, Zone _, String line) =>
            printed.add(line),
      ),
    );
    Stopwatch time = Stopwatch()..start();
    while (printed.isEmpty && time.elapsed.inSeconds < 10) {
      await (Post()..title = 'Watched').save();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(printed.first, startsWith('insert '));
    expect(printed[1], 'Watched');
    Mongo.close();
    await loop;
  });

  test('each Dart block of the README files is code that compiles', () {
    String code = <String>[
      'test/readme/post.dart',
      'test/readme_test.dart',
      '../test-app/lib/config/mongo.dart',
      '../test-app/lib/providers/mongo_provider.dart',
      '../test-app/lib/routes/api.dart',
      '../test-app/lib/app/post.controller.dart',
    ].map(_code).join('\n');
    for (String readme in <String>[
      'README.md',
      '../dox-mongo-builder/README.md',
    ]) {
      Iterable<RegExpMatch> blocks = RegExp(
        r'```dart\n(.*?)```',
        dotAll: true,
      ).allMatches(File(readme).readAsStringSync());
      expect(blocks, isNotEmpty);
      for (RegExpMatch block in blocks) {
        // some code can be left out at an empty line
        for (String part in block[1]!.split(RegExp(r'\n\s*\n'))) {
          // compile_error_test.dart has this one
          if (part.contains('// compile error')) continue;
          expect(code, contains(_plain(part)), reason: '$readme\n$part');
        }
      }
    }
  });
}

String _code(String path) => _plain(File(path).readAsStringSync());

/// The formatter breaks the lines of a README in another way, and adds commas.
String _plain(String code) => code.replaceAll(RegExp(r'[\s,]'), '');
