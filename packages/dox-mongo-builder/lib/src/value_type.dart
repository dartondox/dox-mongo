import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dox_mongo_builder/src/annotations.dart';
import 'package:dox_mongo_builder/src/model_error.dart';
import 'package:dox_mongo_builder/src/names.dart';

/// How the values of one field are read, written and compared.
final class ValueType {
  const ValueType._(
    this.code,
    this.codec, {
    this.method,
    this.jsonMethod,
    this.isFixed = true,
    this.paths,
  });

  /// The Dart type with no `?`, eg. `List<String>`.
  final String code;

  /// The codec, with no `const`, eg. `ListCodec<String>(StringCodec())`.
  final String codec;

  /// The end of `readX` and `writeX` of the driver, eg. `String`. Null: the
  /// [codec] does it.
  final String? method;

  /// The method of JsonWriter that also takes null, eg. `string`.
  final String? jsonMethod;

  /// A value can not change in place, so a saved one needs no copy.
  final bool isFixed;

  /// The class with the fields of an embedded document, eg. `AuthorFields`.
  final String? paths;

  static const String _driver = 'package:dox_mongo_driver/';

  static const Map<String, ValueType> _core = <String, ValueType>{
    'String': ValueType._(
      'String',
      'StringCodec()',
      method: 'String',
      jsonMethod: 'string',
    ),
    'int': ValueType._(
      'int',
      'IntCodec()',
      method: 'Int',
      jsonMethod: 'integer',
    ),
    'double': ValueType._(
      'double',
      'DoubleCodec()',
      method: 'Double',
      jsonMethod: 'value',
    ),
    'bool': ValueType._(
      'bool',
      'BoolCodec()',
      method: 'Bool',
      jsonMethod: 'boolean',
    ),
    'DateTime': ValueType._(
      'DateTime',
      'DateTimeCodec()',
      method: 'DateTime',
      jsonMethod: 'dateTime',
    ),
  };

  static const Map<String, ValueType> _bson = <String, ValueType>{
    'ObjectId': ValueType._('ObjectId', 'ObjectIdCodec()', method: 'ObjectId'),
    'Decimal128': ValueType._(
      'Decimal128',
      'DecimalCodec()',
      method: 'Decimal',
    ),
    'BsonDocument': ValueType._(
      'BsonDocument',
      'DocumentCodec()',
      isFixed: false,
    ),
  };

  static const ValueType objectId = ValueType._(
    'ObjectId',
    'ObjectIdCodec()',
    method: 'ObjectId',
  );

  static const ValueType dateTime = ValueType._(
    'DateTime',
    'DateTimeCodec()',
    method: 'DateTime',
    jsonMethod: 'dateTime',
  );

  /// The type of [field] in [library].
  static ValueType of(FieldElement field, LibraryElement library) =>
      _read(field.type, field, library);

  static ValueType _read(
    DartType type,
    FieldElement field,
    LibraryElement library,
  ) {
    if (type is InvalidType) {
      throw ModelError(
        'The type of the field "${field.displayName}" is not known.',
        hint:
            'Import it. A class that a builder writes can not be the type of '
            'a field.',
        element: field,
      );
    }
    if (type is! InterfaceType) throw _unsupported(type, field);
    InterfaceElement element = type.element;
    String name = element.displayName;
    String home = '${element.library.uri}';
    ValueType? simple = switch (home) {
      'dart:core' => _core[name],
      'dart:typed_data' when name == 'Uint8List' => ValueType._(
        '${_prefixOf(element, field, library)}Uint8List',
        'BinaryCodec()',
        isFixed: false,
      ),
      _ when home.startsWith(_driver) => _bson[name],
      _ => null,
    };
    if (simple != null) return simple;
    if (type.isDartCoreList) {
      DartType item = type.typeArguments.single;
      if (item.nullabilitySuffix == NullabilitySuffix.question) {
        throw ModelError(
          'The list "${field.displayName}" can not have null items.',
          hint: 'Use List<${item.getDisplayString().replaceAll('?', '')}>.',
          element: field,
        );
      }
      return _list(_read(item, field, library));
    }
    if (element is EnumElement) {
      String prefix = _prefixOf(element, field, library);
      return ValueType._(
        '$prefix$name',
        'EnumCodec<$prefix$name>($prefix$name.values)',
      );
    }
    if (element is ClassElement &&
        Annotations.embedded.hasAnnotationOf(element)) {
      String prefix = _prefixOf(element, field, library);
      _checkVisible(element, field, library);
      return ValueType._(
        '$prefix$name',
        '$prefix${name}Codec()',
        isFixed: isFixedClass(element),
        paths: '$prefix${name}Fields',
      );
    }
    throw _unsupported(type, field);
  }

