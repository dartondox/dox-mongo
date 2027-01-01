import 'dart:convert';

import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';
import 'package:test/test.dart';

import '../specs.dart';

const String _mechanism = 'only SCRAM-SHA-256';
const String _balancer = 'no load balancers';
const String _option = 'an option that the driver does not have';

/// Cases for features that the driver does not have, and why. The name of the
/// file, then the description.
const Map<String, Map<String, String>> _skipped = <String, Map<String, String>>{
  'valid-auth.json': <String, String>{
    'Subdelimiters in user/pass don\'t need escaping (PLAIN)': _mechanism,
    'Escaped username (MONGODB-X509)': _mechanism,
    'Escaped username (GSSAPI)': _mechanism,
  },
  'valid-options.json': <String, String>{
    'Option names are normalized to lowercase': _mechanism,
    'Colon in a key value pair': _mechanism,
  },
  'valid-warnings.json': <String, String>{
    'Comma in a key value pair causes a warning': _mechanism,
  },
  'auth-options.json': <String, String>{
    'Valid auth options are parsed correctly (GSSAPI)': _mechanism,
    'Valid auth options are parsed correctly (SCRAM-SHA-1)': _mechanism,
  },
  'client-backpressure-options.json': <String, String>{
    'maxAdaptiveRetries is parsed correctly': _option,
    'maxAdaptiveRetries=0 is parsed correctly': _option,
    'enableOverloadRetargeting is parsed correctly': _option,
    'enableOverloadRetargeting=false is parsed correctly': _option,
  },
  'compression-options.json': <String, String>{
    'Valid compression options are parsed correctly': _option,
    'Multiple compressors are parsed correctly': _option,
  },
  'connection-options.json': <String, String>{
    // socketTimeoutMS and timeoutMS
    'Valid connection and timeout options are parsed correctly': _option,
    'loadBalanced=true': _balancer,
    'loadBalanced=true with directConnection=false': _balancer,
    'timeoutMS=0': _option,
  },
  'connection-pool-options.json': <String, String>{
    // minPoolSize and maxConnecting
    'Valid connection pool options are parsed correctly': _option,
    'minPoolSize=0 does not error': _option,
  },
  'proxy-options.json': <String, String>{
    'proxyPort without proxyHost': _option,
    'proxyUsername without proxyHost': _option,
    'proxyPassword without proxyHost': _option,
    'all other proxy options without proxyHost': _option,
    'proxyUsername without proxyPassword': _option,
    'proxyPassword without proxyUsername': _option,
    'multiple proxyHost parameters': _option,
    'multiple proxyPort parameters': _option,
    'multiple proxyUsername parameters': _option,
    'multiple proxyPassword parameters': _option,
    'only host present': _option,
    'host and default port present': _option,
    'host and non-default port present': _option,
    'replicaset, host and non-default port present': _option,
    'all options present': _option,
  },
  'sdam-options.json': <String, String>{
    'serverMonitoringMode=auto': _option,
    'serverMonitoringMode=stream': _option,
    'serverMonitoringMode=poll': _option,
  },
  'single-threaded-options.json': <String, String>{
    'Valid options specific to single-threaded drivers are parsed correctly':
        _option,
  },
  'srv-options.json': <String, String>{
    'SRV URI with srvMaxHosts=0 and loadBalanced=true': _balancer,
  },
  'tls-options.json': <String, String>{
    // tlsCertificateKeyFile
    'Valid required tls options are parsed correctly': _option,
    'Valid tlsCertificateKeyFilePassword is parsed correctly': _option,
    'tlsDisableCertificateRevocationCheck can be set to true': _option,
    'tlsDisableCertificateRevocationCheck can be set to false': _option,
    'tlsDisableOCSPEndpointCheck can be set to true': _option,
    'tlsDisableOCSPEndpointCheck can be set to false': _option,
  },
  'write-concern.json': <String, String>{
    'wtimeoutMS as an invalid number':
        'the spec uri-options wants a warning for the same case',
  },
};

/// The value of an option, as the JSON of the specs has it.
Object? _value(MongoSettings settings, String name) => switch (name
    .toLowerCase()) {
  'appname' => settings.appName,
  'authsource' => settings.authSource,
  'connecttimeoutms' => settings.connectTimeout.inMilliseconds,
  'directconnection' => settings.directConnection,
  'heartbeatfrequencyms' => settings.heartbeatFrequency.inMilliseconds,
  'journal' => settings.writeConcern.journal,
  'loadbalanced' => settings.loadBalanced,
  'localthresholdms' => settings.localThreshold.inMilliseconds,
  'maxidletimems' => settings.maxIdleTime.inMilliseconds,
  'maxpoolsize' => settings.maxPoolSize,
  'maxstalenessseconds' => settings.readPreference.maxStaleness?.inSeconds,
  'readconcernlevel' || 'level' => settings.readConcernLevel,
  'readpreference' => settings.readPreference.mode.name,
  'readpreferencetags' => <Map<String, String>>[
    for (List<ReadTag> tags in settings.readPreference.tagSets)
      <String, String>{for (ReadTag tag in tags) tag.name: tag.value},
  ],
  'replicaset' => settings.replicaSet,
  'retrywrites' => settings.retryWrites,
  'serverselectiontimeoutms' => settings.serverSelectionTimeout.inMilliseconds,
  'srvmaxhosts' => settings.srvMaxHosts,
  'srvservicename' => settings.srvService,
  'tls' => settings.tls,
  'tlsallowinvalidcertificates' => settings.tlsAllowInvalidCertificates,
  'tlsallowinvalidhostnames' => settings.tlsAllowInvalidHostnames,
  'tlsinsecure' =>
    settings.tlsAllowInvalidCertificates && settings.tlsAllowInvalidHostnames,
  'w' => settings.writeConcern.nodes ?? settings.writeConcern.tag,
  'wtimeoutms' => settings.writeConcern.timeout?.inMilliseconds,
  _ => throw StateError('the test does not know the option $name'),
};

