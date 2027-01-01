import 'package:dox_core/dox_core.dart';
import 'package:dox_core/testing.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';
import 'package:test/test.dart';

import 'mongo_server.dart';

late String _url;

/// The setup of the README.
class MongoProvider extends DoxProvider {
  @override
  void setup() {
    Mongo.open(MongoConfig(url: _url));
    Dox().cache.extend(
      'mongo',
      MongoCacheDriverFactory(Dox().cache.config.encrypter),
    );
  }

  @override
  void shutdown() => Mongo.close();
}

class ApiRouter extends Router {
  @override
  List<dynamic> get middleware => <dynamic>[const SessionMiddleware()];

  @override
  void register() {
    Route.get('put', (DoxRequest req) {
      req.session.put('name', 'Aye');
      return 'ok';
    });
    Route.get('get', (DoxRequest req) => '${req.session.get('name')}');
    for (bool sliding in <bool>[false, true]) {
      Route.get('limited/$sliding', <dynamic>[
        RateLimit(
          max: 2,
          per: const Duration(hours: 1),
          store: 'mongo',
          sliding: sliding,
          name: 'limit_$sliding',
        ),
        (DoxRequest req) => 'ok',
      ]);
    }
  }
}

/// Sessions and rate limits of a Dox app.
void main() {
  late DoxTestClient client;

  setUpAll(() async {
    _url = await MongoTestServer.open('app');
    client = await DoxTestClient.start(
      AppConfig(
        appKey: '01234567890123456789012345678901',
        providers: <DoxProvider>[MongoProvider()],
        routers: <Router>[ApiRouter()],
        session: const SessionConfig(driver: 'cache', store: 'mongo'),
        cache: const CacheConfig(
          defaultStore: 'mongo',
          stores: <String, Map<String, dynamic>>{
            'mongo': <String, dynamic>{'driver': 'mongo', 'encrypt': true},
          },
        ),
      ),
    );
  });
  tearDownAll(() async {
    await client.close();
    Mongo.close();
  });

  Future<List<BsonDocument>> items() =>
      Mongo.database().collection('cache').find(BsonDocument()).toList();

  test('a session lives in MongoDB', () async {
    DoxTestClient browser = client.withSession();
    await browser.get('/put');
    TestResponse get = await browser.get('/get');
    expect(get.body, 'Aye');
    BsonDocument session = (await items()).single;
    expect(session.getString('value'), isNot(contains('Aye')));
    expect(session.getDateTime('expires_at').isAfter(DateTime.now()), isTrue);
    await Cache().flush();
    expect((await browser.get('/get')).body, 'null');
  });

  for (bool sliding in <bool>[false, true]) {
    test('a rate limit counts in MongoDB, sliding: $sliding', () async {
      List<int> statuses = <int>[
        for (int i = 0; i < 3; i++)
          (await client.get('/limited/$sliding')).status,
      ];
      expect(statuses, <int>[200, 200, 429]);
    });
  }
}
