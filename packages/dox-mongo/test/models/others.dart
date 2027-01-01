import 'dart:typed_data' as typed;

import 'package:dox_mongo/dox_mongo.dart';

import 'author.dart' as a;

part 'others.g.dart';

/// All other types, no timestamps, and the default name of the collection.
@MongoModel(timestamps: false)
class AllTypes extends AllTypesGenerator {
  @Field()
  bool? isGood;

  @Field()
  Decimal128? price;

  @Field()
  typed.Uint8List? bytes;

  @Field()
  BsonDocument? data;

  @Field()
  List<DateTime>? times;

  @Field()
  List<List<int>>? matrix;

  @Field()
  a.Author? writer;

  @Field()
  int count2 = 7;
}

@MongoModel(softDelete: true)
class Note extends NoteGenerator {
  @Field()
  String? text;

  @Field()
  int? rank;
}

@MongoModel(collection: 'hooked')
class Hooked extends HookedGenerator {
  @Field()
  String? name;

  final List<String> events = <String>[];

  /// A name that is taken stops the save.
  bool isUnique = false;

  /// A name that is taken gets a number.
  bool hasNumber = false;

  @override
  void onSaving() {
    events.add('saving');
    if (name == 'stop') throw const CancelModelEvent();
  }

  @override
  Future<void> onCreating() async {
    events.add('creating');
    name = name?.trim();
    if (isUnique && await where(HookedFields.name, name!).hasRows()) {
      throw const CancelModelEvent();
    }
    if (!hasNumber) return;
    String base = name!;
    for (int i = 1; await where(HookedFields.name, name!).hasRows(); i++) {
      name = '$base-$i';
    }
  }

  @override
  void onCreated() => events.add('created');

  @override
  void onUpdating() => events.add('updating');

  @override
  void onUpdated() => events.add('updated');

  @override
  void onSaved() => events.add('saved');

  @override
  void onDeleting() {
    events.add('deleting');
    if (name == 'keep') throw const CancelModelEvent();
  }

  @override
  void onDeleted() => events.add('deleted');
}

@MongoModel()
class Bag extends BagGenerator {
  @Field()
  List<BsonDocument>? items;
}

/// Each field has a default.
@MongoModel(timestamps: false)
class Counter extends CounterGenerator {
  @Field()
  String title = '';

  @Field()
  int views = 0;

  @Field()
  List<String> tags = <String>[];

  @Field()
  bool isOpen = true;
}
