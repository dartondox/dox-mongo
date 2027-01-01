import 'package:dox_mongo_driver/src/dns/dns_lookup.dart';
import 'package:dox_mongo_driver/src/dns/dns_message.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';

/// Answers of DNS with no network.
final class FakeLookup implements DnsLookup {
  FakeLookup(
    this.records, {
    this.texts = const <String>[],
    this.broken = false,
  });

  final List<SrvRecord> records;
  final List<String> texts;

  /// The TXT lookup fails.
  final bool broken;

  /// The names that were asked.
  final List<String> asked = <String>[];

  @override
  Future<List<SrvRecord>> srv(String name) async {
    asked.add(name);
    return records;
  }

  @override
  Future<List<String>> txt(String name) async {
    asked.add(name);
    if (broken) throw const MongoException('TXT is broken');
    return texts;
  }
}
