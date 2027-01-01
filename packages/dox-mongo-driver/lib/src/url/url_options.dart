import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/concerns.dart';
import 'package:dox_mongo_driver/src/url/percent.dart';

/// The options after the `?` of a connection string, or those of a TXT record.
///
/// A value that is not valid is ignored with a warning, as the spec wants. The
/// texts never have a part of the connection string: also a name of an option
/// can be a piece of a password.
final class UrlOptions {
  UrlOptions(String query) {
    int offset = 0;
    for (String pair in query.split('&')) {
      // `w=1;tls=true` and `w=1?tls=true` would lose an option
      if (pair.contains(_delimiters)) {
        throw MongoException(
          'the option at offset $offset of the connection options has a "?" or '
          'a ";" that is not percent-encoded',
        );
      }
      _add(pair, offset);
      offset += pair.length + 1;
    }
  }

  static final RegExp _delimiters = RegExp('[?;]');

  /// `w=1,tls=true`: with a wrong character between two options the connection
  /// would go out as plain text.
  static final RegExp _lostTls = RegExp('(tls|ssl)=', caseSensitive: false);

  /// What was ignored, and why.
  final List<String> warnings = <String>[];

  /// The key is the name in lower case.
  final Map<String, List<String>> _values = <String, List<String>>{};

  /// All names of the specs that this driver reads.
  static const List<String> _supported = <String>[
    'appName',
    'authMechanism',
    'authSource',
    'connectTimeoutMS',
    'directConnection',
    'heartbeatFrequencyMS',
    'journal',
    'loadBalanced',
    'localThresholdMS',
    'maxIdleTimeMS',
    'maxPoolSize',
    'maxStalenessSeconds',
    'readConcernLevel',
    'readPreference',
    'readPreferenceTags',
    'replicaSet',
    'retryReads',
    'retryWrites',
    'serverSelectionTimeoutMS',
    'srvMaxHosts',
    'srvServiceName',
    'ssl',
    'tls',
    'tlsAllowInvalidCertificates',
    'tlsAllowInvalidHostnames',
    'tlsCAFile',
    'tlsInsecure',
    'w',
    'wTimeoutMS',
  ];

  /// Names of the specs that this driver ignores. They are here so that the
  /// warning can say the name.
  static const List<String> _unsupported = <String>[
    'authMechanismProperties',
    'compressors',
    'enableOverloadRetargeting',
    'maxAdaptiveRetries',
    'maxConnecting',
    'minPoolSize',
    'proxyHost',
    'proxyPassword',
    'proxyPort',
    'proxyUsername',
    'serverMonitoringMode',
    'serverSelectionTryOnce',
    'socketTimeoutMS',
    'srvAllowedHostsSuffix',
    'timeoutMS',
    'tlsCertificateKeyFile',
    'tlsCertificateKeyFilePassword',
    'tlsDisableCertificateRevocationCheck',
    'tlsDisableOCSPEndpointCheck',
    'waitQueueTimeoutMS',
    'zlibCompressionLevel',
  ];

  static const String _oldTimeout = 'wtimeout';

  static final Map<String, String> _supportedNames = _byKey(_supported);
  static final Map<String, String> _unsupportedNames = _byKey(_unsupported);

  static Map<String, String> _byKey(List<String> names) => <String, String>{
    for (String name in names) name.toLowerCase(): name,
  };

  void _add(String pair, int offset) {
    if (pair.isEmpty) return;
    int at = pair.indexOf('=');
    if (at < 0) {
      throw MongoException(
        'the option at offset $offset of the connection options has no "="',
      );
    }
    String key = pair.substring(0, at).toLowerCase();
    String? name = _supportedNames[key] ?? _unsupportedNames[key];
    if (key == _oldTimeout) {
      name = _oldTimeout;
      warnings.add('the option wtimeout is deprecated, use wTimeoutMS');
    }
    if (name == null) {
      // also in [_values], as a TXT record can not have it
      String? near = _near(key);
      warnings.add(
        'unknown option at offset $offset of the connection options'
        '${near == null ? '' : '. Is it $near?'}',
      );
    } else if (_unsupportedNames.containsKey(key)) {
      warnings.add('the option $name is not supported');
    }
    if (pair.contains(_lostTls, at + 1)) {
      throw MongoException(
        'the value of the option ${name ?? 'at offset $offset'} has "tls=" or '
        '"ssl=" in it. Put a "&" between two options, or percent-encode the "="',
      );
    }
    String? value = Percent.decode(pair.substring(at + 1));
    if (value == null) {
      throw MongoException(
        'the value of the option ${name ?? 'at offset $offset'} has a "%" that '
        'is not percent-encoded',
      );
    }
    (_values[key] ??= <String>[]).add(value);
  }

  /// The option that the app can have meant with [key]. The unknown name can be a
  /// piece of a password, so only a name of our list goes to the warning.
  static String? _near(String key) {
    for (int limit = 1; limit <= 2; limit++) {
      for (MapEntry<String, String> option in _supportedNames.entries) {
        // `w` is near to each short name, and `ssl` is the old name of `tls`
        if (option.key == 'w' || option.key == 'ssl') continue;
        if (limit == 2 && option.key.length < 6) continue;
        if (_isNear(key, option.key, limit)) return option.value;
      }
    }
    return null;
  }

