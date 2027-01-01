import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/pool.dart' show Broken;
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';

/// The messages of MongoDB: OP_MSG, the only kind since 5.1.
///
/// A head of 16 bytes (length, id, id of the question, kind), 4 bytes of flags,
/// then sections. A section of kind 0 is the command, one document. A section
/// of kind 1 is a name and many documents, one after the other. All numbers
/// are little endian.
abstract final class OpMsg {
  static const int _opCode = 2013;

  /// The head and the flags.
  static const int _headLength = 20;

  /// The biggest message of MongoDB, also of an answer. A new connection asks
  /// the server for its own limit.
  static const int maxLength = 48000000;

  /// The smallest one has an empty document.
  static const int _minLength = _headLength + 1 + 5;

  static int _lastId = Random().nextInt(0x7fffffff);

  // ---- write ----

  /// The start of a message in [out], which is empty.
  static void start(BsonWriter out) {
    out
      ..ensure(_headLength)
      ..len = _headLength;
  }

  /// Opens a section of kind 1. Gives the place for [endDocuments].
  static int startDocuments(BsonWriter out, String name) {
    out.ensure(6 + name.length);
    out.out[out.len] = 1;
    int at = out.len + 1;
    out.len += 5;
    out.bytes(name.codeUnits);
    out.ensure(1);
    out.out[out.len++] = 0;
    return at;
  }

  static void endDocuments(BsonWriter out, int at) =>
      out.outData.setInt32(at, out.len - at, Endian.little);

  /// Opens the section of kind 0 and its document. The caller writes the
  /// fields, and closes it with [BsonWriter.end].
  static void startBody(BsonWriter out) {
    out.ensure(1);
    out.out[out.len++] = 0;
    out.startDocument();
  }

  /// Writes the head of the whole message. Gives its id.
  static int finish(BsonWriter out) {
    int id = _lastId = (_lastId + 1) & 0x7fffffff;
    out.outData
      ..setInt32(0, out.len, Endian.little)
      ..setInt32(4, id, Endian.little)
      ..setInt32(8, 0, Endian.little)
      ..setInt32(12, _opCode, Endian.little)
      ..setUint32(16, 0, Endian.little);
    return id;
  }

  // ---- read ----

  /// How many bytes the message at 0 needs, see `PoolConnection.needOf`.
  static int needOf(ByteData d, int rest) =>
      rest < 4 ? _headLength : d.getInt32(0, Endian.little);

  /// The end of the message at [at], or -1 when it is not all there.
  static int endOf(ByteData d, int at, int end) {
    if (end - at < 4) return -1;
    int length = d.getInt32(at, Endian.little);
    if (length < _minLength || length > maxLength) _bad('a wrong length');
    return length > end - at ? -1 : at + length;
  }

  /// The document of the message `b[at..end]`, which must be the answer to the
  /// message [id].
  static BsonReader open(Uint8List b, ByteData d, int at, int end, int id) {
    if (d.getInt32(at + 12, Endian.little) != _opCode) _bad('an unknown kind');
    if (d.getInt32(at + 8, Endian.little) != id) {
      _bad('it is for another command');
    }
    int flags = d.getUint32(at + 16, Endian.little);
    // Bit 1 says that more messages come, and nobody asked for that. The others
    // have no meaning yet, and only those from 16 on can be ignored.
    if (flags & 0xfffe != 0) _bad('unknown flags');
    // A checksum. TCP and TLS have their own, so nobody looks at it.
    if (flags & 1 != 0) end -= 4;
    int body = at + _headLength + 1;
    if (end - body < 5 || b[body - 1] != 0) _bad('no document');
    if (d.getInt32(body, Endian.little) != end - body) {
      _bad('a document with a wrong length');
    }
    try {
      return BsonReader(b, start: body, end: end);
    } on BsonException {
      _bad('a document with a wrong length');
    }
  }

  static Never _bad(String why) => throw Broken(
    MongoConnectionException(
      'dox_mongo_driver: bad message from the server: $why',
    ),
  );
}
