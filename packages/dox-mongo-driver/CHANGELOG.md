# Changelog

## 0.1.0-alpha.2

- Get the changes of a collection, a database or all databases with `watch()`. The `MongoChangeStream` gives typed events. It continues automatically after a connection error or a change of the primary.
- To continue after a restart of the app, give the `resumeToken` of the stream to the next `watch()`.
- Change streams have their own connection pool for each server, so they take no connection from the other commands.
- When the codec cannot read a row, the stream of a cursor now gives the rows before it, and then the error.

## 0.1.0-alpha.1

- First version.
- BSON: `BsonDocument`, `BsonReader`, `BsonWriter`, `ObjectId`, `Decimal128` and Extended JSON.
- Read the connection strings `mongodb://` and `mongodb+srv://`. An error or a warning never shows the password.
- Find the servers of `mongodb+srv://` with the DNS resolver of the operating system. Each server must be in the domain of the connection string.
- Log in with SCRAM-SHA-256.
- Connect to one server with `MongoClient`: TCP, Unix socket or TLS, MongoDB 7.0 or newer. All isolates share one connection pool.
- Connect to a replica set, also with `mongodb+srv://`. When the primary stops, the commands wait for the new primary. Each server has its own connection pool.
- Read from the secondaries with `readPreference`, `readPreferenceTags` and `maxStalenessSeconds`.
- Send a read or a write again after a connection error or a change of the primary. The server does a repeated write only one time.
- Run a transaction with `MongoClient.transaction`. To control each step, use `MongoClient.startSession`.
- Give a `session` to each method of a collection or a database. Each read in a session sees the writes before it.
- Read and write with `MongoCollection`, with documents or with a `BsonCodec` for your own classes. `MongoCursor` reads the rows in batches.
- All errors are subclasses of `MongoException`. To find a duplicate key, read `isDuplicateKey`.
- If a `bulkWrite` or an `insertMany` stops after a part of the writes, `MongoBulkException` shows the result of that part.
- Stop a command with a `MongoCancelToken`, or with the time limit `requestTimeout`.
