/// The build_runner builder of dox_mongo: the code of the `@MongoModel()` and
/// `@Embedded()` classes of an app.
library;

import 'package:build/build.dart';
import 'package:dox_mongo_builder/src/generator.dart';
import 'package:source_gen/source_gen.dart';

/// Writes into the `.g.dart` part, next to the code of other builders.
Builder buildDoxMongo(BuilderOptions options) =>
    SharedPartBuilder(const <Generator>[DoxMongoGenerator()], 'dox_mongo');
