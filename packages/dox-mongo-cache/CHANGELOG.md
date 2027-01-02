# Changelog

## 0.1.0-alpha.1

- First version.
- `MongoCacheDriver` is a store for `dox_cache`. It keeps cache items, locks and sessions in a MongoDB collection.
- Register it with `Dox().cache.extend('mongo', MongoCacheDriverFactory(encrypter))`. The store options are `collection`, `connection`, `prefix` and `encrypt`.
- MongoDB deletes expired items automatically. The store makes the index for this.
