import 'package:dox_mongo_driver/src/dns/dns_message.dart';
import 'package:dox_mongo_driver/src/dns/srv_resolver.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';
import 'package:test/test.dart';

import '../specs.dart';
import 'fake_lookup.dart';

Future<MongoSettings> _resolve(
  String url,
  List<String> targets, {
  List<String> texts = const <String>[],
}) {
  List<SrvRecord> records = <SrvRecord>[
    for (String target in targets) SrvRecord(target, 27017),
  ];
  return SrvResolver(FakeLookup(records, texts: texts))
      .resolve(MongoSettings.fromUrl(url));
}

Matcher _fails(String text) => throwsA(
  isA<MongoException>().having(
    (MongoException e) => e.message,
    'message',
    contains(text),
  ),
);

void main() {
  const String url = 'mongodb+srv://u:p@db.example.com/shop';

  group('the spec', () {
    Specs.read('initial-dns-seedlist-discovery/tests/stub')
        .forEach((String file, Map<String, Object?> spec) {
          test(file, () async {
            List<SrvRecord> records = <SrvRecord>[
              for (Object? record in spec['srvRecords']! as List<Object?>)
                SrvRecord(
                  (record! as Map<String, Object?>)['target']! as String,
                  (record as Map<String, Object?>)['port']! as int,
                ),
            ];
            Future<MongoSettings> result = SrvResolver(FakeLookup(records))
                .resolve(MongoSettings.fromUrl(spec['uri']! as String));
            if (spec['error'] == true) {
              await expectLater(result, _fails('DNS gave'));
            } else {
              expect(
                (await result).hosts.join(','),
                <Object?>[...spec['seeds']! as List<Object?>].join(','),
              );
            }
          });
        });

    // the prose tests 1 to 4
    const List<(String, String, bool)> cases = <(String, String, bool)>[
      ('localhost', 'a.localhost', true),
      ('mongo.local', 'a.mongo.local', true),
      ('localhost', 'localhost.mongodb', false),
      ('mongo.local', 'test_1.evil.local', false),
      ('blogs.mongodb.com', 'blogs.evil.com', false),
      ('localhost', 'localhost', false),
      ('mongo.local', 'mongo.local', false),
      ('localhost', 'test_1.cluster_1localhost', false),
      ('mongo.local', 'test_1.my_hostmongo.local', false),
      ('blogs.mongodb.com', 'cluster.testmongodb.com', false),
      ('blogs.mongodb.com', 'mongodb.com', false),
      ('blogs.mongodb.com', 'CLUSTER.MONGODB.COM.', true),
      // the domain of the connection string has the same form
      ('a.BÜCHER.example.', 'b.xn--bcher-kva.example', true),
    ];
    for (var (String name, String target, bool isGood) in cases) {
      test('$name gives $target', () async {
        Future<MongoSettings> result = _resolve('mongodb+srv://$name', <String>[
          target,
        ]);
        if (isGood) {
          expect((await result).hosts, hasLength(1));
        } else {
          await expectLater(result, _fails('it must end with'));
        }
      });
    }
  });

  test('the names of the questions', () async {
    FakeLookup lookup = FakeLookup(const <SrvRecord>[SrvRecord('a.b.c', 1)]);
    await SrvResolver(
      lookup,
    ).resolve(MongoSettings.fromUrl('mongodb+srv://X.B.C/?srvServiceName=own'));
    expect(lookup.asked, unorderedEquals(<String>['x.b.c', '_own._tcp.x.b.c']));
  });

  test('a connection string with hosts asks nothing', () async {
    FakeLookup lookup = FakeLookup(const <SrvRecord>[]);
    MongoSettings settings = MongoSettings.fromUrl('mongodb://a');
    expect(await SrvResolver(lookup).resolve(settings), same(settings));
    expect(lookup.asked, isEmpty);
  });

  test('the other settings stay', () async {
    MongoSettings before = MongoSettings.fromUrl(
      '$url?maxPoolSize=3&w=2&readPreference=nearest&appName=x&foo=1',
    );
    expect(before.needsLookup, isTrue);
    MongoSettings after = await SrvResolver(
      FakeLookup(const <SrvRecord>[SrvRecord('a.example.com', 5)]),
    ).resolve(before);
    expect(after.needsLookup, isFalse);
    expect(after.key, before.key.replaceFirst('[]', '["a.example.com",5]'));
    expect(after.warnings, before.warnings);
    expect(after.tls, isTrue);
  });

  test('TXT: the options, and the connection string wins', () async {
    const List<String> hosts = <String>['a.example.com'];
    const List<String> texts = <String>['authSource=dns&REPLICASET=r'];
    MongoSettings found = await _resolve(url, hosts, texts: texts);
    expect(found.credential!.source, 'dns');
    expect(found.replicaSet, 'r');
    found = await _resolve(
      '$url?authSource=own&replicaSet=o',
      hosts,
      texts: texts,
    );
    expect(found.credential!.source, 'own');
    expect(found.replicaSet, 'o');
    // what the connection string says hides the one that we do not support
    await _resolve(
      '$url?loadBalanced=false',
      hosts,
      texts: <String>['loadBalanced=true'],
    );
  });

  const Map<String, String> badTexts = <String, String>{
    'ssl=false': 'only authSource',
    'tls=false': 'only authSource',
    'replicaSet=r&tlsInsecure=true': 'only authSource',
    'foo=bar': 'only authSource',
    'v=spf1 -all': 'only authSource',
    'authSource': 'has no "="',
    'authSource=': 'empty',
    'authSource=%': 'percent-encoded',
    'loadBalanced=true': 'not supported',
  };
  badTexts.forEach((String text, String error) {
    test('bad TXT: $text', () async {
      await expectLater(
        _resolve(url, <String>['a.example.com'], texts: <String>[text]),
        _fails(error),
      );
    });
  });

  test('two TXT records, or a TXT lookup that fails', () async {
    await expectLater(
      _resolve(
        url,
        <String>['a.example.com'],
        texts: <String>['replicaSet=a', 'authSource=b'],
      ),
      _fails('more than one TXT'),
    );
    await expectLater(
      SrvResolver(
        FakeLookup(const <SrvRecord>[
          SrvRecord('a.example.com', 1),
        ], broken: true),
      ).resolve(MongoSettings.fromUrl(url)),
      _fails('TXT is broken'),
    );
  });

  test('no hosts, and a bad port', () async {
    await expectLater(
      _resolve(url, <String>[]),
      _fails('no SRV records for _mongodb._tcp.db.example.com'),
    );
    await expectLater(
      SrvResolver(FakeLookup(const <SrvRecord>[SrvRecord('a.example.com', 0)]))
          .resolve(MongoSettings.fromUrl(url)),
      _fails('not valid'),
    );
  });

  test('srvMaxHosts takes random hosts', () async {
    List<String> hosts = <String>[
      for (int i = 0; i < 20; i++) 'h$i.example.com',
    ];
    Set<String> seen = <String>{};
    for (int i = 0; i < 10; i++) {
      MongoSettings found = await _resolve('$url?srvMaxHosts=3', hosts);
      expect(found.hosts.toSet(), hasLength(3));
      seen.add(found.hosts.join(','));
    }
    expect(seen.length, greaterThan(1));
    expect((await _resolve('$url?srvMaxHosts=20', hosts)).hosts, hasLength(20));
    await expectLater(
      _resolve('$url?srvMaxHosts=1', hosts, texts: <String>['replicaSet=r']),
      _fails('srvMaxHosts'),
    );
  });
}
