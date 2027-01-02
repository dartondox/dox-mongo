# Changelog

## 0.1.0-alpha.1

- First version.
- The `mongo` driver keeps the jobs and the failed jobs of `dox_queue` in MongoDB.
- The batch store keeps the batches of `Queue.batch()` in MongoDB.
- A job that you dispatch in `Mongo.transaction()` is a part of the transaction. Workers get it only after the commit.
- With `afterCommit: true`, a job for a different queue driver or a different connection waits for the commit.
- `MongoQueueProvider` sets up the driver, the batch store and `afterCommit` in each isolate.
