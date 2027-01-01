@Tags(<String>['network'])
library;

import 'package:dox_mongo_driver/src/dns/dns_lookup.dart';
import 'package:dox_mongo_driver/src/dns/dns_message.dart';
import 'package:dox_mongo_driver/src/dns/srv_resolver.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';
import 'package:test/test.dart';

import '../specs.dart';

const String _balancer = 'no load balancers';
const String _suffix = 'no srvAllowedHostsSuffix';

/// Cases for features that the driver does not have.
const Map<String, String> _skipped = <String, String>{
  'loadBalanced-directConnection.json': _balancer,
  'loadBalanced-true-txt.json': _balancer,
  'load-balanced/srvMaxHosts-zero-txt.json': _balancer,
  'load-balanced/srvMaxHosts-zero.json': _balancer,
  'srvAllowedHostsSuffix-case-insensitive.json': _suffix,
  'srvAllowedHostsSuffix-period-only.json': _suffix,
  'srvAllowedHostsSuffix-psl-public-suffix-capitalized.json': _suffix,
  'srvAllowedHostsSuffix-psl-public-suffix.json': _suffix,
  'srvAllowedHostsSuffix-tld-only.json': _suffix,
  'srvAllowedHostsSuffix-trailing-dot.json': _suffix,
  'srvAllowedHostsSuffix-with_dot.json': _suffix,
  'srvAllowedHostsSuffix-without_dot_pass.json': _suffix,
};

Future<void> _run(Map<String, Object?> spec) async {
  Future<MongoSettings> resolve() async => await const SrvResolver().resolve(
    MongoSettings.fromUrl(spec['uri']! as String),
  );
  if (spec['error'] == true) {
    await expectLater(resolve(), throwsA(isA<MongoException>()));
    return;
  }
  MongoSettings settings = await resolve();
  List<String> hosts = <String>[for (Object host in settings.hosts) '$host'];
  if (spec['seeds'] case List<Object?> seeds) {
    expect(hosts, unorderedEquals(seeds));
  }
  if (spec['numSeeds'] case int count) expect(hosts, hasLength(count));
  Map<String, Object?> options = <String, Object?>{
    ...?spec['options'] as Map<String, Object?>?,
    ...?spec['parsed_options'] as Map<String, Object?>?,
  };
  options.forEach((String name, Object? value) {
    expect(
      switch (name) {
        'ssl' => settings.tls,
        'replicaSet' => settings.replicaSet,
        'authSource' => settings.authSource,
        'loadBalanced' => settings.loadBalanced,
        'directConnection' => settings.directConnection,
        'srvMaxHosts' => settings.srvMaxHosts,
        'srvServiceName' => settings.srvService,
        'user' => settings.user,
        'password' => settings.password,
        'db' || 'defaultDatabase' || 'auth_database' => settings.database,
        _ => throw StateError('the test does not know the option $name'),
      },
      value,
      reason: name,
    );
  });
}

void main() {
  for (String folder in <String>['replica-set', 'sharded', 'load-balanced']) {
    Specs.read('initial-dns-seedlist-discovery/tests/$folder')
        .forEach((String file, Map<String, Object?> spec) {
          test(
            '$folder/$file',
            () => _run(spec),
            skip: _skipped[file] ?? _skipped['$folder/$file'],
          );
        });
  }

  const OsDnsLookup lookup = OsDnsLookup(Duration(seconds: 30));

  test('many lookups at the same time', () async {
    List<List<SrvRecord>> all = await Future.wait(<Future<List<SrvRecord>>>[
      for (int i = 0; i < 8; i++)
        lookup.srv('_mongodb._tcp.test1.test.build.10gen.cc'),
    ]);
    for (List<SrvRecord> records in all) {
      expect(records, hasLength(2));
    }
  });

  test('a name that is not there has no records', () async {
    // The second time it is in the cache of the system. Windows then gave a
    // timeout.
    for (String name in <String>['test4', 'nope-1', 'nope-1']) {
      expect(
        await lookup.srv('_mongodb._tcp.$name.test.build.10gen.cc'),
        isEmpty,
      );
    }
    // the name has other records
    for (int i = 0; i < 2; i++) {
      expect(await lookup.txt('test1.test.build.10gen.cc'), isEmpty);
    }
  });

  test('the time limit', () async {
    await expectLater(
      const OsDnsLookup(Duration.zero).srv('test1.test.build.10gen.cc'),
      throwsA(
        isA<MongoException>().having(
          (MongoException e) => e.message,
          'message',
          contains('took longer than'),
        ),
      ),
    );
  });
}
