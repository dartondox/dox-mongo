import 'package:dox_mongo_driver/src/dns/host_name.dart';
import 'package:test/test.dart';

void main() {
  const Map<String, String> good = <String, String>{
    'localhost': 'localhost',
    'A.Example.COM.': 'a.example.com',
    'test_1.b-2.ex': 'test_1.b-2.ex',
    'Bücher.example': 'xn--bcher-kva.example',
    'bu\u0308cher.example': 'xn--bcher-kva.example',
    '日本語.example': 'xn--wgv71a119e.example',
    // from RFC 3492, 7.1 (B) and (L)
    '他们为什么不说中文': 'xn--ihqwcrb4cv8a8dqg056pqjye',
    '3年b組金八先生': 'xn--3b-ww4c5e180e575a65lsy2b',
    '😀.example': 'xn--e28h.example',
    'ａ．example': 'a.example',
    // the sign for Kelvin
    '\u212a.example': 'k.example',
  };
  good.forEach((String name, String normal) {
    test(name, () {
      expect(HostName.normalize(name), normal);
      expect(HostName.normalize(normal), normal);
    });
  });

  test('names that no connection can use', () {
    for (String name in <String>[
      '',
      '.',
      'a..b',
      'a.b..',
      '.a',
      'a b',
      'a\x00b',
      'a\nb',
      '[a].b',
      'a:1',
      'a／b',
      'a%2eb',
      '\u202e.example',
      '${'a' * 64}.example',
      '${'ü' * 300}.example',
      List<String>.filled(130, 'a').join('.'),
    ]) {
      expect(HostName.normalize(name), isNull, reason: name);
    }
  });
}
