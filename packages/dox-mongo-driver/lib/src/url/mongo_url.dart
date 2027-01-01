import 'dart:convert';
import 'dart:io';

import 'package:dox_mongo_driver/src/dns/host_name.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';
import 'package:dox_mongo_driver/src/url/percent.dart';
import 'package:dox_mongo_driver/src/url/url_options.dart';

/// Reads a connection string, with the rules of the MongoDB specs
/// `connection-string` and `uri-options`.
///
/// A password with a character that is not percent-encoded can end up in any
/// part. So no error has any text of the string, only the name of the part.
final class MongoUrl {
  /// Throws a [MongoException] when [url] has not the right form.
  factory MongoUrl(String url) {
    const String plain = 'mongodb://';
    const String srv = 'mongodb+srv://';
    bool isSrv = url.startsWith(srv);
    if (!isSrv && !url.startsWith(plain)) {
      throw _error('it must start with "$plain" or "$srv"');
    }
    String rest = url.substring(isSrv ? srv.length : plain.length);
    String query = '';
    // The last @ before the first slash ends the user. An earlier "?" is from
    // a password that is not encoded, and gives an error in the next parts.
    int at = rest.indexOf('?');
    if (at >= 0) {
      query = rest.substring(at + 1);
      rest = rest.substring(0, at);
    }
    String path = '';
    at = rest.indexOf('/');
    if (at >= 0) {
      path = rest.substring(at + 1);
      rest = rest.substring(0, at);
    }
    at = rest.lastIndexOf('@');
    // `user:12?x=1@host` would go to the host `user`, with a part of the
    // password as the port. With a user, an @ in an option is valid.
    if (at < 0 && query.contains('@')) throw _notEncoded();
    return MongoUrl._(
      isSrv,
      at < 0 ? null : rest.substring(0, at),
      rest.substring(at + 1),
      path,
      UrlOptions(query),
    );
  }

  MongoUrl._(this._isSrv, this._login, this._hosts, this._path, this._options);

  final bool _isSrv;
  final String? _login;
  final String _hosts;
  final String _path;
  final UrlOptions _options;

  static MongoException _error(String why) =>
      MongoException('bad connection string: $why');

  static MongoException _notEncoded() => _error(
    'the user, the password, the database and the options must be '
    'percent-encoded',
  );

  static String _decode(String text, String part) =>
      Percent.decode(text) ??
      (throw _error('$part must be percent-encoded (RFC 3986)'));

  MongoSettings settings() {
    (String, String?)? login = _readLogin();
    List<MongoHost> hosts = _readHosts();
    String? database = _readDatabase();
    bool direct = _options.boolean('directConnection') ?? false;
    if (direct && (_isSrv || hosts.length > 1)) {
      throw _error('directConnection=true needs "mongodb://" and one host');
    }
    _checkMechanism(hasUser: login != null);
    String? replicaSet = _options.text('replicaSet');
    bool? balanced = readLoadBalanced(_options);
    int srvMaxHosts = _readSrvMaxHosts(replicaSet);
    _checkTls();
    bool insecure = _options.boolean('tlsInsecure') ?? false;
    return MongoSettings(
      hosts: _isSrv ? const <MongoHost>[] : hosts,
      srvName: _isSrv ? hosts.first.host : null,
      srvService: _readSrvService(),
      srvMaxHosts: srvMaxHosts,
      user: login?.$1,
      password: login?.$2,
      database: database,
      authSource: readAuthSource(_options),
      replicaSet: replicaSet,
      directConnection: direct,
      loadBalanced: balanced,
      tls: _options.tls() ?? _isSrv,
      tlsCAFile: _options.text('tlsCAFile'),
      tlsAllowInvalidCertificates:
          _options.boolean('tlsAllowInvalidCertificates') ?? insecure,
      tlsAllowInvalidHostnames:
          _options.boolean('tlsAllowInvalidHostnames') ?? insecure,
      maxPoolSize: _options.integer('maxPoolSize') ?? 100,
      maxIdleTime: _options.milliseconds('maxIdleTimeMS') ?? Duration.zero,
      connectTimeout:
          _options.milliseconds('connectTimeoutMS') ??
          const Duration(seconds: 10),
      serverSelectionTimeout:
          _options.milliseconds('serverSelectionTimeoutMS', min: 1) ??
          const Duration(seconds: 30),
      heartbeatFrequency:
          _options.milliseconds('heartbeatFrequencyMS', min: 500) ??
          const Duration(seconds: 10),
      localThreshold:
          _options.milliseconds('localThresholdMS') ??
          const Duration(milliseconds: 15),
      readPreference: _readPreference(),
      readConcernLevel: _options.text('readConcernLevel'),
      writeConcern: _writeConcern(),
      retryWrites: _options.boolean('retryWrites') ?? true,
      retryReads: _options.boolean('retryReads') ?? true,
      appName: _appName(),
      warnings: _options.warnings,
    );
  }

