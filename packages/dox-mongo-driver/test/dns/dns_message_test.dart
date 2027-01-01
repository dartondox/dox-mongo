import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_mongo_driver/src/dns/dns_message.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:test/test.dart';

/// Writes the answer of a DNS server for the question `q.ex`.
final class _Answer {
  _Answer(this._count, {int flags = 0x8180}) {
    _out.add(<int>[
      0,
      1,
      flags >> 8,
      flags & 0xff,
      0,
      1,
      0,
      _count,
      0,
      0,
      0,
      0,
    ]);
    // at 12, and `ex` at 14
    _out.add(<int>[1, 0x71, ...name('ex'), 0, 33, 0, 1]);
  }

  final int _count;
  final BytesBuilder _out = BytesBuilder();

  static const List<int> question = <int>[0xc0, 12];
  static const List<int> ex = <int>[0xc0, 14];

  static List<int> label(String text) {
    List<int> bytes = utf8.encode(text);
    return <int>[bytes.length, ...bytes];
  }

  static List<int> name(String text) => <int>[
    for (String part in text.split('.')) ...label(part),
    0,
  ];

  void record(int type, List<int> data, {int kind = 1, int? length}) {
    int size = length ?? data.length;
    _out.add(question);
    _out.add(<int>[0, type, 0, kind, 0, 0, 0, 60, size >> 8, size & 0xff]);
    _out.add(data);
  }

  void srv(List<int> target, {int port = 27017}) => record(
    DnsMessage.typeSrv,
    <int>[0, 0, 0, 5, port >> 8, port & 0xff, ...target],
  );

  Uint8List get bytes => _out.toBytes();
}

final Matcher _bad = throwsA(isA<MongoException>());

void main() {
  test('SRV records, with and without a pointer', () {
    _Answer answer = _Answer(3)
      ..srv(_Answer.name('a.b.ex'))
      ..record(5, _Answer.name('cname.ex'))
      ..srv(<int>[..._Answer.label('c'), ..._Answer.ex], port: 1);
    List<SrvRecord> records = DnsMessage(answer.bytes).srv();
    expect(records, hasLength(2));
    expect(records[0].target, 'a.b.ex');
    expect(records[0].port, 27017);
    expect(records[1].target, 'c.ex');
    expect(records[1].port, 1);
  });

  test('a pointer to a name with a pointer', () {
    _Answer answer = _Answer(1);
    // `q.ex` at 12: the target is `x` and a pointer to it
    answer.srv(<int>[..._Answer.label('x'), ..._Answer.question]);
    expect(DnsMessage(answer.bytes).srv().single.target, 'x.q.ex');
  });

  test('the strings of one TXT record are one text', () {
    _Answer answer = _Answer(2)
      ..record(DnsMessage.typeTxt, <int>[
        ..._Answer.label('replicaS'),
        ..._Answer.label(''),
        ..._Answer.label('et=r'),
      ])
      ..record(DnsMessage.typeTxt, _Answer.label('b'));
    expect(DnsMessage(answer.bytes).txt(), <String>['replicaSet=r', 'b']);
  });

  test('a TXT record of 1000 bytes', () {
    String part = 'x' * 250;
    _Answer answer = _Answer(1)
      ..record(DnsMessage.typeTxt, <int>[
        for (int i = 0; i < 4; i++) ..._Answer.label(part),
      ]);
    expect(DnsMessage(answer.bytes).txt().single, part * 4);
  });

  test('no such name, and a name with no records', () {
    expect(DnsMessage(_Answer(0, flags: 0x8183).bytes).srv(), isEmpty);
    expect(DnsMessage(_Answer(0).bytes).txt(), isEmpty);
  });

  test('a record of another class does not count', () {
    _Answer answer = _Answer(1)
      ..record(DnsMessage.typeTxt, _Answer.label('a'), kind: 3);
    expect(DnsMessage(answer.bytes).txt(), isEmpty);
  });

  test('no answer, an error of the server, and a cut-off answer', () {
    expect(() => DnsMessage(Uint8List(0)).srv(), _bad);
    expect(() => DnsMessage(Uint8List(12)).srv(), _bad);
    expect(() => DnsMessage(_Answer(0, flags: 0x8182).bytes).srv(), _bad);
    _Answer cut = _Answer(1, flags: 0x8380)..srv(_Answer.name('a.ex'));
    expect(() => DnsMessage(cut.bytes).srv(), _bad);
    // cut before the first record: not the same as no records
    Uint8List none = _Answer(0, flags: 0x8380).bytes;
    expect(() => DnsMessage(none).txt(), _bad);
  });

  test('bad names', () {
    _Answer empty = _Answer(1);
    // where the target of the first record starts
    int at = empty.bytes.length + 12 + 6;
    Map<String, List<int>> names = <String, List<int>>{
      'a pointer to itself': <int>[0xc0, at],
      'a pointer after itself': <int>[0xc0, at + 2],
      'a loop': <int>[1, 0x61, 0xc0, at],
      'a pointer out of the message': <int>[0xff, 0xff],
      'half a pointer': <int>[0xc0],
      'a label type that is not known': <int>[0x41, ...List<int>.filled(70, 1)],
      'a dot in a label': <int>[..._Answer.label('a.b'), 0],
      'no end': _Answer.label('abc'),
      'bytes after the name': <int>[..._Answer.name('a.ex'), 0],
      'too long': _Answer.name(List<String>.filled(5, 'a' * 60).join('.')),
    };
    names.forEach((String why, List<int> name) {
      _Answer answer = _Answer(1)..srv(name);
      expect(() => DnsMessage(answer.bytes).srv(), _bad, reason: why);
    });
  });

  test('bad TXT lengths', () {
    for (List<int> data in <List<int>>[
      <int>[],
      <int>[5, 0x61],
    ]) {
      _Answer answer = _Answer(2)
        ..record(DnsMessage.typeTxt, data)
        ..record(DnsMessage.typeTxt, _Answer.label('abcdefgh'));
      expect(() => DnsMessage(answer.bytes).txt(), _bad);
    }
    _Answer answer = _Answer(1)
      ..record(DnsMessage.typeTxt, _Answer.label('a'), length: 9);
    expect(() => DnsMessage(answer.bytes).txt(), _bad);
  });

  test('each cut-off answer is an error', () {
    _Answer answer = _Answer(2)
      ..srv(_Answer.name('a.b.ex'))
      ..srv(<int>[..._Answer.label('c'), ..._Answer.ex]);
    Uint8List bytes = answer.bytes;
    for (int length = 0; length < bytes.length; length++) {
      expect(
        () => DnsMessage(Uint8List.sublistView(bytes, 0, length)).srv(),
        _bad,
        reason: 'the first $length bytes',
      );
    }
  });

  test('random changes give an answer or a MongoException', () {
    Random random = Random(7);
    Uint8List good =
        (_Answer(3)
              ..srv(_Answer.name('a.b.ex'))
              ..record(DnsMessage.typeTxt, _Answer.label('a=b'))
              ..srv(<int>[..._Answer.label('c'), ..._Answer.ex]))
            .bytes;
    for (int i = 0; i < 20000; i++) {
      Uint8List bytes = Uint8List.fromList(good);
      for (int change = random.nextInt(4); change >= 0; change--) {
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      }
      try {
        DnsMessage(bytes).srv();
        DnsMessage(bytes).txt();
      } on MongoException {
        // fine
      }
    }
  });
}
