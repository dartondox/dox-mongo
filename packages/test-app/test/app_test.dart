@Timeout(Duration(minutes: 2))
library;

import 'dart:async';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:test/test.dart';

import '../../dox-mongo/test/mongo_server.dart';
import 'app.dart';

/// The whole app in a process of its own, with 4 isolates.
void main() {
  late String url;

  setUpAll(() async => url = await MongoTestServer.open('app'));
  tearDownAll(Mongo.close);

  for (Map<String, String> mode in <Map<String, String>>[
    <String, String>{},
    <String, String>{'APP_ISOLATE_GROUPS': 'true'},
    // jsonEncode() of the SDK, with toJson()
    <String, String>{'APP_SDK_JSON': 'true'},
  ]) {
    test('a DTO in, a model out $mode', () async {
      await Mongo.database().collection('posts').drop();
      App app = await App.start(<String, String>{'MONGO_URL': url, ...mode});
      try {
        await _use(app);
      } finally {
        // the providers shut down: an open pool would keep the process alive
        expect(await app.stop(), 0);
      }
    });
  }
}

Future<void> _use(App app) async {
  (int, Object?) made = await app.send('POST', '/posts', <String, String>{
    'title': 'Hello',
    'author': 'Aye',
  });
  expect(made.$1, 200);
  Map<Object?, Object?> post = made.$2! as Map<Object?, Object?>;
  expect(post.keys, <String>[
    'id',
    'title',
    'views',
    'author',
    'tags',
    'created_at',
    'updated_at',
  ]);
  expect(post['author'], <String, Object?>{'name': 'Aye', 'city': null});
  expect(post['tags'], <String>['new']);
  expect(post['views'], isNull);
  expect(DateTime.parse('${post['created_at']}').isUtc, isTrue);

  expect((await app.send('GET', '/posts/${post['id']}')).$2, post);
  // the secret is hidden
  expect((await app.send('GET', '/titles')).$2, <Map<String, String>>[
    <String, String>{'title': 'Hello'},
  ]);
  expect((await app.send('GET', '/posts/${ObjectId()}')).$1, 404);
  expect((await app.send('GET', '/posts/nothing')).$1, 404);
  expect(
    (await app.send('POST', '/posts', <String, String>{'title': 'x'})).$1,
    422,
  );

  await Future.wait(<Future<void>>[
    for (int i = 0; i < 20; i++)
      app.send('POST', '/posts', <String, String>{'title': 'More $i'}),
  ]);
  (int, Object?) page = await app.send('GET', '/posts?page=1');
  Map<Object?, Object?> json = page.$2! as Map<Object?, Object?>;
  expect(json['total'], 21);
  expect(json['last_page'], 11);
  expect((json['data']! as List<Object?>).first, post);
}
