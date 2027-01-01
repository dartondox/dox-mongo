import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:build/build.dart';
import 'package:dox_mongo_builder/src/annotations.dart';
import 'package:dox_mongo_builder/src/class_reader.dart';
import 'package:dox_mongo_builder/src/embedded_writer.dart';
import 'package:dox_mongo_builder/src/model_writer.dart';
import 'package:dox_mongo_builder/src/model_error.dart';
import 'package:dox_mongo_builder/src/names.dart';
import 'package:dox_mongo_builder/src/value_type.dart';
import 'package:source_gen/source_gen.dart';

/// The code of all `@MongoModel()` and `@Embedded()` classes of a file.
final class DoxMongoGenerator extends Generator {
  const DoxMongoGenerator();

  @override
  Future<String?> generate(LibraryReader library, BuildStep buildStep) async {
    StringBuffer out = StringBuffer();
    for (Element element in library.allElements) {
      DartObject? model = Annotations.model.firstAnnotationOfExact(element);
      if (model != null) {
        out.write(
          await _model(_class(element, '@MongoModel()'), model, buildStep),
        );
      } else if (Annotations.embedded.hasAnnotationOfExact(element)) {
        ClassReader reader = ClassReader(
          _class(element, '@Embedded()'),
          buildStep,
        );
        List<StoredField> fields = await reader.readEmbedded();
        out.write(
          EmbeddedWriter(
            reader.name,
            fields,
            await reader.readArguments(fields),
            isFixed: ValueType.isFixedClass(reader.element),
          ).write(),
        );
      }
    }
    return out.isEmpty ? null : '// ignore_for_file: type=lint\n\n$out';
  }

  static ClassElement _class(Element element, String annotation) {
    if (element is ClassElement) return element;
    throw ModelError('$annotation can only be on a class.', element: element);
  }

  static Future<String> _model(
    ClassElement element,
    DartObject annotation,
    BuildStep buildStep,
  ) async {
    ClassReader reader = ClassReader(element, buildStep);
    bool timestamps = annotation.getField('timestamps')!.toBoolValue()!;
    bool softDelete = annotation.getField('softDelete')!.toBoolValue()!;
    String collection =
        annotation.getField('collection')!.toStringValue() ??
        Names.snakeCase(reader.name);
    if (collection.isEmpty ||
        collection.contains(r'$') ||
        collection.contains('\u0000')) {
      throw ModelError(
        'The collection name "$collection" is not valid.',
        element: element,
      );
    }
    return ModelWriter(
      reader.name,
      await reader.readModel(timestamps: timestamps, softDelete: softDelete),
      collection: collection,
      timestamps: timestamps,
      softDelete: softDelete,
    ).write();
  }
}
