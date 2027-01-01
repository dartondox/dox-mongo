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

  test('the error of a damaged key does not show it', () {
    String key = _read('mongodb://u:SECRET@h').key;
    for (String bad in <String>[
      key.substring(0, key.length - 1),
      '$key]',
      key.replaceFirst('"SECRET"', 'SECRET'),
      key.replaceFirst('"SECRET"', '["SECRET"]'),
    ]) {
      expect(
        () => MongoSettings.fromKey(bad),
        throwsA(
          isA<FormatException>().having(
            (FormatException e) => '$e ${e.source}',
            'text',
            isNot(contains('SECRET')),
          ),
        ),
      );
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
    expect(_error('mongodb://u:123?pw@host/db'), contains('encoded'));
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
    List<String> warnings(String query) =>
        _read('mongodb://h/?$query').warnings;
    expect(warnings('w=1&SECRET=SECRET'), <String>[
      'unknown option at offset 4 of the connection options',
    ]);
    expect(warnings('COMPRESSORS=zlib'), <String>[
      'the option compressors is not supported',
    ]);
    // the name of the spec, never the text of the connection string
    const Map<String, String> near = <String, String>{
      'tsl': 'tls',
      'TSL': 'tls',
      'tlss': 'tls',
      'replicaSte': 'replicaSet',
      'authSorce': 'authSource',
      'maxPolSize': 'maxPoolSize',
    };
    near.forEach((String typed, String name) {
      expect(warnings('$typed=true'), <String>[
        'unknown option at offset 0 of the connection options. '
            'Is it $name?',
      ]);
    });
  });

  test('a bad value for TLS turns it on', () {
    for (String value in <String>['True', 'ture', 'on', '', 'true#x']) {
      for (String name in <String>['tls', 'ssl']) {
        MongoSettings settings = _read('mongodb://h/?$name=$value');
        expect(settings.tls, isTrue, reason: '$name=$value');
        expect(settings.warnings, <String>[
          'the value of the option $name is not valid, so TLS is on',
        ]);
      }
    }
    expect(_read('mongodb://h/?tls=no').tls, isFalse);
    expect(_read('mongodb://h/').tls, isFalse);
  });

  test('a delimiter at the wrong place is an error', () {
    for (String rest in <String>[
      'db&tls=true',
      'tls=true',
      'db;tls',
      '?w=majority?tls=true',
      '?authSource=admin;tls=true',
      '?replicaSet=rs0/?tls=true',
      '?w=1&a?b=1',
    ]) {
      expect(_error('mongodb://h/$rest'), contains('percent-encoded'));
    }
    MongoSettings settings = _read(
      'mongodb://h/a%26b%3D%3B?replicaSet=a%3Fb%3Bc',
    );
    expect(settings.database, 'a&b=;');
    expect(settings.replicaSet, 'a?b;c');
  });

  test('options on the last host are an error, not a lost tls=true', () {
    for (String hosts in <String>[
      'a,b&tls=true',
      'a:27017,b&tls=true',
      'a,b;tls=true',
      'a,tls=true',
      'a,b%26tls=true',
    ]) {
      expect(_error('mongodb://u:p@$hosts'), contains('not a valid name'));
      expect(() => _read('mongodb+srv://$hosts'), throwsA(anything));
    }
    expect(() => _read('mongodb+srv://a.b.com&tls=true'), throwsA(anything));
  });

  test('an option in the value of another one is an error', () {
    for (String option in <String>[
      'appName=x,tls=true',
      'w=majority tls=true',
      'w=majority%26tls=true',
      'authSource=admin/SSL=true',
      'replicaSet=rs0|tls=true',
      'foo=tls=true',
      'w=majority,tlsCAFile=/ca.pem',
      'replicaSet=rs0tlsCAFile=/ca.pem',
      'appName=x tlsInsecure=false',
      'replicaSet=rs0,tls =true',
      'replicaSet=rs0,authSource=admin',
    ]) {
      expect(_error('mongodb://h/?$option'), contains('"&" missing'));
    }
    expect(_read('mongodb://u:p@h/?authMechanism=DEFAULT').user, 'u');
    expect(_read('mongodb://h/?appName=tls%3Dx').appName, 'tls=x');
    expect(_read('mongodb://u:p@h/?appName=@acct@&w=1').appName, '@acct@');
  });

  test('a password with "?" and "=" does not go to another host', () {
    for (String url in <String>[
      'mongodb://admin:2024?x=1@db.example.com/shop',
      'mongodb://admin:2024?x=1@db.example.com/shop?tls=true',
      'mongodb://admin:2024/ab?x=1@db.example.com/shop',
      'mongodb+srv://admin?x=1@db.example.com/shop',
    ]) {
      expect(_error(url), contains('percent-encoded'));
      expect(_error(url), isNot(contains('admin')));
    }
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
    for (String name in <String>['tlsCertificateKeyFile', 'tlsInsecure']) {
      expect(_read('mongodb://h/?$name=x').tls, isTrue);
      expect(_read('mongodb://h/?$name=x&ssl=false').tls, isFalse);
    }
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
