import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dox_mongo_driver/src/dns/dns_message.dart';
import 'package:dox_mongo_driver/src/dns/posix_dns.dart';
import 'package:dox_mongo_driver/src/dns/windows_dns.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';

/// Asks DNS for the records that `dart:io` can not read. The tests have one
/// with no network.
abstract interface class DnsLookup {
  /// Empty when [name] has no SRV records. Throws a [MongoException] when DNS
  /// does not work.
  Future<List<SrvRecord>> srv(String name);

  /// Like [srv], for TXT.
  Future<List<String>> txt(String name);
}

/// The resolver of the OS, so the DNS settings of the system count.
///
/// Its calls block the thread. So each one is in an isolate of its own.
final class OsDnsLookup implements DnsLookup {
  const OsDnsLookup(this.limit);

  /// The longest wait for one answer. The isolate of a call that takes longer
  /// stays until the OS gives up.
  final Duration limit;

  @override
  Future<List<SrvRecord>> srv(String name) =>
      _limited(name, Isolate.run(_Question(name).srv));

  @override
  Future<List<String>> txt(String name) =>
      _limited(name, Isolate.run(_Question(name).txt));

  Future<T> _limited<T>(String name, Future<T> answer) async {
    try {
      return await answer.timeout(limit);
    } on TimeoutException {
      throw MongoException(
        'the DNS lookup of $name took longer than ${limit.inMilliseconds} ms',
      );
    } on MongoException catch (e) {
      throw MongoException('the DNS lookup of $name failed: ${e.message}');
    }
  }
}

/// What goes to the isolate.
final class _Question {
  const _Question(this._name);

  final String _name;

  List<SrvRecord> srv() => Platform.isWindows
      ? WindowsDns.srv(_name)
      : DnsMessage(PosixDns.ask(_name, DnsMessage.typeSrv)).srv();

  List<String> txt() => Platform.isWindows
      ? WindowsDns.txt(_name)
      : DnsMessage(PosixDns.ask(_name, DnsMessage.typeTxt)).txt();
}
