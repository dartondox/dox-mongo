import 'dart:convert';
import 'dart:typed_data';

import 'package:dox_mongo_driver/src/mongo_exception.dart';

/// A host and a port of an SRV record. [target] is as DNS gave it, so nobody
/// can trust it yet.
final class SrvRecord {
  const SrvRecord(this.target, this.port);

  final String target;
  final int port;
}

/// Reads the raw answer of a DNS server (RFC 1035).
///
/// The bytes can come from anyone in the network. Each length is checked, and a
/// cut-off or bad answer throws a [MongoException]: half a list of servers is
/// worse than an error.
final class DnsMessage {
  DnsMessage(this._bytes) : _data = ByteData.sublistView(_bytes);

  static const int typeTxt = 16;
  static const int typeSrv = 33;
  static const int _classIn = 1;

  final Uint8List _bytes;
  final ByteData _data;
  int _at = 0;

  static Never _bad() => throw const MongoException('bad answer from DNS');

  /// Empty when the name has no such records.
  List<SrvRecord> srv() {
    List<SrvRecord> records = <SrvRecord>[];
    for (int end in _records(typeSrv)) {
      // the priority and the weight have no meaning for MongoDB
      _skip(4);
      int port = _uint16();
      String target = _name();
      if (_at != end) _bad();
      records.add(SrvRecord(target, port));
    }
    return records;
  }

  /// The strings of one record are one text. Empty when the name has no such
  /// records.
  List<String> txt() {
    List<String> records = <String>[];
    for (int end in _records(typeTxt)) {
      BytesBuilder text = BytesBuilder(copy: false);
      do {
        int from = _at + 1;
        _skip(1 + _byte(_at));
        if (_at > end) _bad();
        text.add(Uint8List.sublistView(_bytes, from, _at));
      } while (_at < end);
      records.add(utf8.decode(text.takeBytes(), allowMalformed: true));
    }
    return records;
  }

  /// Goes to the data of each answer with [type], and gives its end.
  Iterable<int> _records(int type) sync* {
    if (_bytes.length < 12) _bad();
    int flags = _data.getUint16(2);
    if (flags & 0x8000 == 0) {
      throw const MongoException('no answer from the DNS server');
    }
    int code = flags & 0xf;
    int count = _data.getUint16(6);
    if (code != 0 && code != _noSuchName) {
      throw MongoException('the DNS server answered with the error $code');
    }
    // The answer does not fit. It can also have no record at all.
    if (flags & 0x0200 != 0) _bad();
    if (code != 0 || count == 0) return;
    _at = 12;
    for (int i = _data.getUint16(4); i > 0; i--) {
      _skipName();
      _skip(4);
    }
    for (; count > 0; count--) {
      _skipName();
      int found = _uint16();
      int kind = _uint16();
      _skip(4);
      int length = _uint16();
      int from = _at;
      _skip(length);
      int end = _at;
      // others are eg. a CNAME, or a signature
      if (found != type || kind != _classIn) continue;
      _at = from;
      yield end;
      _at = end;
    }
  }

  static const int _noSuchName = 3;

  int _byte(int at) => at < _bytes.length ? _bytes[at] : _bad();

  void _skip(int count) {
    _at += count;
    if (_at > _bytes.length) _bad();
  }

  int _uint16() {
    _skip(2);
    return _data.getUint16(_at - 2);
  }

  void _skipName() {
    while (true) {
      int length = _byte(_at);
      if (length >= 0xc0) return _skip(2);
      if (length > 63) _bad();
      _skip(1 + length);
      if (length == 0) return;
    }
  }

  /// The labels with dots between them.
  String _name() {
    List<String> labels = <String>[];
    int at = _at;
    _skipName();
    int size = 0;
    // A pointer must go to a place before the part that it is in. So there can
    // be no loop.
    int start = at;
    while (true) {
      int length = _byte(at);
      if (length >= 0xc0) {
        at = (length & 0x3f) << 8 | _byte(at + 1);
        if (at >= start) _bad();
        start = at;
        continue;
      }
      if (length == 0) return labels.join('.');
      size += length + 1;
      if (length > 63 || size > 254 || at + length >= _bytes.length) _bad();
      String label = utf8.decode(
        Uint8List.sublistView(_bytes, at + 1, at + 1 + length),
        allowMalformed: true,
      );
      // a dot in a label is no dot between two labels
      if (label.contains('.')) _bad();
      labels.add(label);
      at += length + 1;
    }
  }
}
