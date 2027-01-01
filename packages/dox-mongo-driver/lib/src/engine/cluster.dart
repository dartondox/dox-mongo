import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_io/pool.dart';
import 'package:dox_mongo_driver/bson.dart';
import 'package:dox_mongo_driver/src/engine/command.dart';
import 'package:dox_mongo_driver/src/engine/driver.dart';
import 'package:dox_mongo_driver/src/engine/handshake.dart';
import 'package:dox_mongo_driver/src/engine/retry_rules.dart';
import 'package:dox_mongo_driver/src/engine/server.dart';
import 'package:dox_mongo_driver/src/engine/server_session.dart';
import 'package:dox_mongo_driver/src/engine/session_state.dart';
import 'package:dox_mongo_driver/src/engine/settings.dart';
import 'package:dox_mongo_driver/src/exceptions.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/topology/server_error.dart';
import 'package:dox_mongo_driver/src/topology/server_selector.dart';
import 'package:dox_mongo_driver/src/topology/server_state.dart';
import 'package:dox_mongo_driver/src/topology/topology.dart';
import 'package:dox_mongo_driver/src/topology/topology_watch.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// All servers of a client in this isolate. It picks the server for each
/// command, and sends a command again when that is safe.
///
/// What the servers are comes from the [TopologyWatch], one for the process.
final class Cluster extends WatchListener {
  /// [key]: see [WatchKey].
  Cluster.open(String this._key) {
    handle = mongo.openWatch(_key!, this);
  }

  /// With the [handle] of another isolate.
  Cluster.join(this.handle) {
    mongo.joinWatch(handle, this);
  }

  /// Of the watch, the same in all isolates.
  late final int handle;

  /// Null until the first news, when another isolate opened it.
  String? _key;

  /// The settings with the hosts of DNS. Null until the first news.
  MongoSettings? _settings;
  Topology? _topology;
  String? _lookupError;
  final Map<MongoHost, MongoServer> _servers = <MongoHost, MongoServer>{};

  Topology? get topology => _topology;
  WriteConcern? get writeConcern => _settings?.writeConcern;

  /// The time for one command. Right after the first answer.
  Duration requestTimeout = const Duration(seconds: 300);

  // ---- news ----

  /// The servers that had an error here, with the number of their news then. The
  /// watch does not know it yet, so its next news can be from before.
  final Map<MongoHost, int> _bad = <MongoHost, int>{};

  /// What the watch was told since its last news: one reason can end a hundred
  /// commands.
  final Set<(MongoHost, int, bool)> _told = <(MongoHost, int, bool)>{};

  /// For the tests: gets all news. Only with asserts on.
  static void Function(Cluster cluster, TopologyNews news)? onNews;

  bool _show(TopologyNews news) {
    onNews?.call(this, news);
    return true;
  }

  @override
  void news(Uint8List bytes) {
    TopologyNews news = TopologyNews.read(bytes);
    assert(_show(news));
    _key = news.key;
    _lookupError = news.lookupError;
    // those of a lookup come later
    MongoSettings? known = _settings;
    MongoSettings settings = known != null && known.key == news.settings.key
        ? known
        : news.settings;
    _settings = settings;
    int timeout = WatchKey.parse(news.key).timeout;
    Duration wait = settings.serverSelectionTimeout;
    Duration most = requestTimeout = Duration(microseconds: timeout);
    _waitTime = wait < most ? wait : most;
    _told.clear();
    Topology topology = news.topology;
    for (MapEntry<MongoHost, int> bad in _bad.entries.toList()) {
      ServerState? server = topology[bad.key];
      if (server == null || server.number > bad.value) {
        _bad.remove(bad.key);
      } else if (_servers[bad.key] case MongoServer old) {
        topology = topology.update(old.state);
      }
    }
    for (MongoHost host in _servers.keys.toList()) {
      if (topology[host] == null) _servers.remove(host)!.close();
    }
    for (ServerState server in topology.servers) {
      _servers[server.host] ??= MongoServer(
        this,
        MongoPoolSettings(settings, server.host, timeout: timeout),
        server,
      );
    }
    _know(topology);
    for (ServerState server in topology.servers) {
      if (server.isHung) _servers[server.host]!.interrupt();
    }
    _sendWaiting();
  }