  (String, String?)? _readLogin() {
    String? login = _login;
    if (login == null) return null;
    List<String> parts = login.split(':');
    if (login.contains('@') || parts.length > 2) {
      throw _error('the user and the password must be percent-encoded');
    }
    if (parts.first.isEmpty) throw _error('the user is empty');
    return (
      _decode(parts.first, 'the user'),
      parts.length == 1 ? null : _decode(parts[1], 'the password'),
    );
  }

  List<MongoHost> _readHosts() {
    List<String> parts = _hosts.split(',');
    if (!_isSrv) {
      return <MongoHost>{
        for (int i = 0; i < parts.length; i++) readHost(parts[i], i + 1),
      }.toList();
    }
    if (parts.length > 1) {
      throw _error('"mongodb+srv://" can have only one host');
    }
    if (_hosts.contains(':')) {
      throw _error('"mongodb+srv://" can not have a port');
    }
    String? name = HostName.normalize(_decode(_hosts, 'the host'));
    if (name == null) throw _error('the host is not a valid name');
    return <MongoHost>[MongoHost(name)];
  }

  /// Also `&`, `;` and `=`: options with no `/?`, and `tls=true` would be lost.
  static final RegExp _badInName = RegExp(
    r'[\x00-\x20\x7f"<>\\^`{|}\[\]@#%&;=]',
  );

  /// One host of a list, also of the list that a server gives. [number]: its
  /// place there, from 1.
  static MongoHost readHost(String text, int number) {
    String part = 'host $number';
    String host = text;
    String? port;
    if (text.startsWith('[')) {
      int end = text.indexOf(']');
      if (end < 0) throw _error('$part has no "]"');
      host = _decode(text.substring(1, end), part);
      String rest = text.substring(end + 1);
      if (rest.isNotEmpty) {
        if (!rest.startsWith(':')) throw _error('$part is not valid');
        port = rest.substring(1);
      }
      InternetAddress? address = InternetAddress.tryParse(host);
      if (address?.type != InternetAddressType.IPv6) {
        throw _error('$part is not an IPv6 address');
      }
      return MongoHost(address!.address, _port(port, part));
    }
    int at = text.indexOf(':');
    if (at >= 0) {
      host = text.substring(0, at);
      port = text.substring(at + 1);
    }
    host = _decode(host, part);
    if (host.contains('/')) {
      if (port != null || !host.endsWith('.sock') || host.contains('\x00')) {
        throw _error('$part: the path of a Unix socket must end with ".sock"');
      }
      return MongoHost.socket(host);
    }
    if (host.isEmpty) {
      throw _error(
        '$part is empty. The path of a Unix socket must be percent-encoded',
      );
    }
    if (host.contains(_badInName)) throw _error('$part is not a valid name');
    return MongoHost(host.toLowerCase(), _port(port, part));
  }

  static int _port(String? text, String part) {
    if (text == null) return MongoHost.defaultPort;
    int port = UrlOptions.readInt(text) ?? 0;
    if (port < 1 || port > 0xffff) {
      throw _error('the port of $part must be a number from 1 to 65535');
    }
    return port;
  }

  /// Nearly always the end of a password with a slash, then the wrong host would
  /// get the connection. Or options with no `?`, and `tls=true` would be lost.
  static final RegExp _rawInDatabase = RegExp('[@&=;]');

  static final RegExp _badInDatabase = RegExp(r'[/\\ "$\x00]');

  String? _readDatabase() {
    if (_path.isEmpty) return null;
    if (_path.contains(_rawInDatabase)) throw _notEncoded();
    String name = _decode(_path, 'the database');
    if (name.contains(_badInDatabase)) {
      throw _error(
        'the name of the database has a character that is not valid',
      );
    }
    return name;
  }

  /// The mechanisms of the auth spec that this driver does not have. Only these
  /// names can be in an error, never the text of the option.
  static const List<String> _otherMechanisms = <String>[
    'GSSAPI',
    'MONGODB-AWS',
    'MONGODB-CR',
    'MONGODB-OIDC',
    'MONGODB-X509',
    'PLAIN',
    'SCRAM-SHA-1',
  ];

