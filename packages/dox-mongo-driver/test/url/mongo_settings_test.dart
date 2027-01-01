import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';
import 'package:test/test.dart';

MongoSettings _read(String url) => MongoSettings.fromUrl(url);

String _error(String url) {
  try {
    _read(url);
  } on MongoException catch (e) {
    return e.message;
  }
  fail('no error');
}

void main() {
  test('the defaults', () {
    MongoSettings settings = _read('mongodb://localhost');
    expect(settings.hosts, const <MongoHost>[MongoHost('localhost')]);
    expect(settings.tls, isFalse);
    expect(settings.maxPoolSize, 100);
    expect(settings.maxIdleTime, Duration.zero);
    expect(settings.connectTimeout, const Duration(seconds: 10));
    expect(settings.serverSelectionTimeout, const Duration(seconds: 30));
    expect(settings.heartbeatFrequency, const Duration(seconds: 10));
    expect(settings.localThreshold, const Duration(milliseconds: 15));
    expect(settings.readPreference.mode, ReadMode.primary);
    expect(settings.retryReads, isTrue);
    expect(settings.retryWrites, isTrue);
    expect(settings.credential, isNull);
    expect(settings.needsLookup, isFalse);
  });

  test('a key has all settings', () {
    MongoSettings settings = _read(
      'mongodb://us%00er:p%22w@[::1]:1,b,%2Ftmp%2Fa.sock/db?authSource=x'
      '&replicaSet=r&tls=true&tlsCAFile=/ca.pem&tlsAllowInvalidHostnames=true'
      '&maxPoolSize=7&maxIdleTimeMS=1&connectTimeoutMS=2&localThresholdMS=3'
      '&serverSelectionTimeoutMS=4&heartbeatFrequencyMS=500'
      '&readPreference=nearest&readPreferenceTags=a:1,b:2&readPreferenceTags='
      '&maxStalenessSeconds=90&w=majority&wTimeoutMS=9999999999&journal=true'
      '&readConcernLevel=local&retryWrites=false&retryReads=false'
      '&appName=%C3%A4&loadBalanced=false',
    );
    expect(settings.warnings, isEmpty);
    expect(settings.key, isNot(contains('\x00')));
    MongoSettings copy = MongoSettings.fromKey(settings.key);
    expect(copy.key, settings.key);
    expect(copy.hosts, const <MongoHost>[
      MongoHost('::1', 1),
      MongoHost('b'),
      MongoHost.socket('/tmp/a.sock'),
    ]);
    expect(copy.user, 'us\x00er');
    expect(copy.password, 'p"w');
    expect(copy.credential!.source, 'x');
    expect(copy.tlsCAFile, '/ca.pem');
    expect(copy.tlsAllowInvalidHostnames, isTrue);
    expect(copy.tlsAllowInvalidCertificates, isFalse);
    expect(copy.readPreference.tagSets, const <List<ReadTag>>[
      <ReadTag>[ReadTag('a', '1'), ReadTag('b', '2')],
      <ReadTag>[],
    ]);
    expect(copy.readPreference.maxStaleness, const Duration(seconds: 90));
    expect(copy.writeConcern.tag, 'majority');
    expect(copy.writeConcern.timeout, const Duration(milliseconds: 9999999999));
    expect(copy.loadBalanced, isFalse);
    expect(copy.retryWrites, isFalse);
    expect(copy.appName, 'ä');
  });

  test('a text that is no key', () {
    for (String key in <String>['', '[]', '{}', '[[1],[]]']) {
      expect(() => MongoSettings.fromKey(key), throwsFormatException);
    }
  });

  test('the login is hidden in the texts', () {
    MongoSettings settings = _read('mongodb://SECRETuser:SECRETpw@a:1,b/db');
    expect('$settings', 'mongodb://<hidden>:<hidden>@a:1,b:27017/db');
    expect('${settings.credential}', isNot(contains('SECRET')));
  });

  test('the same host counts once', () {
    expect(_read('mongodb://A:1,a:1,a:2').hosts, const <MongoHost>[
      MongoHost('a', 1),
      MongoHost('a', 2),
    ]);
  });

  test('bad hosts', () {
    for (String host in <String>[
      'a b',
      'a%00b',
      'a%40b',
      '[::1',
      '[::1]x',
      '[1.2.3.4]',
      '::1',
      '%2Ftmp%2Fmongo',
      '%2Ftmp%2Fa.sock:27017',
      'a,,b',
      'a:0x10',
      'a:+1',
      'a:',
      'a%zz',
      'a%ff',
    ]) {
      expect(_error('mongodb://$host/'), contains('host'), reason: host);
    }
  });

  test('a password with "/" or "?" does not go to another host', () {
    expect(_error('mongodb://u:123/pw@host/db'), contains('encoded'));
    expect(_error('mongodb://u:123?pw@host/db'), contains('"="'));
  });

  test('a percent sign next to other Unicode characters', () {
    expect(_read('mongodb://ü%40:a+b@h').user, 'ü@');
    expect(_read('mongodb://ü%40:a+b@h').password, 'a+b');
  });

  test('another login mechanism', () {
    expect(
      _error('mongodb://u:p@h/?authMechanism=sCram-sha-1'),
      contains('SCRAM-SHA-1 is not supported'),
    );
    expect(
      _error('mongodb://u:p@h/?authMechanism=SECRET'),
      isNot(contains('SECRET')),
    );
  });

  test('load balancers are not supported', () {
    expect(_error('mongodb://h/?loadBalanced=true'), contains('not supported'));
  });

  test('the names of bad options', () {
    expect(_read('mongodb://h/?w=1&SECRET=SECRET').warnings, <String>[
      'unknown option at offset 4 of the connection options',
    ]);
    expect(_read('mongodb://h/?COMPRESSORS=zlib').warnings, <String>[
      'the option compressors is not supported',
    ]);
  });

  test('numbers that are not valid are ignored', () {
    for (String value in <String>['0x10', '+1', '1.5', '2147483648', ' 1']) {
      MongoSettings settings = _read('mongodb://h/?maxPoolSize=$value');
      expect(settings.maxPoolSize, 100);
      expect(settings.warnings, hasLength(1));
    }
    MongoSettings settings = _read(
      'mongodb://h/?heartbeatFrequencyMS=499&serverSelectionTimeoutMS=0'
      '&readPreference=nearest&maxStalenessSeconds=89',
    );
    expect(settings.warnings, hasLength(3));
    expect(settings.readPreference.maxStaleness, isNull);
  });

  test('the old words for a boolean', () {
    MongoSettings settings = _read('mongodb://h/?tls=yes&retryWrites=0');
    expect(settings.tls, isTrue);
    expect(settings.retryWrites, isFalse);
    expect(settings.warnings, hasLength(2));
  });

  test('wtimeout is the old name of wTimeoutMS', () {
    Duration? read(String query) =>
        _read('mongodb://h/?$query').writeConcern.timeout;
    expect(read('wtimeout=5'), const Duration(milliseconds: 5));
    expect(read('wtimeout=5&wTimeoutMS=10'), const Duration(milliseconds: 10));
  });

  test('an option for TLS turns it on', () {
    expect(_read('mongodb://h/?tlsCAFile=a.pem').tls, isTrue);
    expect(_read('mongodb://h/?tls=false&tlsCAFile=a.pem').tls, isFalse);
    expect(_read('mongodb+srv://h.example.com').tls, isTrue);
    expect(_read('mongodb+srv://h.example.com/?ssl=false').tls, isFalse);
  });

  test('tags and staleness need another mode than primary', () {
    expect(_error('mongodb://h/?readPreferenceTags=a:b'), contains('primary'));
    expect(_error('mongodb://h/?maxStalenessSeconds=90'), contains('primary'));
    expect(_read('mongodb://h/?maxStalenessSeconds=-1').warnings, isEmpty);
  });

  test('a service name that is not valid is ignored', () {
    for (String name in <String>['', '-a', 'a--b', '123', 'a.b', 'a' * 63]) {
      MongoSettings settings = _read('mongodb+srv://h/?srvServiceName=$name');
      expect(settings.srvService, 'mongodb');
      expect(settings.warnings, hasLength(1));
    }
    expect(_read('mongodb+srv://h/?srvServiceName=a-1').srvService, 'a-1');
  });

  test('an app name that is too long is ignored', () {
    expect(_read('mongodb://h/?appName=${'a' * 128}').appName, hasLength(128));
    expect(_read('mongodb://h/?appName=${'ä' * 65}').appName, isNull);
  });
}