  void _know(Topology topology) {
    _topology = topology;
    _sessionMinutes = topology.sessionMinutes ?? _sessionMinutes;
    for (ServerState server in topology.servers) {
      _servers[server.host]?.state = server;
    }
    _writable = null;
    _readable = null;
  }

  /// Tells the watch, and so all isolates. Here it counts at once: the next
  /// command must not go to the same server.
  void report(ServerError error) {
    Topology? topology = _topology;
    if (topology == null || isClosed) return;
    Topology? next = error.change(topology);
    if (next == null) return;
    // after the first error the state here has no number
    _bad[error.host] ??= topology[error.host]!.number;
    _know(next);
    if (_told.add((error.host, error.generation, error.clears))) {
      tell(WatchOrder.failed(error));
    }
  }

  /// After an error of the watch.
  static const Duration _reopen = Duration(seconds: 1);

  @override
  void ended(Object? error) {
    if (isClosed) return;
    if (error == null) return close();
    // the next watch has numbers of its own
    _bad.clear();
    _told.clear();
    Timer(_reopen, _openAgain);
  }

  void _openAgain() {
    if (isClosed) return;
    String? key = _key;
    key == null ? mongo.joinWatch(handle, this) : mongo.openWatch(key, this);
  }

  // ---- the server for a command ----

  static final Random _random = Random();

  /// The servers for a write, and for a read with the preference of the client.
  /// Null: nobody asked yet.
  List<MongoServer>? _writable;
  List<MongoServer>? _readable;

  List<MongoServer> _near(ReadPreference? preference) {
    MongoSettings settings = _settings!;
    return <MongoServer>[
      for (ServerState server in ServerSelector(
        heartbeat: settings.heartbeatFrequency,
        threshold: settings.localThreshold,
      ).near(_topology!, preference))
        _servers[server.host]!,
    ];
  }

  /// Null: there is none now. Throws when there can never be one.
  MongoServer? _pick(Command<Object?> command) {
    if (_topology == null) return null;
    bool isRead = command.concern.reads && !command.isInTransaction;
    List<MongoServer> servers = isRead
        ? _readable ??= _near(_settings!.readPreference)
        : _writable ??= _near(null);
    int count = servers.length;
    if (count < 2) return count == 0 ? null : servers.first;
    // the better one of two, so not all isolates take the same one
    int a = _random.nextInt(count);
    int b = _random.nextInt(count - 1);
    if (b >= a) b++;
    return servers[a].commands <= servers[b].commands ? servers[a] : servers[b];
  }

  /// What the writes can have that are split before they have a server.
  ServerLimits get limits {
    MongoServer? server =
        _servers[_topology?.primary?.host] ??
        (_servers.length == 1 ? _servers.values.first : null);
    return server == null ? ServerLimits.usual : server.limits;
  }

  // ---- commands ----

  static const MongoException _closed = MongoException('the client is closed');

  /// Runs [command].
  Future<R> run<R>(Command<R> command) {
    if (!isClosed) return runLast(command);
    command
      ..cluster = this
      ..end(_closed);
    return command.done.future;
  }

  /// Like [run]. It works also after [close], while a cursor waits for rows: to
  /// close that cursor.
  Future<R> runLast<R>(Command<R> command) {
    command.cluster = this;
    try {
      if (_isGone) throw _closed;
      if (command.isCancelled) throw mongo.driver.cancelled();
      SessionState? session = command.session;
      if (session != null && session.isOfApp) {
        session.check(this);
        if (command.retry != Retry.end) command.transaction = session.enter();
      }
    } on MongoException catch (e) {
      command.end(e);
      return command.done.future;
    }
    command.enlist();
    _send(command);
    return command.done.future;
  }

  /// The longest wait for an answer that the app does not need.
  static const Duration shortLimit = Duration(seconds: 5);

  /// Like [runLast], for a command that must not keep the app alive when the
  /// server hangs.
  Future<void> runShort(Command<Object?> command) {
    Timer limit = Timer.periodic(shortLimit, (_) {
      // without a connection, it waits for the other commands of the app
      if (command.conn != null) command.cancel();
    });
    return runLast(command).whenComplete(limit.cancel);
  }

  void _send(Command<Object?> command) {
    command.waits = false;
    try {
      MongoServer? server = command.onlyAt ?? _pick(command);
      if (server != null) return server.run(command);
    } on MongoException catch (e) {
      return _fail(command, e);
    }
    _wait(command);
  }

