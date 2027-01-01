import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dox_mongo_driver/src/login/mongo_credential.dart';
import 'package:dox_mongo_driver/src/login/pbkdf2.dart';
import 'package:dox_mongo_driver/src/login/scram_login.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:test/test.dart';

// The example of the MongoDB auth spec.
const String _nonce = 'rOprNGfwEbeRWgbNEkqO';
const String _serverNonce = '$_nonce%hvYDpWUa2RaTCAfuxFIlj)hNlF\$k0';
const String _first = 'r=$_serverNonce,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096';
const String _last = 'v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=';

ScramLogin _login({String? password = 'pencil', String user = 'user'}) =>
    ScramLogin(
      MongoCredential(user: user, password: password, source: 'admin'),
      nonce: _nonce,
    );

Matcher _throws(String text) => throwsA(
  isA<MongoException>().having(
    (MongoException e) => e.message,
    'message',
    allOf(contains(text), isNot(contains('pencil'))),
  ),
);

/// The slow way, only with `package:crypto`.
List<int> _slow(List<int> password, List<int> salt, int rounds) {
  Hmac hmac = Hmac(sha256, password);
  List<int> last = hmac.convert(<int>[...salt, 0, 0, 0, 1]).bytes;
  List<int> out = last.toList();
  for (int round = 1; round < rounds; round++) {
    last = hmac.convert(last).bytes;
    for (int i = 0; i < 32; i++) {
      out[i] ^= last[i];
    }
  }
  return out;
}

void main() {
  test('the conversation of the auth spec', () {
    ScramLogin login = _login();
    expect(utf8.decode(login.start()), 'n,,n=user,r=$_nonce');
    expect(
      utf8.decode(login.prove(utf8.encode(_first))),
      'c=biws,r=$_serverNonce,'
      'p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ=',
    );
    expect(login.isDone, isFalse);
    login.finish(utf8.encode(_last));
    expect(login.isDone, isTrue);
  });

  test('each login has a new nonce', () {
    const MongoCredential user = MongoCredential(
      user: 'a',
      password: 'b',
      source: 'admin',
    );
    expect(ScramLogin(user).start(), isNot(ScramLogin(user).start()));
  });

  test('the user is escaped, and not normalized', () {
    expect(
      utf8.decode(_login(user: 'a=b,\u2168').start()),
      'n,,n=a=3Db=2C\u2168,r=$_nonce',
    );
  });

  test('the password is normalized (SASLprep)', () {
    List<int> proof(String password) {
      ScramLogin login = _login(password: password)..start();
      return login.prove(utf8.encode(_first));
    }

    expect(proof('I\u00adX'), proof('IX'));
    expect(proof('\u2163'), proof('IV'));
    expect(proof('I\u00adV'), proof('IV'));
    expect(proof('IX'), isNot(proof('IV')));
  });

  test('a password that is not there, or not allowed', () {
    expect(_login(password: null).start, _throws('no password'));
    ScramLogin login = _login(password: 'pencil\u0007')..start();
    expect(() => login.prove(utf8.encode(_first)), _throws('not allow'));
  });

  const String salt = 's=W22ZaJ0SNY7soEsUEjb6gQ==';
  const Map<String, String> badFirst = <String, String>{
    '': 'bad SCRAM',
    'e=other-error': 'bad SCRAM',
    'm=x,$_first': 'bad SCRAM',
    'r=$_serverNonce,$salt': 'bad SCRAM',
    'r=$_serverNonce,s=,i=4096': 'bad SCRAM',
    'r=$_serverNonce,s=W22=a,i=4096': 'bad SCRAM',
    'r=$_serverNonce,$salt,i=abc': 'bad SCRAM',
    'r=$_serverNonce,$salt,i=-5000': 'bad SCRAM',
    'r=$_serverNonce,$salt,i=99999999999999999999': 'bad SCRAM',
    'r=$_nonce,$salt,i=4096': 'nonce',
    'r=other,$salt,i=4096': 'nonce',
    'r=$_serverNonce,$salt,i=4095': '4095',
    'r=$_serverNonce,$salt,i=1000001': '1000001',
  };
  for (MapEntry<String, String> bad in badFirst.entries) {
    test('bad first answer: ${bad.key}', () {
      ScramLogin login = _login()..start();
      expect(() => login.prove(utf8.encode(bad.key)), _throws(bad.value));
      // it can not go on
      expect(() => login.prove(utf8.encode(_first)), throwsStateError);
    });
  }

  test('bad first answer: no UTF-8, and too long', () {
    for (List<int> bytes in <List<int>>[
      <int>[0xff, 0xfe],
      utf8.encode('$_first,x=${'a' * 5000}'),
    ]) {
      ScramLogin login = _login()..start();
      expect(() => login.prove(Uint8List.fromList(bytes)), _throws('bad'));
    }
  });

  const Map<String, String> badLast = <String, String>{
    '': 'bad SCRAM',
    'v=': 'bad SCRAM',
    'v=AAAA': 'bad SCRAM',
    'e=invalid-proof': 'refused',
    'v=7rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4=': 'does not know',
  };
  for (MapEntry<String, String> bad in badLast.entries) {
    test('bad last answer: ${bad.key}', () {
      ScramLogin login = _login()..start();
      login.prove(utf8.encode(_first));
      expect(() => login.finish(utf8.encode(bad.key)), _throws(bad.value));
      expect(login.isDone, isFalse);
    });
  }

  test('the steps have an order', () {
    expect(() => _login().prove(utf8.encode(_first)), throwsStateError);
    expect(() => _login().finish(utf8.encode(_last)), throwsStateError);
    ScramLogin login = _login()..start();
    expect(() => login.finish(utf8.encode(_last)), throwsStateError);
  });

  test('the second login uses the cache', () {
    String slow = _first.replaceFirst('i=4096', 'i=600000');
    Duration time() {
      ScramLogin login = _login(password: 'cached')..start();
      Stopwatch watch = Stopwatch()..start();
      login.prove(utf8.encode(slow));
      return watch.elapsed;
    }

    Duration first = time();
    expect(time(), lessThan(first ~/ 10));
  });

  test('PBKDF2 is the same as with package:crypto', () {
    for (int size in <int>[0, 1, 8, 55, 63, 64, 65, 200]) {
      Uint8List password = Uint8List.fromList(
        List<int>.generate(size, (int i) => (i * 37 + size) & 0xff),
      );
      List<int> salt = List<int>.generate(size + 1, (int i) => 255 - i & 0xff);
      for (int rounds in <int>[1, 2, 100]) {
        expect(
          Pbkdf2(password).derive(salt, rounds),
          _slow(password, salt, rounds),
        );
      }
    }
  });
}
