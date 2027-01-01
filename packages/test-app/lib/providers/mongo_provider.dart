import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_test_app/config/mongo.dart';

/// Dox runs it in each isolate.
class MongoProvider extends DoxProvider {
  @override
  void setup() => Mongo.open(mongoConfig);

  @override
  void shutdown() => Mongo.close();
}
