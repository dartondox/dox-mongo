import 'dart:math';
import 'dart:typed_data';

/// A session on the servers: the number that commands of one app have in
/// common. Without it, no retry of a write and no transaction is possible.
final class ServerSession {
  ServerSession() : id = _newId();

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

  final Stopwatch _idle = Stopwatch();

  void used() => _idle
    ..reset()
    ..start();

  /// It ends on the server in less than a minute. [minutes]: how long a
  /// session can be idle there.
  bool isOld(int minutes) => _idle.elapsed.inMinutes >= minutes - 1;
}

/// The sessions that no command uses now. The last one that came back goes out
/// first, so the others get old and end.
final class SessionPool {
  final List<ServerSession> _free = <ServerSession>[];

  /// [minutes]: how long a session can be idle.
  ServerSession take(int minutes) {
    while (_free.isNotEmpty) {
      ServerSession session = _free.removeLast();
      if (!session.isOld(minutes)) return session;
    }
    return ServerSession();
  }

  void give(ServerSession session, int minutes) {
    int old = 0;
    while (old < _free.length && _free[old].isOld(minutes)) {
      old++;
    }
    _free.removeRange(0, old);
    if (!session.isDirty && !session.isOld(minutes)) _free.add(session);
  }

  /// All of them, when the client closes.
  List<ServerSession> takeAll() {
    List<ServerSession> all = _free.toList();
    _free.clear();
    return all;
  }
}