  static ValueType _list(ValueType item) {
    String? paths = item.paths;
    return ValueType._(
      'List<${item.code}>',
      'ListCodec<${item.code}>(${item.codec})',
      isFixed: false,
      // no class for a list in a list
      paths: paths == null || item.code.startsWith('List<')
          ? null
          : paths.replaceFirst(RegExp(r'Fields$'), 'ListFields'),
    );
  }

  /// The prefix of [element] in [library], eg. `o.`, or empty. An error when
  /// [library] does not see it: [field] can be of a class in another file.
  static String _prefixOf(
    Element element,
    FieldElement field,
    LibraryElement library,
  ) {
    if (element.library == library) return '';
    LibraryImport? import = Names.importOf(element, library);
    if (import == null) {
      throw ModelError(
        'The type ${element.displayName} of the field "${field.displayName}" '
        'is not imported in ${library.uri}.',
        hint: "Add \"import '${element.library!.uri}';\" to that file.",
        element: field,
      );
    }
    String? prefix = import.prefix?.element.name;
    return prefix == null ? '' : '$prefix.';
  }

  /// The generated classes of [element] have other names than [element]: a
  /// `show` hides them.
  static void _checkVisible(
    InterfaceElement element,
    FieldElement field,
    LibraryElement library,
  ) {
    LibraryImport? import = Names.importOf(element, library);
    if (import == null) return;
    String name = element.displayName;
    for (String needed in <String>[
      '${name}Codec',
      '${name}Fields',
      '${name}ListFields',
    ]) {
      if (Names.isVisible(import, library, element.library, needed)) continue;
      throw ModelError(
        'The import of $name hides the generated class $needed.',
        hint:
            'In ${library.uri}, import the file of $name with no "show" and no '
            '"hide": import \'${element.library.uri}\';',
        element: field,
      );
    }
  }

  /// True when the objects of an `@Embedded()` class can not change in place.
  static bool isFixedClass(InterfaceElement element) =>
      _isFixed(element, <InterfaceElement>{});

  /// All fields are final, and their values can not change in place.
  static bool _isFixed(InterfaceElement element, Set<InterfaceElement> seen) {
    // a class in itself: the other fields decide
    if (!seen.add(element)) return true;
    for (FieldElement field in Annotations.embeddedFields(element)) {
      if (!field.isFinal) return false;
      DartType type = field.type;
      if (type is! InterfaceType) return false;
      InterfaceElement inner = type.element;
      if (type.isDartCoreList ||
          inner.displayName == 'Uint8List' ||
          inner.displayName == 'BsonDocument') {
        return false;
      }
      if (Annotations.embedded.hasAnnotationOf(inner) &&
          !_isFixed(inner, seen)) {
        return false;
      }
    }
    return true;
  }

  static ModelError _unsupported(
    DartType type,
    FieldElement field,
  ) => ModelError(
    'The type ${type.getDisplayString()} of the field "${field.displayName}" '
    'is not supported.',
    hint:
        'Use String, int, double, bool, DateTime, ObjectId, Decimal128, '
        'Uint8List, an enum, an @Embedded() class, a List of them, or '
        'BsonDocument for data of any form.',
    element: field,
  );
}
