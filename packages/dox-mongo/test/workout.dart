import 'dart:isolate';

import 'package:dox_mongo/dox_mongo.dart';

import 'models/author.dart';
import 'models/post.dart';

/// The models in a short form, for a test in many isolates. It is also an app,
/// which `Isolate.spawnUri` starts in an isolate group of its own.
Future<void> main(List<String> arguments, SendPort to) async => to.send(
  await Workout.tryRun(
    arguments[0],
    arguments[1],
    inTransactions: arguments.length > 2,
  ),
);

abstract final class Workout {
  /// What [tryRun] gives for a good run.
  static const String good = 'good';

  /// Opens the connection as each isolate of an app does. Gives an error as
  /// text.
  static Future<String> tryRun(
    String url,
    String name, {
    bool inTransactions = false,
  }) async {
    Mongo.open(MongoConfig(url: url));
    try {
      await (inTransactions ? _transactions(name) : _run(name));
      return good;
    } on Object catch (error, stack) {
      return '$error\n$stack';
    } finally {
      Mongo.close();
    }
  }

  static Future<void> _run(String name) async {
    QueryBuilder<Post> mine() => Post().where(PostFields.author.name, name);
    await Post().insertMany(<Post>[
      for (int i = 0; i < 300; i++)
        Post()
          ..title = '$name $i'
          ..views = i
          ..author = Author(name: name),
    ]);
    for (int round = 0; round < 3; round++) {
      List<Post> posts = await mine().orderBy(PostFields.views).get();
      _same(posts.length, 300);
      await Future.wait(<Future<void>>[
        for (Post post in posts.take(40)) _change(post),
      ]);
      _same(await mine().sum(PostFields.views), 300 * 299 ~/ 2);
      _same((await mine().paginate(currentPage: 2, perPage: 50)).total, 300);
    }
    _same(await mine().delete(), 300);
  }

  /// How many transactions each isolate does.
  static const int transactions = 20;

  /// Each one adds 1 to the same post, and makes one new post.
  static Future<void> _transactions(String name) async {
    for (int i = 0; i < transactions; i++) {
      Post made = Post()..title = '$name $i';
      await Mongo.transaction(() async {
        Post all = await Post().where(PostFields.title, 'all').firstOrFail();
        all.views = all.views! + 1;
        await made.save();
        await all.save();
      });
      _same(made.exists, true);
    }
  }

  static Future<void> _change(Post post) async {
    post.tags = <String>['${post.views}'];
    await post.save();
    Post read = await Post().findOrFail(post.id!);
    _same(read.tags!.single, '${post.views}');
    _same(read.title, post.title);
  }

  static void _same(Object? got, Object? wanted) {
    if (got != wanted) throw StateError('got $got, not $wanted');
  }
}
