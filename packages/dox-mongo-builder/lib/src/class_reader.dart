import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:build/build.dart';
import 'package:dox_mongo_builder/src/annotations.dart';
import 'package:dox_mongo_builder/src/model_error.dart';
import 'package:dox_mongo_builder/src/names.dart';
import 'package:dox_mongo_builder/src/value_type.dart';

/// One stored field of a class.
final class StoredField {
  const StoredField(
    this.name,
    this.stored,
    this.type, {
    this.isNullable = true,
    this.isHidden = false,
  });

  /// The name in Dart.
  final String name;

  /// The name in the database.
  final String stored;
  final ValueType type;
  final bool isNullable;
  final bool isHidden;

  /// The type in Dart, with its `?`.
  String get code => isNullable ? '${type.code}?' : type.code;

  /// `_id` is `id` in JSON, as in the model.
  String get jsonKey => stored == '_id' ? 'id' : stored;
}

/// One argument of the constructor of an embedded class.
final class Argument {
  const Argument(this.field, this.name, this.defaultCode);

  final StoredField field;

  /// Null for a positional one.
  final String? name;

  /// The default value as Dart code, or null.
  final String? defaultCode;
}

/// Checks a class and reads its fields. Each error names the element, so the
/// build shows the line.
final class ClassReader {
  ClassReader(this.element, this._buildStep);

  final ClassElement element;
  final BuildStep _buildStep;

  String get name => element.displayName;

  /// The checks for both annotations.
  void _checkClass(String annotation) {
    if (element.typeParameters.isNotEmpty) {
      throw ModelError(
        'The $annotation class $name can not have type parameters.',
        element: element,
      );
    }
    if (element.isAbstract) {
      throw ModelError(
        'The $annotation class $name can not be abstract.',
        element: element,
      );
    }
    String file = element.library.uri.pathSegments.last;
    String part = file.replaceFirst(RegExp(r'\.dart$'), '.g.dart');
    for (PartInclude include in element.library.firstFragment.partIncludes) {
      DirectiveUri uri = include.uri;
      if (uri is DirectiveUriWithRelativeUriString &&
          uri.relativeUriString.split('/').last == part) {
        return;
      }
    }
    throw ModelError(
      'The file of $name has no part for the generated code.',
      hint: "Add \"part '$part';\" after the imports of $file.",
      element: element,
    );
  }

  // ---- models ----

  Future<List<StoredField>> readModel({
    required bool timestamps,
    required bool softDelete,
  }) async {
    _checkClass('@MongoModel()');
    await _checkSuperclass();
    _checkConstructor();
    Set<String> taken = await _baseMembers(softDelete: softDelete);
    List<StoredField> fields = <StoredField>[
      const StoredField('id', '_id', ValueType.objectId),
    ];
    for (InterfaceElement each in <InterfaceElement>[
      for (InterfaceType mixin in element.mixins) mixin.element,
      element,
    ]) {
      for (FieldElement field in each.fields) {
        DartObject? annotation = Annotations.fieldOf(field);
        if (annotation == null) continue;
        _checkModelField(field, taken);
        fields.add(_read(field, annotation));
      }
    }
    if (timestamps) {
      fields
        ..add(const StoredField('createdAt', 'created_at', ValueType.dateTime))
        ..add(const StoredField('updatedAt', 'updated_at', ValueType.dateTime));
    }
    if (softDelete) {
      fields.add(
        const StoredField('deletedAt', 'deleted_at', ValueType.dateTime),
      );
    }
    _checkNames(fields);
    return fields;
  }

  Future<void> _checkSuperclass() async {
    AstNode? node = await _buildStep.resolver.astNodeFor(element.firstFragment);
    // the class does not exist yet, so only the text has it
    String? above = node is ClassDeclaration
        ? node.extendsClause?.superclass.name.lexeme
        : null;
    if (above == '${name}Generator') return;
    throw ModelError(
      'The @MongoModel() class $name must extend ${name}Generator.',
      hint: 'Write "class $name extends ${name}Generator".',
      element: element,
    );
  }

  void _checkConstructor() {
    ConstructorElement? constructor = element.unnamedConstructor;
    bool isGood =
        constructor != null &&
        !constructor.formalParameters.any(
          (FormalParameterElement each) => each.isRequired,
        );
    if (isGood) return;
    throw ModelError(
      'The @MongoModel() class $name needs a constructor with no required '
      'parameters: queries make objects with $name().',
      element: element,
    );
  }

