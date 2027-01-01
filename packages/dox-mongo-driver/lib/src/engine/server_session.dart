import 'dart:math';
import 'dart:typed_data';

import 'package:dox_mongo_driver/bson.dart';

/// A session on the servers: the number that commands of one app have in
/// common. Without it, no retry of a write and no transaction is possible.
final class ServerSession {
  ServerSession() : id = _newId();

  /// The field `lsid` of each command: a document with the [id].
  late final Uint8List field = _fieldOf(id);

  static Uint8List _fieldOf(Uint8List id) {
    BsonWriter out = BsonWriter(64)
      ..startDocument()
      ..startDocument('lsid')
      ..writeBinary('id', id, subtype: 4)
      ..end();
    return out.out.sublist(4, out.len);
  }

  static final Random _random = Random.secure();

  /// A random UUID, version 4.
  static Uint8List _newId() {
    Uint8List id = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      id[i] = _random.nextInt(256);
    }
    id[6] = id[6] & 0x0f | 0x40;
    id[8] = id[8] & 0x3f | 0x80;
    return id;
  }

  final Uint8List id;

  /// Of the last write that can be retried, or of the last transaction. The
  /// server takes each number once, so a write is never done two times.
  int number = 0;

  /// A command had no answer. The server can still work on it, so no other
  /// command gets this session.
  bool isDirty = false;

  /// The time of its last answer, on the clock of `Engine.now`. Null: the
  /// servers do not know it.
  int? usedAt;

  /// It ends on the server in less than a minute. [minutes]: how long a
  /// session can be idle there.
  bool isOld(int now, int minutes) =>
      now - (usedAt ?? now) >= (minutes - 1) * Duration.microsecondsPerMinute;
}

/// The sessions that no command uses now. The last one that came back goes out
/// first, so the others get old and end.
final class SessionPool {
  final List<ServerSession> _free = <ServerSession>[];

  /// [minutes]: how long a session can be idle.
  ServerSession take(int now, int minutes) {
    while (_free.isNotEmpty) {
      ServerSession session = _free.removeLast();
      if (!session.isOld(now, minutes)) return session;
    }
    return ServerSession();
  }

  void give(ServerSession session, int now, int minutes) {
    int old = 0;
    while (old < _free.length && _free[old].isOld(now, minutes)) {
      old++;
    }
    if (old > 0) _free.removeRange(0, old);
    if (!session.isDirty && !session.isOld(now, minutes)) _free.add(session);
  }

  /// All of them, when the client closes.
  List<ServerSession> takeAll() {
    List<ServerSession> all = _free.toList();
    _free.clear();
    return all;
  }
}
