import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dox_mongo_driver/src/login/mongo_credential.dart';
import 'package:dox_mongo_driver/src/login/pbkdf2.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:saslprep/saslprep.dart';

/// One login with SCRAM-SHA-256 (RFC 7677). It only makes and reads the
/// payloads, and knows nothing of sockets.
///
/// 1. [start] is the payload of `saslStart`.
/// 2. [prove] takes the payload of its answer, and gives the one of
///    `saslContinue`.
/// 3. [finish] takes the payload of that answer. Only then the login is good:
///    the server also showed that it knows the password.
///
/// When the last answer does not say `done: true`, the server wants one more
/// `saslContinue` with an empty payload.
final class ScramLogin {
  /// [nonce]: only for tests. It must be new and secret for each login.
  ScramLogin(this._credential, {String? nonce}) : _nonce = nonce ?? _newNonce();

  /// The name in `saslStart`.
  static const String mechanism = 'SCRAM-SHA-256';

  final MongoCredential _credential;
  final String _nonce;

  static final Random _random = Random.secure();

  static String _newNonce() =>
      base64.encode(<int>[for (int i = 0; i < 24; i++) _random.nextInt(256)]);

  /// The spec wants this minimum: with less, a server in the middle could
  /// guess the password fast.
  static const int _minRounds = 4096;

  /// The rounds block the isolate, and the server says how many.
  static const int _maxRounds = 1000000;

  /// No message of a server is near this.
  static const int _maxMessage = 4096;

  // What comes next.
  static const int _toStart = 0;
  static const int _toProve = 1;
  static const int _toFinish = 2;
  static const int _done = 3;
  int _step = _toStart;

  List<int> _serverSignature = const <int>[];

  /// `n,,`: no channel binding, the server has none.
  static const String _header = 'n,,';

  /// The user is not normalized, as MongoDB wants it.
  late final String _firstBare =
      'n=${_credential.user.replaceAll('=', '=3D').replaceAll(',', '=2C')}'
      ',r=$_nonce';

  static MongoException _error(String why) =>
      MongoException('the login failed: $why');

  static MongoException _bad() => _error('bad SCRAM message from the server');

  /// Each step can be only once, and in its order.
  void _next(int step) {
    if (_step != step) throw StateError('SCRAM step out of order');
    // an error in a step ends the login
    _step = -1;
  }

  Uint8List start() {
    _next(_toStart);
    if (_credential.password == null) {
      throw _error('the connection string has a user but no password');
    }
    _step = _toProve;
    return utf8.encode('$_header$_firstBare');
  }

  static final RegExp _challenge = RegExp(
    r'^r=([\x21-\x2b\x2d-\x7e]+),s=([A-Za-z0-9+/=]+),i=([1-9][0-9]{0,8})(,|$)',
  );

  Uint8List prove(Uint8List payload) {
    _next(_toProve);
    String challenge = _text(payload);
    RegExpMatch? match = _challenge.firstMatch(challenge);
    if (match == null) throw _bad();
    String nonce = match[1]!;
    List<int> salt = _bytes(match[2]!);
    int rounds = int.parse(match[3]!);
    // the server adds its own part to the nonce
    if (!nonce.startsWith(_nonce) || nonce.length == _nonce.length) {
      throw _error('the server answered with the nonce of another login');
    }
    if (salt.isEmpty) throw _bad();
    if (rounds < _minRounds || rounds > _maxRounds) {
      throw _error(
        'the server wants $rounds SCRAM iterations. Only $_minRounds to '
        '$_maxRounds are allowed',
      );
    }
    List<int> salted = _saltedPassword(salt, rounds);
    List<int> clientKey = _hmac(salted, ascii.encode('Client Key'));
    String unproved = 'c=${base64.encode(ascii.encode(_header))},r=$nonce';
    List<int> signed = utf8.encode('$_firstBare,$challenge,$unproved');
    List<int> signature = _hmac(sha256.convert(clientKey).bytes, signed);
    Uint8List proof = Uint8List(clientKey.length);
    for (int i = 0; i < proof.length; i++) {
      proof[i] = clientKey[i] ^ signature[i];
    }
    _serverSignature = _hmac(_hmac(salted, ascii.encode('Server Key')), signed);
    _step = _toFinish;
    return utf8.encode('$unproved,p=${base64.encode(proof)}');
  }

  static final RegExp _verifier = RegExp(r'^v=([A-Za-z0-9+/=]+)(,|$)');

  void finish(Uint8List payload) {
    _next(_toFinish);
    String answer = _text(payload);
    if (answer.startsWith('e=')) throw _error('the server refused it');
    RegExpMatch? match = _verifier.firstMatch(answer);
    if (match == null) throw _bad();
    List<int> signature = _bytes(match[1]!);
    if (signature.length != _serverSignature.length) throw _bad();
    // all bytes each time, so the time says nothing about them
    int different = 0;
    for (int i = 0; i < signature.length; i++) {
      different |= signature[i] ^ _serverSignature[i];
    }
    if (different != 0) {
      throw _error('the server does not know the password');
    }
    _step = _done;
  }

  /// The server showed that it knows the password.
  bool get isDone => _step == _done;

  static String _text(Uint8List payload) {
    if (payload.length > _maxMessage) throw _bad();
    try {
      return utf8.decode(payload);
    } on FormatException {
      throw _bad();
    }
  }

  static List<int> _bytes(String text) {
    try {
      return base64.decode(text);
    } on FormatException {
      throw _bad();
    }
  }

  static List<int> _hmac(List<int> key, List<int> data) =>
      Hmac(sha256, key).convert(data).bytes;

  /// The salted passwords of this isolate. Each new connection does a login,
  /// with the same salt, and to make one takes more than 10 ms.
  static final Map<String, Uint8List> _cache = <String, Uint8List>{};

  /// An app has one user, or a few. A bad server can send a new salt each time.
  static const int _maxCache = 16;

  List<int> _saltedPassword(List<int> salt, int rounds) {
    String password = _credential.password!;
    // no other text can give the same key: the password is the last part
    String key = '$rounds ${base64.encode(salt)} $password';
    Uint8List? salted = _cache[key];
    if (salted != null) return salted;
    salted = Pbkdf2(_normalized(password)).derive(salt, rounds);
    if (_cache.length >= _maxCache) _cache.remove(_cache.keys.first);
    return _cache[key] = salted;
  }

  /// SASLprep, as the server did it when the user was made.
  static Uint8List _normalized(String password) {
    String text;
    try {
      text = Saslprep.saslprep(password);
    } on Exception {
      throw _error('the password has a character that SCRAM does not allow');
    }
    return utf8.encode(text);
  }
}
