# Changelog

## Unreleased

- First version.
- BSON: `BsonDocument`, `BsonReader`, `BsonWriter`, `ObjectId`, `Decimal128` and Extended JSON.
- Read the connection strings `mongodb://` and `mongodb+srv://`. An error or a warning never shows the password.
- Find the servers of `mongodb+srv://` with the DNS resolver of the operating system. Each server must be in the domain of the connection string.
- Log in with SCRAM-SHA-256.
- Connect to one server with `MongoClient`: TCP, Unix socket or TLS, MongoDB 7.0 or newer. All isolates share one connection pool.
- Read and write with `MongoCollection`, with documents or with a `BsonCodec` for your own classes. `MongoCursor` reads the rows in batches.
- All errors are subclasses of `MongoException`. To find a duplicate key, read `isDuplicateKey`.
- Stop a command with a `MongoCancelToken`, or with the time limit `requestTimeout`.