  /// It was sent and has an answer.
  void answered(Command<Object?> command) {
    command.server!.ended(command);
    _learn(command);
    MongoException? problem = command.problem;
    if (problem == null || !_handle(command, problem, null)) command.end();
  }

  /// It has an error: of the server, of the connection, or from before.
  void failed(Command<Object?> command, Object error, StackTrace? stack) {
    command.server!.ended(command);
    _learn(command);
    if (error is! MongoException) return command.end(error, stack);
    if (!_handle(command, error, stack)) _fail(command, error, stack);
  }

  /// The newest time of the replica set that a command saw.
  ClusterTime? clusterTime;

  void _learn(Command<Object?> command) {
    clusterTime = ClusterTime.newer(clusterTime, command.clusterTime);
    SessionState? session = command.session;
    if (session != null && session.isOfApp) {
      session.sawCluster(command.clusterTime);
      BsonTimestamp? operation = command.operationTime;
      if (operation != null) session.sawOperation(operation);
    }
    command.serverSession?.usedAt = mongo.now;
  }

  /// A primary that steps down refuses commands some milliseconds before it has
  /// another `topologyVersion`. By that version the error is an old one, so the
  /// server is still the primary here. The only retry must not go there too.
  static const Duration _stepPause = Duration(milliseconds: 100);

  /// Looks at [error]: what it says about the server, and if [command] goes out
  /// again. True: it does.
  bool _handle(
    Command<Object?> command,
    MongoException error,
    StackTrace? stack,
  ) {
    MongoServer server = command.server!;
    PoolConnection? sentOn = command.sentOn;
    bool isEarly = false;
    if (sentOn != null) {
      if (RetryRules.hasNoAnswer(error)) {
        command.serverSession?.isDirty = true;
      }
      if (!sentOn.isStale) {
        ServerError? bad = ServerError.of(
          server.host,
          error,
          command.topologyVersion,
          sentOn.generation,
        );
        if (bad != null) {
          report(bad);
          isEarly = bad.isState && server.state.kind != ServerKind.unknown;
        }
      }
    }
    if (isClosed || command.isCancelled || command.cancelled) return false;
    RetryRules rules = RetryRules(command, error, _settings!);
    if (!rules.canRetry) return false;
    command
      ..failure = rules.failure
      ..attempt += 1
      ..wasTried = command.wasTried || !rules.isOverload
      ..reset()
      ..waits = true;
    Duration pause = rules.pause;
    if (isEarly && pause < _stepPause) pause = _stepPause;
    // not now: the connection still works on the error
    pause == Duration.zero
        ? scheduleMicrotask(() => _again(command))
        : Timer(pause, () => _again(command));
    return true;
  }

  void _again(Command<Object?> command) {
    if (command.done.isCompleted) return;
    _isGone ? _fail(command, _closed) : _send(command);
  }

  /// The end of [command], with the error that says most.
  void _fail(
    Command<Object?> command,
    MongoException error, [
    StackTrace? stack,
  ]) => command.end(
    RetryRules(command, error, _settings).labeled,
    stack ?? StackTrace.current,
  );

  /// Ends [command], which waits.
  void drop(Command<Object?> command, MongoException error) {
    _waiting.remove(command);
    command.waits = false;
    command.end(error);
  }

  // ---- commands with no server ----

  final List<Command<Object?>> _waiting = <Command<Object?>>[];
  final Stopwatch _clock = Stopwatch()..start();

  /// Also keeps the isolate alive.
  Timer? _tick;

  /// The servers are asked again after this time, while a command waits.
  static const Duration _step = Duration(milliseconds: 500);

  /// How long a command waits for a server. The first news have the right one,
  /// and they come from this process.
  Duration _waitTime = const Duration(seconds: 30);

  void _wait(Command<Object?> command) {
    command
      ..waits = true
      ..waitsSince = _clock.elapsed;
    _waiting.add(command);
    if (_waiting.length == 1) tell(WatchOrder.check);
    _setTick();
  }

  void _setTick() {
    _tick?.cancel();
    _tick = null;
    if (_waiting.isEmpty) return;
    Duration next = _step;
    for (Command<Object?> command in _waiting) {
      Duration left = command.waitsSince + _waitTime - _clock.elapsed;
      if (left < next) next = left;
    }
    _tick = Timer(next.isNegative ? Duration.zero : next, _onTick);
  }

