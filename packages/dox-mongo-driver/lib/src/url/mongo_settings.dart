import 'dart:convert';

import 'package:dox_mongo_driver/src/login/mongo_credential.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_url.dart';

/// All that a connection string says. It never changes.
///
/// It has no function and no open file, and [key] is all of it as text. So a
/// pool can give it to another isolate group.
final class MongoSettings {
  MongoSettings({
    required List<MongoHost> hosts,
    this.srvName,
    this.srvService = 'mongodb',
    this.srvMaxHosts = 0,
    this.user,
    this.password,
    this.database,
    this.authSource,
    this.replicaSet,
    this.directConnection = false,
    this.loadBalanced,
    this.tls = false,
    this.tlsCAFile,
    this.tlsAllowInvalidCertificates = false,
    this.tlsAllowInvalidHostnames = false,
    this.maxPoolSize = 100,
    this.maxIdleTime = Duration.zero,
    this.connectTimeout = const Duration(seconds: 10),
    this.serverSelectionTimeout = const Duration(seconds: 30),
    this.heartbeatFrequency = const Duration(seconds: 10),
    this.localThreshold = const Duration(milliseconds: 15),
    this.readPreference = const ReadPreference(),
    this.readConcernLevel,
    this.writeConcern = const WriteConcern(),
    this.retryWrites = true,
    this.retryReads = true,
    this.appName,
    List<String> warnings = const <String>[],
  }) : hosts = List<MongoHost>.unmodifiable(hosts),
       warnings = List<String>.unmodifiable(warnings);

  /// Reads `mongodb://` and `mongodb+srv://`. Throws a `MongoException` for a
  /// string that is not valid.
  ///
  /// One with `+srv` has no [hosts] yet, see `SrvResolver`.
  factory MongoSettings.fromUrl(String url) => MongoUrl(url).settings();

  /// The servers of the connection string, each one once. Empty while
  /// [needsLookup].
  final List<MongoHost> hosts;

  /// The name after `mongodb+srv://`. Null for `mongodb://`.
  final String? srvName;

  /// The service in the DNS name of the lookup.
  final String srvService;

  /// The most servers that a lookup gives. 0: all.
  final int srvMaxHosts;

  final String? user;

  /// Null when the connection string has only a user.
  final String? password;

  /// The default database, from the path of the connection string.
  final String? database;

  /// The option `authSource`. See [credential] for the database of the login.
  final String? authSource;

  final String? replicaSet;

  /// Talk only to the one host, and do not look for its replica set.
  final bool directConnection;

  /// Only false or null, as load balancers are not supported. Null: nothing
  /// said it, so DNS still can.
  final bool? loadBalanced;

  /// Also on for `mongodb+srv://`, when another option that starts with `tls`
  /// is there, and when the value of `tls` is not valid. Only a valid
  /// `tls=false` turns it off.
  final bool tls;

  /// A PEM file with the authorities to trust, in place of the public ones.
  final String? tlsCAFile;

  /// Not safe: anyone can play the server. Also set by `tlsInsecure`.
  final bool tlsAllowInvalidCertificates;

  /// Not safe, except with [tlsCAFile]: the certificate can be for another
  /// name. Also set by `tlsInsecure`.
  final bool tlsAllowInvalidHostnames;

  /// The most connections to each server. 0: no limit.
  final int maxPoolSize;

  /// A free connection closes after this time. Zero: never.
  final Duration maxIdleTime;

  /// Zero: no limit.
  final Duration connectTimeout;

  /// The longest wait for a server that can take the command.
  final Duration serverSelectionTimeout;

  /// The time between two checks of a server.
  final Duration heartbeatFrequency;

  /// Servers that answer at most this much later than the fastest one also get
  /// reads.
  final Duration localThreshold;

  final ReadPreference readPreference;

  /// Null: the default of the server.
  final String? readConcernLevel;

  final WriteConcern writeConcern;

  final bool retryWrites;
  final bool retryReads;

  /// The name of the app in the log of the server.
  final String? appName;

  /// Options that were ignored, and why. Show them to the developer. They have
  /// no text of the connection string, and are not in [key].
  final List<String> warnings;

  /// The [hosts] must come from DNS first.
  bool get needsLookup => srvName != null && hosts.isEmpty;

  /// Who logs in, and in which database. Null: no login.
  late final MongoCredential? credential = user == null
      ? null
      : MongoCredential(
          user: user!,
          password: password,
          source: authSource ?? database ?? 'admin',
        );

  /// The same settings with the answer of DNS. Only an option that the
  /// connection string does not have can come from there.
  MongoSettings resolved({
    required List<MongoHost> hosts,
    String? authSource,
    String? replicaSet,
    bool? loadBalanced,
    List<String> warnings = const <String>[],
  }) => MongoSettings(
    hosts: hosts,
    srvName: srvName,
    srvService: srvService,
    srvMaxHosts: srvMaxHosts,
    user: user,
    password: password,
    database: database,
    authSource: this.authSource ?? authSource,
    replicaSet: this.replicaSet ?? replicaSet,
    directConnection: directConnection,
    loadBalanced: this.loadBalanced ?? loadBalanced,
    tls: tls,
    tlsCAFile: tlsCAFile,
    tlsAllowInvalidCertificates: tlsAllowInvalidCertificates,
    tlsAllowInvalidHostnames: tlsAllowInvalidHostnames,
    maxPoolSize: maxPoolSize,
    maxIdleTime: maxIdleTime,
    connectTimeout: connectTimeout,
    serverSelectionTimeout: serverSelectionTimeout,
    heartbeatFrequency: heartbeatFrequency,
    localThreshold: localThreshold,
    readPreference: readPreference,
    readConcernLevel: readConcernLevel,
    writeConcern: writeConcern,
    retryWrites: retryWrites,
    retryReads: retryReads,
    appName: appName,
    warnings: <String>[...this.warnings, ...warnings],
  );

