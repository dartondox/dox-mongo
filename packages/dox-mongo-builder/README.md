# dox_mongo_builder

The builder for the models of [dox_mongo](https://pub.dev/packages/dox_mongo). It writes the code between BSON and your classes, and the typed fields for your queries.

An app needs it only for the build, so add it as a dev dependency:

```bash
dart pub add dox_mongo dev:dox_mongo_builder dev:build_runner
```

Add a `part` line to the file of the model:

```dart
import 'package:dox_mongo/dox_mongo.dart';

part 'post.g.dart';

@MongoModel(softDelete: true)
class Note extends NoteGenerator {
  @Field()
  String? text;
}
```

Then run the build:

```bash
dart run build_runner build
```

For `Note`, the build makes `NoteGenerator`, `NoteFields` and `NoteCodec`. For an `@Embedded()` class, it makes only the codec and the fields.

It works together with `dox_builder`. A model and a `@Dto()` class can be in the same file.