void _run(Map<String, Object?> spec) {
  String uri = spec['uri']! as String;
  if (spec['valid'] == false) {
    expect(() => MongoSettings.fromUrl(uri), throwsA(isA<MongoException>()));
    return;
  }
  MongoSettings settings = MongoSettings.fromUrl(uri);
  expect(settings.warnings, spec['warning'] == true ? isNotEmpty : isEmpty);

  List<Object?>? hosts = spec['hosts'] as List<Object?>?;
  if (hosts != null) {
    expect(settings.hosts, hasLength(hosts.length));
    for (int i = 0; i < hosts.length; i++) {
      Map<String, Object?> host = hosts[i]! as Map<String, Object?>;
      MongoHost found = settings.hosts[i];
      expect(found.host, host['host']);
      expect(found.isSocket, host['type'] == 'unix');
      if (host['port'] != null) expect(found.port, host['port']);
    }
  }
  Map<String, Object?>? auth = spec['auth'] as Map<String, Object?>?;
  if (auth != null) {
    expect(settings.user, auth['username']);
    expect(settings.password, auth['password']);
    expect(settings.database, auth['db']);
  }
  for (String part in <String>['options', 'readConcern', 'writeConcern']) {
    Map<String, Object?>? options = spec[part] as Map<String, Object?>?;
    options?.forEach((String name, Object? value) {
      expect(_value(settings, name), value, reason: name);
    });
  }
  // the way to another isolate group loses nothing
  expect(MongoSettings.fromKey(settings.key).key, settings.key);
}

void main() {
  for (String folder in <String>[
    'connection-string/tests',
    'uri-options/tests',
    'read-write-concern/tests/connection-string',
  ]) {
    group(folder, () {
      Specs.read(folder).forEach((String file, Map<String, Object?> content) {
        if (file == 'credential-disclosure.json') return;
        Map<String, String> skipped = <String, String>{...?_skipped[file]};
        for (Object? item in content['tests']! as List<Object?>) {
          Map<String, Object?> spec = item! as Map<String, Object?>;
          String name = spec['description']! as String;
          String? why = skipped.remove(name);
          test('$file: $name', () => _run(spec), skip: why);
        }
        test('$file: no old name in the skipped ones', () {
          expect(skipped, isEmpty);
        });
      });
    });
  }

  group('credential disclosure', () {
    Map<String, Object?> file = Specs.read(
      'connection-string/tests',
    )['credential-disclosure.json']!;
    for (Object? item in file['tests']! as List<Object?>) {
      Map<String, Object?> spec = item! as Map<String, Object?>;
      test(spec['description'], () {
        String shown;
        try {
          MongoSettings settings = MongoSettings.fromUrl(
            spec['uri']! as String,
          );
          shown = settings.warnings.join('\n');
        } on MongoException catch (e) {
          shown = '$e';
        }
        expect(shown.toLowerCase(), isNot(contains('sentinel')));
        expect(shown, isNot(contains('%53%45%4E')));
      });
    }
  });

  test('the auth spec: SCRAM-SHA-256 and no mechanism', () {
    Map<String, Object?> file = Specs.read(
      'auth/tests/legacy',
    )['connection-string.json']!;
    int count = 0;
    for (Object? item in file['tests']! as List<Object?>) {
      Map<String, Object?> spec = item! as Map<String, Object?>;
      String uri = spec['uri']! as String;
      if (uri.contains('authMechanism=') && !uri.contains('SCRAM-SHA-256')) {
        expect(
          () => MongoSettings.fromUrl(uri),
          throwsA(isA<MongoException>()),
        );
        continue;
      }
      count++;
      if (spec['valid'] == false) {
        expect(
          () => MongoSettings.fromUrl(uri),
          throwsA(isA<MongoException>()),
          reason: '${spec['description']}',
        );
        continue;
      }
      MongoSettings settings = MongoSettings.fromUrl(uri);
      Map<String, Object?>? login = spec['credential'] as Map<String, Object?>?;
      expect(settings.credential?.user, login?['username'], reason: uri);
      expect(settings.credential?.password, login?['password']);
      expect(settings.credential?.source, login?['source'], reason: uri);
    }
    expect(count, greaterThan(10), reason: jsonEncode(count));
  });
}