  /// All of it as text: the same settings have the same key. It has the
  /// password, so never log it. JSON has no zero byte, as the pools need it.
  late final String key = jsonEncode(<Object?>[
    <Object>[
      for (MongoHost host in hosts) ...<Object>[host.host, host.port],
    ],
    <Object?>[srvName, srvService, srvMaxHosts],
    <Object?>[user, password, database, authSource, replicaSet, appName],
    <Object?>[directConnection, loadBalanced, retryWrites, retryReads],
    <Object?>[
      tls,
      tlsCAFile,
      tlsAllowInvalidCertificates,
      tlsAllowInvalidHostnames,
    ],
    <Object>[
      maxPoolSize,
      maxIdleTime.inMilliseconds,
      connectTimeout.inMilliseconds,
      serverSelectionTimeout.inMilliseconds,
      heartbeatFrequency.inMilliseconds,
      localThreshold.inMilliseconds,
    ],
    <Object?>[
      readPreference.mode.name,
      readPreference.maxStaleness?.inMilliseconds,
      <Object>[
        for (List<ReadTag> tags in readPreference.tagSets)
          <String>[
            for (ReadTag tag in tags) ...<String>[tag.name, tag.value],
          ],
      ],
      readConcernLevel,
    ],
    <Object?>[
      writeConcern.nodes,
      writeConcern.tag,
      writeConcern.timeout?.inMilliseconds,
      writeConcern.journal,
    ],
  ]);

  /// Reads a [key]. Throws a [FormatException] when it is not one.
  factory MongoSettings.fromKey(String key) => switch (_json(key)) {
    [
      List<Object?> hosts,
      [String? srvName, String srvService, int srvMaxHosts],
      [
        String? user,
        String? password,
        String? database,
        String? authSource,
        String? replicaSet,
        String? appName,
      ],
      [
        bool directConnection,
        bool? loadBalanced,
        bool retryWrites,
        bool retryReads,
      ],
      [
        bool tls,
        String? tlsCAFile,
        bool tlsAllowInvalidCertificates,
        bool tlsAllowInvalidHostnames,
      ],
      [
        int maxPoolSize,
        int maxIdleTime,
        int connectTimeout,
        int serverSelectionTimeout,
        int heartbeatFrequency,
        int localThreshold,
      ],
      [
        String mode,
        int? maxStaleness,
        List<Object?> tagSets,
        String? readConcernLevel,
      ],
      [int? nodes, String? tag, int? writeTimeout, bool? journal],
    ] =>
      MongoSettings(
        hosts: <MongoHost>[
          for (int i = 0; i + 1 < hosts.length; i += 2)
            MongoHost(_as(hosts[i]), _as(hosts[i + 1])),
        ],
        srvName: srvName,
        srvService: srvService,
        srvMaxHosts: srvMaxHosts,
        user: user,
        password: password,
        database: database,
        authSource: authSource,
        replicaSet: replicaSet,
        directConnection: directConnection,
        loadBalanced: loadBalanced,
        tls: tls,
        tlsCAFile: tlsCAFile,
        tlsAllowInvalidCertificates: tlsAllowInvalidCertificates,
        tlsAllowInvalidHostnames: tlsAllowInvalidHostnames,
        maxPoolSize: maxPoolSize,
        maxIdleTime: Duration(milliseconds: maxIdleTime),
        connectTimeout: Duration(milliseconds: connectTimeout),
        serverSelectionTimeout: Duration(milliseconds: serverSelectionTimeout),
        heartbeatFrequency: Duration(milliseconds: heartbeatFrequency),
        localThreshold: Duration(milliseconds: localThreshold),
        readPreference: ReadPreference(
          mode: ReadMode.values.asNameMap()[mode] ?? _bad(),
          tagSets: List<List<ReadTag>>.unmodifiable(<List<ReadTag>>[
            for (Object? tags in tagSets) _tags(_as(tags)),
          ]),
          maxStaleness: _optional(maxStaleness),
        ),
        readConcernLevel: readConcernLevel,
        writeConcern: WriteConcern(
          nodes: nodes,
          tag: tag,
          timeout: _optional(writeTimeout),
          journal: journal,
        ),
        retryWrites: retryWrites,
        retryReads: retryReads,
        appName: appName,
      ),
    _ => _bad(),
  };

  static Never _bad() => throw const FormatException('bad settings');

  /// The error of [jsonDecode] shows the text, and so the password.
  static Object? _json(String key) {
    try {
      return jsonDecode(key);
    } on FormatException {
      _bad();
    }
  }

  static T _as<T>(Object? value) => value is T ? value : _bad();

  static Duration? _optional(int? milliseconds) =>
      milliseconds == null ? null : Duration(milliseconds: milliseconds);

  static List<ReadTag> _tags(List<Object?> texts) =>
      List<ReadTag>.unmodifiable(<ReadTag>[
        for (int i = 0; i + 1 < texts.length; i += 2)
          ReadTag(_as(texts[i]), _as(texts[i + 1])),
      ]);

  /// Only for people: the user and the password are hidden.
  @override
  String toString() {
    String login = user == null ? '' : '<hidden>:<hidden>@';
    String scheme = srvName == null ? 'mongodb' : 'mongodb+srv';
    return '$scheme://$login${srvName ?? hosts.join(',')}/${database ?? ''}';
  }
}
