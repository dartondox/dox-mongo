# Changelog

## Unreleased

- First version.
- Read the connection strings `mongodb://` and `mongodb+srv://`. An error or a warning never shows the password.
- Find the servers of `mongodb+srv://` with the DNS resolver of the operating system. Each server must be in the domain of the connection string.
- Log in with SCRAM-SHA-256.
- BSON: `BsonDocument`, `BsonReader`, `BsonWriter`, `ObjectId`, `Decimal128` and Extended JSON.
