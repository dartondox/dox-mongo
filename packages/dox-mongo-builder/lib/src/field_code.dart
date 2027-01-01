import 'package:dox_mongo_builder/src/class_reader.dart';
import 'package:dox_mongo_builder/src/names.dart';
import 'package:dox_mongo_builder/src/value_type.dart';

/// The code for one field that models and embedded classes both have.
abstract final class FieldCode {
  /// The names of [fields] for `nextField()`.
  static String names(List<StoredField> fields) =>
      'static final BsonFields _names = BsonFields(const <String>['
      '${fields.map(_literal).join(', ')}]);\n';

  static String _literal(StoredField field) => Names.literal(field.stored);

  /// Reads a value that is not null.
  static String read(ValueType type) => type.method == null
      ? 'const ${type.codec}.readValue(reader)'
      : 'reader.read${type.method}()';

  /// Writes the field of [object] when it is not null.
  static String write(StoredField field, String object) {
    String name = Names.literal(field.stored);
    String value = field.isNullable ? 'v' : '$object.${field.name}';
    String call = field.type.method == null
        ? 'const ${field.type.codec}.writeValue(writer, $name, $value);'
        : 'writer.write${field.type.method}($name, $value);';
    if (!field.isNullable) return '$call\n';
    return 'if ($object.${field.name} case ${field.type.code} v) $call\n';
  }

  /// A value that a change in place of [value] does not change.
  static String copy(StoredField field, String value) {
    if (field.type.isFixed) return value;
    String method = field.isNullable ? 'copyOrNull' : 'copy';
    return 'const ${field.type.codec}.$method($value)';
  }

  /// `writeJson()` for the fields of [object].
  static String json(List<StoredField> fields, String object) {
    StringBuffer out = StringBuffer('writer.startObject();\n');
    for (StoredField field in fields) {
      if (field.isHidden) continue;
      String value = '$object.${field.name}';
      out.write('writer.key(${Names.literal(field.jsonKey)});\n');
      if (field.type.jsonMethod != null) {
        out.write('writer.${field.type.jsonMethod}($value);\n');
      } else if (field.isNullable) {
        out.write('''
          if ($value case ${field.type.code} v) {
            const ${field.type.codec}.writeJson(writer, v);
          } else {
            writer.string(null);
          }
        ''');
      } else {
        out.write('const ${field.type.codec}.writeJson(writer, $value);\n');
      }
    }
    return '${out}writer.endObject();\n';
  }

  /// The type and the value of a field for the queries of [model]. [path] is a
  /// literal. [more]: the last arguments.
  static (String, String) path(
    StoredField field,
    String model,
    String path, [
    String more = '',
  ]) {
    String? paths = field.type.paths;
    if (paths != null) return ('$paths<$model>', '$paths<$model>($path$more)');
    String type = 'ModelField<$model, ${field.type.code}>';
    return (type, '$type($path, const ${field.type.codec}$more)');
  }
}
