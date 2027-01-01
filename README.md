# dox-mongo

MongoDB for [Dox](https://dartondox.dev). This is an alpha version: the API can change before the first stable version.

- `dox_mongo`: typed models and a query builder. Apps install this one.
- `dox_mongo_builder`: writes the code of the models. A dev dependency of the app.
- `dox_mongo_cache`: a cache store for `dox_cache`, with locks and sessions.
- `dox_mongo_driver`: the driver, in pure Dart on `dox_io`.
- `dox_mongo_queue`: keeps the jobs of `dox_queue` in MongoDB.