  void _onTick() {
    Duration now = _clock.elapsed;
    for (Command<Object?> command in _waiting.toList()) {
      if (now < command.waitsSince + _waitTime) continue;
      _waiting.remove(command);
      command.waits = false;
      _fail(command, MongoConnectionException(_whyNone(command)));
    }
    if (_waiting.isNotEmpty) tell(WatchOrder.check);
    _setTick();
  }

  void _sendWaiting() {
    if (_waiting.isEmpty) return;
    List<Command<Object?>> all = _waiting.toList();
    _waiting.clear();
    for (Command<Object?> command in all) {
      Duration since = command.waitsSince;
      _send(command);
      // the news did not help: it does not get more time
      if (command.waits) command.waitsSince = since;
    }
    _setTick();
  }

  /// What was seen of each server. It has no secret.
  String _whyNone(Command<Object?> command) {
    Topology? topology = _topology;
    ReadMode mode = command.concern.reads
        ? _settings?.readPreference.mode ?? ReadMode.primary
        : ReadMode.primary;
    String what = topology != null && topology.isReplicaSet
        ? switch (mode) {
            ReadMode.primary => 'no primary',
            _ => 'no server for readPreference=${mode.name}',
          }
        : 'no server';
    String wait = 'in ${_waitTime.inMilliseconds} ms';
    String servers = topology == null
        ? ''
        : topology.servers.isEmpty
        ? ': ${_lookupError ?? topology.wrong ?? 'no server is left'}'
        : ': ${topology.servers.join(', ')}';
    return '$what was found $wait$servers';
  }

  // ---- sessions ----

  final SessionPool _sessions = SessionPool();

  /// How long a session can be idle. The usual time, until a server says it.
  int _sessionMinutes = 30;

  /// [now]: on the clock of `Engine.now`.
  ServerSession takeSession(int now) => _sessions.take(now, _sessionMinutes);

  void giveSession(ServerSession session) =>
      _sessions.give(session, mongo.now, _sessionMinutes);

  /// The most sessions in one command.
  static const int _maxEnded = 10000;

  /// The server forgets them now, and not half an hour later.
  void _endSessions() {
    List<ServerSession> all = _sessions.takeAll();
    if (all.isEmpty || _topology == null) return;
    List<MongoServer> servers;
    try {
      servers = <MongoServer>[
        ..._near(null),
        ..._near(_settings!.readPreference),
      ];
    } on MongoException {
      // it can not work with these servers
      return;
    }
    if (servers.isEmpty) return;
    for (int i = 0; i < all.length; i += _maxEnded) {
      DocumentCommand command = DocumentCommand(Concern.none, null)
        ..hasSession = false
        ..onlyAt = servers.first
        ..start(
          'admin',
          'endSessions',
          BsonArray(<BsonValue>[
            for (ServerSession session in all.skip(i).take(_maxEnded))
              BsonDocument(<(String, BsonValue)>[
                ('id', BsonBinary(session.id, subtype: 4)),
              ]),
          ]),
        );
      enter();
      runShort(command).whenComplete(exit).ignore();
    }
  }

  // ---- the end ----

  /// The app closed it. Only [runLast] works then.
  bool isClosed = false;

  /// The pools are given back.
  bool _isGone = false;

  /// The cursors that wait for rows now, see [enter].
  int _fetches = 0;

  Timer? _limit;

  /// The longest time from [close] until the pools are given back.
  static const Duration _closeLimit = Duration(seconds: 5);

  /// A cursor waits for rows. The pools stay until [exit], so that the cursor
  /// can close on the server.
  void enter() => _fetches++;

  void exit() {
    if (--_fetches == 0 && isClosed) _leave();
  }

  @override
  void close() {
    if (isClosed) return;
    _endSessions();
    isClosed = true;
    for (Command<Object?> command in _waiting.toList()) {
      drop(command, _closed);
    }
    _setTick();
    _fetches == 0 ? _leave() : _limit = Timer(_closeLimit, _leave);
  }

  void _leave() {
    if (_isGone) return;
    _isGone = true;
    _limit?.cancel();
    for (MongoServer server in _servers.values) {
      server.close();
    }
    super.close();
  }
}