  /// At most [limit] letters are other, missing, too many, or two that changed
  /// places.
  static bool _isNear(String a, String b, int limit) {
    int i = 0;
    while (i < a.length && i < b.length && a[i] == b[i]) {
      i++;
    }
    String x = a.substring(i);
    String y = b.substring(i);
    if (x.isEmpty || y.isEmpty) return x.length + y.length <= limit;
    if (limit == 0) return false;
    int left = limit - 1;
    return _isNear(x.substring(1), y.substring(1), left) ||
        _isNear(x.substring(1), y, left) ||
        _isNear(x, y.substring(1), left) ||
        x.length > 1 &&
            y.length > 1 &&
            x[0] == y[1] &&
            x[1] == y[0] &&
            _isNear(x.substring(2), y.substring(2), left);
  }

  /// True when one of the options is not in [names].
  bool hasOther(List<String> names) {
    Set<String> keys = _byKey(names).keys.toSet();
    return !keys.containsAll(_values.keys);
  }

  /// True also when the value is not valid.
  bool has(String name) => _values.containsKey(name.toLowerCase());

  /// Every value of an option that can be there many times.
  List<String> all(String name) =>
      _values[name.toLowerCase()] ?? const <String>[];

  /// The first value, also an empty one.
  String? raw(String name) {
    List<String> values = all(name);
    if (values.isEmpty) return null;
    if (values.length > 1) {
      warnings.add('the option $name is there more than once');
    }
    return values.first;
  }

  /// An empty text is not valid.
  String? text(String name) {
    String? value = raw(name);
    return value == null || value.isNotEmpty ? value : ignore(name);
  }

  static final RegExp _digits = RegExp(r'^-?[0-9]+$');

  /// Reads an int of 32 bits, or up to [max].
  static int? readInt(String value, {int max = 0x7fffffff}) {
    int? number = _digits.hasMatch(value) ? int.tryParse(value) : null;
    return number == null || number > max ? null : number;
  }

  int? integer(String name, {int min = 0, int max = 0x7fffffff}) {
    String? value = raw(name);
    if (value == null) return null;
    int? number = readInt(value, max: max);
    return number == null || number < min ? ignore(name) : number;
  }

  /// No limit of 32 bits, but not so big that a [Duration] overflows.
  Duration? longMilliseconds(String name) =>
      _duration(integer(name, max: 0x7fffffffffffffff ~/ 1000));

  Duration? milliseconds(String name, {int min = 0}) =>
      _duration(integer(name, min: min));

  static Duration? _duration(int? milliseconds) =>
      milliseconds == null ? null : Duration(milliseconds: milliseconds);

  /// [old]: takes also the other words that the spec has for old apps.
  /// [bad]: what a bad value does, for the warning.
  bool? boolean(String name, {bool old = true, String bad = _ignored}) {
    String? value = raw(name);
    switch (value) {
      case null:
        return null;
      case 'true':
        return true;
      case 'false':
        return false;
      case '1' || 'yes' || 'y' || 't' when old:
        warnings.add('deprecated value for $name, use $name=true');
        return true;
      case '0' || '-1' || 'no' || 'n' || 'f' when old:
        warnings.add('deprecated value for $name, use $name=false');
        return false;
      default:
        return ignore(name, bad);
    }
  }

  /// `tls` and its old name `ssl`. Null: nothing says it.
  ///
  /// An app that wants TLS and has a typing error must not get a connection
  /// with no TLS. So only a valid `false` turns it off. A bad value, or another
  /// option for TLS, turns it on.
  bool? tls() {
    Set<String> values = <String>{...all('tls'), ...all('ssl')};
    if (values.length > 1) {
      throw const MongoException(
        'the options tls and ssl have different values',
      );
    }
    if (values.isEmpty) {
      return _values.keys.any(_isForTls) ? true : null;
    }
    String name = has('tls') ? 'tls' : 'ssl';
    return boolean(name, bad: 'TLS is on') ?? true;
  }

  static bool _isForTls(String key) => key.startsWith('tls');

  ReadMode? readMode() {
    String? value = raw('readPreference');
    return value == null
        ? null
        : ReadMode.values.asNameMap()[value] ?? ignore('readPreference');
  }

  List<List<ReadTag>> tagSets() {
    List<List<ReadTag>> sets = <List<ReadTag>>[];
    for (String value in all('readPreferenceTags')) {
      List<ReadTag>? tags = _tags(value);
      if (tags == null) {
        ignore('readPreferenceTags');
      } else {
        sets.add(List<ReadTag>.unmodifiable(tags));
      }
    }
    return List<List<ReadTag>>.unmodifiable(sets);
  }

  /// `dc:ny,rack:1`
  static List<ReadTag>? _tags(String value) {
    List<ReadTag> tags = <ReadTag>[];
    if (value.isEmpty) return tags;
    for (String part in value.split(',')) {
      int at = part.indexOf(':');
      if (at <= 0) return null;
      tags.add(ReadTag(part.substring(0, at), part.substring(at + 1)));
    }
    return tags;
  }

  /// A warning for a bad value. Null, so the default counts.
  Null ignore(String name, [String result = _ignored]) {
    warnings.add('the value of the option $name is not valid, so $result');
  }

  static const String _ignored = 'it is ignored';
}
