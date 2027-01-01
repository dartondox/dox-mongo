import 'dart:convert';

import 'package:dox_io/pool.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';

/// The pool of one server. A replica set has one pool for each of its servers,
/// all with the same [mongo].
final class MongoPoolSettings extends PoolSettings {
  MongoPoolSettings(this.mongo, this.server, {required super.timeout})
    : super(
        host: server.host,
        port: server.port,
        max: mongo.maxPoolSize == 0 ? _noLimit : mongo.maxPoolSize,
        maxAge: 0,
        idle: mongo.maxIdleTime.inMicroseconds,
      );

  final MongoSettings mongo;
  final MongoHost server;

  /// For `maxPoolSize=0`. The system has fewer sockets than this.
  static const int _noLimit = 1 << 20;

  /// The connects at the same time, as in the spec
  /// `connection-monitoring-and-pooling`: a server that just started must not
  /// get a hundred logins at once.
  // the same for all pools, so it is not in the [key]
  @override
  int get maxConnecting => 2;

  @override
  String? get unixPath => server.isSocket ? host : null;

  @override
  bool get usesTls => mongo.tls && !server.isSocket;

  @override
  bool get checksTls => !mongo.tlsAllowInvalidCertificates;

  @override
  bool get anyName => mongo.tlsAllowInvalidHostnames;

  @override
  String connectError(Object why) => 'can not connect to $server: $why';

  @override
  String tlsError(Object why) => 'TLS to $server failed: $why';

  @override
  late final String key = jsonEncode(<Object>[
    mongo.key,
    server.host,
    server.port,
    timeout,
  ]);

  static MongoPoolSettings parse(String key) => switch (jsonDecode(key)) {
    [String mongo, String host, int port, int timeout] when timeout > 0 =>
      MongoPoolSettings(
        MongoSettings.fromKey(mongo),
        MongoHost(host, port),
        timeout: timeout,
      ),
    _ => throw const FormatException('bad settings of a pool'),
  };
}
