import 'dart:math';

import 'package:dox_mongo_driver/src/dns/dns_lookup.dart';
import 'package:dox_mongo_driver/src/dns/dns_message.dart';
import 'package:dox_mongo_driver/src/dns/host_name.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:dox_mongo_driver/src/url/mongo_host.dart';
import 'package:dox_mongo_driver/src/url/mongo_settings.dart';
import 'package:dox_mongo_driver/src/url/mongo_url.dart';
import 'package:dox_mongo_driver/src/url/url_options.dart';

/// Gets the servers of a `mongodb+srv://` connection string from DNS, with the
/// rules of the MongoDB spec `initial-dns-seedlist-discovery`.
final class SrvResolver {
  /// [lookup]: only for tests. Null: the resolver of the OS.
  const SrvResolver([this._lookup]);

  final DnsLookup? _lookup;

  /// [settings] with its hosts. The same object when it needs no lookup.
  ///
  /// Throws a [MongoException] when DNS has no servers, does not answer in
  /// `serverSelectionTimeout`, or gives a host of another domain.
  Future<MongoSettings> resolve(MongoSettings settings) async {
    if (!settings.needsLookup) return settings;
    String name = settings.srvName!;
    DnsLookup lookup = _lookup ?? OsDnsLookup(settings.serverSelectionTimeout);
    // both at the same time
    Future<List<String>> texts = lookup.txt(name)..ignore();
    String service = '_${settings.srvService}._tcp.$name';
    List<MongoHost> hosts = _check(name, await lookup.srv(service));
    if (hosts.isEmpty) {
      throw MongoException('DNS has no SRV records for $service');
    }
    MongoSettings result = _withText(settings, hosts, await texts);
    MongoUrl.checkMaxHosts(settings.srvMaxHosts, result.replicaSet);
    return result;
  }

  static MongoSettings _withText(
    MongoSettings settings,
    List<MongoHost> hosts,
    List<String> texts,
  ) {
    int most = settings.srvMaxHosts;
    List<MongoHost> some = most == 0 || most >= hosts.length
        ? hosts
        : (hosts..shuffle(Random())).sublist(0, most);
    if (texts.isEmpty) return settings.resolved(hosts: some);
    if (texts.length > 1) {
      throw MongoException('DNS has more than one TXT record for the host');
    }
    try {
      UrlOptions options = UrlOptions(texts.first);
      // a record of an attacker could turn off TLS
      if (options.hasOther(const <String>[
        'authSource',
        'replicaSet',
        'loadBalanced',
      ])) {
        throw const MongoException(
          'only authSource, replicaSet and loadBalanced can be in it',
        );
      }
      // the connection string wins
      return settings.resolved(
        hosts: some,
        authSource: MongoUrl.readAuthSource(options),
        replicaSet: options.text('replicaSet'),
        loadBalanced:
            settings.loadBalanced ?? MongoUrl.readLoadBalanced(options),
        warnings: options.warnings,
      );
    } on MongoException catch (e) {
      throw MongoException('bad TXT record of the host: ${e.message}');
    }
  }

  /// Else an attacker who can change the DNS answers gets the connection, with
  /// a certificate that is right for that other host.
  static List<MongoHost> _check(String name, List<SrvRecord> records) {
    // a name with one or two parts is the domain
    List<String> labels = name.split('.');
    String domain = '.${labels.skip(labels.length < 3 ? 0 : 1).join('.')}';
    Set<MongoHost> hosts = <MongoHost>{};
    for (SrvRecord record in records) {
      String? host = HostName.normalize(record.target);
      if (host == null || record.port == 0) {
        throw const MongoException('DNS gave a host that is not valid');
      }
      if (!host.endsWith(domain)) {
        throw MongoException(
          'DNS gave the host $host, but it must end with $domain',
        );
      }
      hosts.add(MongoHost(host, record.port));
    }
    return hosts.toList();
  }
}
