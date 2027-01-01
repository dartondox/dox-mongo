import 'dart:io' show TlsException, stderr;
import 'dart:typed_data';

import 'package:dox_io/libc.dart' as c;
import 'package:dox_io/pool.dart';
import 'package:dox_io/tls.dart';
import 'package:dox_mongo_driver/src/engine/connection.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/topology/topology_watch.dart';

/// All MongoDB work of this isolate.
final Engine mongo = Engine(const MongoDriver());

/// What the pools of dox_io must know of MongoDB.
final class MongoDriver extends PoolDriver {
  const MongoDriver();

  @override
  String get name => 'dox_mongo_driver';

  @override
  String get variable => 'DOX_MONGO1_KEEPER';

  @override
  PoolSettings parse(String key) => MongoPoolSettings.parse(key);

  @override
  Watch watch(String key) => TopologyWatch(key);

  /// Throws a [MongoConnectionException] when TLS can not work, eg. for a bad
  /// `tlsCAFile`.
  @override
  void check(covariant MongoPoolSettings settings) {
    if (!settings.usesTls) return;
    try {
      Tls.ensureLibrary();
      String? path = settings.mongo.tlsCAFile;
      if (path == null) return;
      TlsContext context = TlsContext();
      try {
        // also when nothing is checked: a wrong path is an error
        Ssl.trustFile(context, path, _caFile);
      } finally {
        context.close();
      }
    } on TlsException catch (e) {
      throw MongoConnectionException('TLS: ${Ssl.textOf(e)}');
    }
  }

  static const String _caFile = 'tlsCAFile';

  /// The `tlsCAFile`. Without one, the Mozilla roots and those of the system.
  @override
  void trust(TlsContext context, covariant MongoPoolSettings settings) {
    String? path = settings.mongo.tlsCAFile;
    if (path != null) return Ssl.trustFile(context, path, _caFile);
    context.trustBundled();
    try {
      context.trustSystem();
    } on TlsException {
      // the bundled ones are there
    }
  }

  @override
  PoolConnection connection(Pool pool, int slot, int? born, int last) =>
      MongoConnection(pool, slot, born, last);

  /// Only for a transaction that owns a connection. MongoDB has none: there, a
  /// transaction is a number in each command.
  @override
  PoolRequest relay(
    Asker asker,
    int kind,
    Uint8List statement,
    Uint8List? binary,
    Uint8List? tail,
    List<Object?> extra,
  ) => throw UnsupportedError('no connection has a transaction');

  @override
  PoolRequest rollback() =>
      throw UnsupportedError('no connection has a transaction');

  /// Never asked, as no connection calls `tellKey`: the server stops a command
  /// by itself when its connection closes.
  @override
  Future<Stopped> stop(StopJob job) async => Stopped.never;

  /// The text that `Pool.timedOut` of dox_io starts with.
  static const String _timeout = 'dox_mongo_driver: timeout';

  @override
  MongoException error(String text) => text.startsWith(_timeout)
      ? MongoTimeoutException(text)
      : MongoConnectionException(text);

  @override
  MongoException cancelled() => const MongoCancelledException();

  @override
  MongoException unreadable(Object why) => MongoException(
    'can not read the answer: '
    '${why is FormatException ? why.message : why}',
  );

  @override
  MongoException hungUp() => MongoConnectionException(
    'dox_mongo_driver: the server closed the connection',
  );

  @override
  MongoException talkError(int error) => MongoConnectionException(
    'dox_mongo_driver: error on the connection to the server: '
    '${c.errorText(error)}',
  );

  /// The warnings that this isolate gave.
  static final Set<String> _warned = <String>{};

  /// Says what was ignored in a connection string, one time.
  static void warn(List<String> warnings) {
    if (warnings.isEmpty) return;
    // When nobody reads stderr any more, the write is an error of [done], and
    // one that nobody hears would end the app.
    stderr.done.ignore();
    for (String warning in warnings) {
      if (_warned.add(warning)) stderr.writeln('[mongo] warning: $warning');
    }
  }
}
