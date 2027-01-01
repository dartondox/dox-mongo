import 'dart:io';

import 'package:dox_mongo/dox_mongo.dart';

/// All isolates of the process share one pool, so `maxPoolSize` in the URL is
/// the limit of the process.
MongoConfig mongoConfig = MongoConfig(
  url: Platform.environment['MONGO_URL'] ?? 'mongodb://localhost:27017/blog',
);