  void _checkModelField(FieldElement field, Set<String> taken) {
    String name = field.displayName;
    String? problem;
    if (taken.contains(name)) {
      throw ModelError(
        'The field "$name" has the name of a member of the model class.',
        hint:
            'Give it another name, and keep the one in the database: '
            '@Field(name: ${Names.literal(Names.snakeCase(name))}).',
        element: field,
      );
    }
    if (field.isPrivate) problem = 'can not be private';
    if (field.isStatic) problem = 'can not be static';
    if (field.isFinal || field.isConst) problem = 'can not be final';
    if (!field.isOriginDeclaration) problem = 'must be a field, not a getter';
    if (field.isLate && !field.hasInitializer) {
      problem = 'can not be late: use a type with "?", or give it a value';
    }
    if (problem == null) return;
    throw ModelError('The @Field() "$name" $problem.', element: field);
  }

  /// The members of the class that a model extends.
  Future<Set<String>> _baseMembers({required bool softDelete}) async {
    LibraryElement library = await _buildStep.resolver.libraryFor(
      AssetId('dox_mongo', 'lib/src/model.dart'),
    );
    Set<String> names = <String>{};
    for (InterfaceElement? base in <InterfaceElement?>[
      library.getClass('Model'),
      if (softDelete) library.getMixin('SoftDeletes'),
    ]) {
      if (base == null) continue;
      for (InterfaceElement each in <InterfaceElement>[
        base,
        for (InterfaceType above in base.allSupertypes) above.element,
      ]) {
        names
          ..addAll(each.methods.map(_nameOf))
          ..addAll(each.getters.map(_nameOf));
      }
    }
    return names;
  }

  static String _nameOf(Element element) => element.displayName;

  // ---- embedded ----

  List<StoredField> readEmbedded() {
    _checkClass('@Embedded()');
    List<StoredField> fields = <StoredField>[];
    for (FieldElement field in Annotations.embeddedFields(element)) {
      String name = field.displayName;
      if (name.startsWith(r'$') ||
          const <String>{'hashCode', 'runtimeType'}.contains(name)) {
        throw ModelError(
          'The field "$name" can not be stored: PostFields has this name.',
          element: field,
        );
      }
      fields.add(_read(field, Annotations.fieldOf(field)));
    }
    if (fields.isEmpty) {
      throw ModelError(
        'The @Embedded() class $name has no public fields.',
        element: element,
      );
    }
    _checkNames(fields);
    return fields;
  }

  /// The constructor arguments for [fields]. The other fields are set after it.
  List<Argument> readArguments(List<StoredField> fields) {
    ConstructorElement? constructor = element.unnamedConstructor;
    if (constructor == null) {
      throw ModelError(
        'The @Embedded() class $name needs a constructor with no name.',
        element: element,
      );
    }
    Map<String, StoredField> byName = <String, StoredField>{
      for (StoredField field in fields) field.name: field,
    };
    List<Argument> arguments = <Argument>[];
    for (FormalParameterElement parameter in constructor.formalParameters) {
      StoredField? field = byName.remove(parameter.displayName);
      if (field == null) {
        if (!parameter.isRequired && parameter.isNamed) continue;
        throw ModelError(
          'The parameter "${parameter.displayName}" of $name() is not a '
          'public field of the class.',
          element: parameter,
        );
      }
      arguments.add(
        Argument(
          field,
          parameter.isNamed ? parameter.displayName : null,
          parameter.defaultValueCode,
        ),
      );
    }
    for (FieldElement field in Annotations.embeddedFields(element)) {
      if (!byName.containsKey(field.displayName)) continue;
      if (field.setter == null) {
        throw ModelError(
          'The final field "${field.displayName}" is not in the constructor '
          'of $name, so it can not be read.',
          element: field,
        );
      }
    }
    return arguments;
  }

  // ---- both ----

  StoredField _read(FieldElement field, DartObject? annotation) {
    String? given = annotation?.getField('name')?.toStringValue();
    String stored = given ?? Names.snakeCase(field.displayName);
    // a query would read such a name as a path or an operator
    if (stored.isEmpty ||
        stored.startsWith(r'$') ||
        stored.contains('.') ||
        stored.contains('\u0000')) {
      throw ModelError(
        'The stored name "$stored" of the field "${field.displayName}" is not '
        r'valid. It can not be empty, start with "$" or have a ".".',
        element: field,
      );
    }
    return StoredField(
      field.displayName,
      stored,
      ValueType.of(field, element.library),
      isNullable: field.type.nullabilitySuffix == NullabilitySuffix.question,
      isHidden: annotation?.getField('hidden')?.toBoolValue() ?? false,
    );
  }

  void _checkNames(List<StoredField> fields) {
    Map<String, StoredField> seen = <String, StoredField>{};
    for (StoredField field in fields) {
      StoredField? other = seen[field.jsonKey];
      if (other != null) {
        throw ModelError(
          'The fields "${other.name}" and "${field.name}" of $name have the '
          'same stored name "${field.jsonKey}".',
          hint: 'Give one of them another name with @Field(name: ...).',
          element: element.getField(field.name) ?? element,
        );
      }
      seen[field.jsonKey] = field;
    }
  }
}
