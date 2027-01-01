import 'package:dox_cache/dox_cache.dart';
import 'package:dox_mongo/dox_mongo.dart' show Mongo;

import 'mongo_cache_driver.dart';

/// Builds a [MongoCacheDriver]. Options: collection (default `cache`),
/// connection (the name of a `MongoConfig`, default the default connection),
/// prefix, encrypt (needs an encrypter).
///
/// ```
/// Dox().cache.extend(
///   'mongo',
///   MongoCacheDriverFactory(Dox().cache.config.encrypter),
/// );
/// ```
class MongoCacheDriverFactory implements CacheDriverFactory {
  const MongoCacheDriverFactory([
    this._encrypter,
    this._clock = const CacheClock(),
  ]);

  final CacheEncrypter? _encrypter;
  final CacheClock _clock;

  @override
  CacheDriver create(Map<String, dynamic> options) {
    return MongoCacheDriver(
      connection:
          options[MongoCacheDriver.connectionOption] as String? ??
          Mongo.defaultName,
      collection:
          options[MongoCacheDriver.collectionOption] as String? ??
          MongoCacheDriver.defaultCollection,
      prefix:
          options[CacheConstants.prefixOption] as String? ??
          CacheConstants.defaultPrefix,
      clock: _clock,
      encrypter: options[CacheConstants.encryptOption] == true
          ? _encrypter
          : null,
    );
  }
}