  void _checkMechanism({required bool hasUser}) {
    String? value = _options.raw('authMechanism')?.toUpperCase();
    // some tools write DEFAULT, it is the same as no option
    if (value == null || value == 'DEFAULT') return;
    if (value != 'SCRAM-SHA-256') {
      int at = _otherMechanisms.indexOf(value);
      String name = at < 0 ? 'this one' : _otherMechanisms[at];
      throw _error(
        'authMechanism can only be SCRAM-SHA-256, $name is not supported',
      );
    }
    if (!hasUser) throw _error('authMechanism needs a user');
  }

  /// Also for a TXT record.
  static String? readAuthSource(UrlOptions options) {
    String? source = options.raw('authSource');
    if (source != null && source.isEmpty) {
      throw const MongoException('the option authSource is empty');
    }
    return source;
  }

  /// Also for a TXT record. Without an error, an app behind a load balancer
  /// would get strange answers: the connections go to different servers.
  static bool? readLoadBalanced(UrlOptions options) {
    bool? value = options.boolean('loadBalanced', old: false);
    if (value ?? false) {
      throw const MongoException('loadBalanced=true is not supported');
    }
    return value;
  }

  static const String _maxHosts = 'srvMaxHosts';
  static const String _service = 'srvServiceName';
  static const String _suffix = 'srvAllowedHostsSuffix';

  int _readSrvMaxHosts(String? replicaSet) {
    if (!_isSrv) {
      for (String name in const <String>[_maxHosts, _service, _suffix]) {
        if (_options.has(name)) {
          throw _error('the option $name needs "mongodb+srv://"');
        }
      }
    }
    int value = _options.integer(_maxHosts) ?? 0;
    checkMaxHosts(value, replicaSet);
    return value;
  }

  /// Also after a TXT record. A part of a replica set makes no sense: the
  /// driver finds all its members.
  static void checkMaxHosts(int maxHosts, String? replicaSet) {
    if (maxHosts > 0 && replicaSet != null) {
      throw const MongoException('srvMaxHosts can not be with replicaSet');
    }
  }

  /// RFC 6335, but longer names are allowed: 63 with the `_`.
  static final RegExp _serviceName = RegExp(
    r'^(?=.*[A-Za-z])[A-Za-z0-9]+(-[A-Za-z0-9]+)*$',
  );

  String _readSrvService() {
    String? name = _options.raw(_service);
    if (name == null) return 'mongodb';
    if (name.length > 62 || !_serviceName.hasMatch(name)) {
      _options.ignore(_service);
      return 'mongodb';
    }
    return name;
  }

  /// Only one of each group can be there, also with the value false.
  static const List<List<String>> _tlsGroups = <List<String>>[
    <String>[
      'tlsInsecure',
      'tlsAllowInvalidCertificates',
      'tlsDisableOCSPEndpointCheck',
      'tlsDisableCertificateRevocationCheck',
    ],
    <String>['tlsInsecure', 'tlsAllowInvalidHostnames'],
  ];

  void _checkTls() {
    for (List<String> group in _tlsGroups) {
      List<String> found = group.where(_options.has).toList();
      if (found.length > 1) {
        throw _error('${found[0]} and ${found[1]} can not be together');
      }
    }
  }

  ReadPreference _readPreference() {
    ReadMode mode = _options.readMode() ?? ReadMode.primary;
    List<List<ReadTag>> tagSets = _options.tagSets();
    const String name = 'maxStalenessSeconds';
    int? staleness = _options.integer(name, min: -1);
    if (staleness != null && staleness >= 0 && staleness < 90) {
      staleness = _options.ignore(name);
    }
    if (staleness == -1) staleness = null;
    if (mode == ReadMode.primary) {
      for (List<ReadTag> tags in tagSets) {
        if (tags.isNotEmpty) {
          throw _error('readPreferenceTags can not be with primary');
        }
      }
      if (staleness != null) throw _error('$name can not be with primary');
    }
    return ReadPreference(
      mode: mode,
      tagSets: tagSets,
      maxStaleness: staleness == null ? null : Duration(seconds: staleness),
    );
  }

  WriteConcern _writeConcern() {
    String? w = _options.text('w');
    int? nodes = w == null ? null : UrlOptions.readInt(w);
    if (nodes != null && nodes < 0) throw _error('w can not be negative');
    bool? journal = _options.boolean('journal');
    if (nodes == 0 && (journal ?? false)) {
      throw _error('w=0 can not be with journal=true');
    }
    return WriteConcern(
      nodes: nodes,
      tag: nodes == null ? w : null,
      timeout: _options.longMilliseconds(
        _options.has('wTimeoutMS') ? 'wTimeoutMS' : 'wtimeout',
      ),
      journal: journal,
    );
  }

  /// The server ends a connection with a longer name.
  String? _appName() {
    String? name = _options.text('appName');
    return name != null && utf8.encode(name).length > 128
        ? _options.ignore('appName')
        : name;
  }
}
