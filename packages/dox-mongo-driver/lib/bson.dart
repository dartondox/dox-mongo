/// BSON, the binary format of MongoDB.
///
/// - [BsonDocument] and the other [BsonValue]s: data with no model.
/// - [BsonWriter] and [BsonReader]: straight between BSON and your own
///   classes, with no document in between.
library;

export 'src/bson/bson.dart' hide BsonRaw;
