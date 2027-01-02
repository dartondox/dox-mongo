# Changelog

## 0.1.0-alpha.2

- Get the changes of a model with `watch()`, for example `Post().watch()`. Each event has the model and its `id`.
- Run code after the commit of a transaction with `Mongo.afterCommit()`. If the transaction stops, the code does not run.
- A field of a model can no longer have the name `watch`. Use a different name, and keep the name in the database with `@Field(name: 'watch')`.

## 0.1.0-alpha.1

- First version.
- Models with `@MongoModel`, embedded documents with `@Embedded`, and typed fields for queries.
- Find, change, count and delete documents with a query builder. If a value has the wrong type, the code does not compile.
- `save()` sends only the changed fields. If the document is gone, it throws a `ModelNotFoundException`.
- Pages with `paginate()`, large results with `cursor()`, and only some fields with `getAs()`. `jsonList()` of a codec makes these rows JSON.
- Indexes in the model, and `createIndexes()` to make them.
- Calculations with `sum`, `avg`, `min`, `max`, `groupBy` and `aggregate()`.
- Soft deletes, and hooks for the changes of a model.
- Transactions with `Mongo.transaction()`. All model queries in the function are a part of the transaction. If the transaction stops, the models get their old state back.
