import 'package:dox_cache/dox_cache.dart';

import 'mongo_cache_driver.dart';

/// Lock kept as a document of the cache collection. Works across servers.
class MongoCacheLock extends CacheLock {
  MongoCacheLock(this._driver, super.name, super.ttl, [super.owner]);

  final MongoCacheDriver _driver;

  @override
  Future<bool> get() => _driver.acquireLock(name, owner, ttl);

  @override
  Future<bool> release() => _driver.releaseLock(name, owner);

  @override
  Future<bool> forceRelease() => _driver.forceReleaseLock(name);
}
