import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:source_gen/source_gen.dart';

/// Finds the annotations of dox_mongo. By their address, so this package does
/// not need dox_mongo.
abstract final class Annotations {
  static const String _home = 'package:dox_mongo/src/annotations.dart';

  static const TypeChecker model = TypeChecker.fromUrl('$_home#MongoModel');
  static const TypeChecker embedded = TypeChecker.fromUrl('$_home#Embedded');
  static const TypeChecker field = TypeChecker.fromUrl('$_home#Field');

  /// The annotation of Dox that writes JSON code for the class, eg. `@Dto()`, or
  /// null.
  static String? jsonOf(ClassElement element) {
    for (ElementAnnotation each in element.metadata.annotations) {
      Element? type = each.computeConstantValue()?.type?.element;
      String? name = type?.name;
      if ((name == 'Serialize' || name == 'Dto') &&
          '${type!.library?.uri}'.startsWith('package:dox_')) {
        return '@$name()';
      }
    }
    return null;
  }

  /// The `@Field()` of [element], or null.
  static DartObject? fieldOf(FieldElement element) =>
      field.firstAnnotationOfExact(element);

  /// The fields of an `@Embedded()` class that are stored, also those of the
  /// classes above it.
  static List<FieldElement> embeddedFields(InterfaceElement element) =>
      <FieldElement>[
        for (InterfaceElement each in <InterfaceElement>[
          element,
          for (InterfaceType above in element.allSupertypes) above.element,
        ])
          for (FieldElement field in each.fields)
            if (field.isOriginDeclaration &&
                !field.isStatic &&
                !field.isPrivate &&
                !field.isAbstract)
              field,
      ];
}
