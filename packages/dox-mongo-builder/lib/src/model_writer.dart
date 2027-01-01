import 'package:dox_mongo_builder/src/class_reader.dart';
import 'package:dox_mongo_builder/src/field_code.dart';
import 'package:dox_mongo_builder/src/names.dart';

/// The code of one `@MongoModel()` class: `PostGenerator`, `PostFields` and
/// `PostCodec`.
final class ModelWriter {
  const ModelWriter(
    this.name,
    this.fields, {
    required this.collection,
    required this.timestamps,
    required this.softDelete,
  });

  final String name;
  final List<StoredField> fields;
  final String collection;
  final bool timestamps;
  final bool softDelete;

  String get _saved => '_\$${name}Saved';

  /// The `_id` never changes, so it is not compared.
  Iterable<StoredField> get _changing => fields.skip(1);

  String write() {
    return '''
/// The queries and `save()` of [$name].
abstract class ${name}Generator extends Model<$name>
    ${softDelete ? 'with SoftDeletes<$name>' : ''} {
  @override
  String get \$collection => ${Names.literal(collection)};

  @override
  BsonCodec<$name> get \$codec => const ${name}Codec();

  @override
  bool get \$timestamps => $timestamps;

  @override
  $_saved \$snapshot() {
    $name m = this as $name;
    return $_saved(${_changing.map(_copy).join(', ')});
  }

  @override
  void \$compare(covariant $_saved saved, UpdateChanges<$name> changes) {
    $name m = this as $name;
    ${_changing.map(_compare).join()}
  }

  @override
  void \$copyFrom(
    $name row,
    covariant $_saved saved,
    covariant $_saved rowSaved,
    Set<String>? names,
  ) {
    $name m = this as $name;
    ${_changing.map(_take).join()}
  }

  @override
  void writeJson(JsonWriter writer) {
    $name m = this as $name;
    ${FieldCode.json(fields, 'm')}
  }
}

/// The values of a [$name] in the database.
final class $_saved extends SavedValues {
  $_saved(${_changing.map(_parameter).join(', ')});

  ${_changing.map(_declaration).join()}
}

/// Reads and writes [$name] as BSON.
final class ${name}Codec implements BsonCodec<$name> {
  const ${name}Codec();

  ${FieldCode.names(fields)}

  @override
  $name read(BsonReader reader) {
    final BsonFields names = _names;
    final $name m = $name();
    ${_flags()}
    while (true) {
      switch (reader.nextField(names)) {
        ${_reads()}
        case BsonFields.end:
          final $_saved saved = m.\$snapshot();
          ${_missing()}
          m.\$markSaved(saved);
          return m;
      }
    }
  }

  @override
  void write(BsonWriter writer, $name value) {
    ${fields.map(_write).join()}
  }
}

/// The fields of [$name] for queries, changes and indexes.
abstract final class ${name}Fields {
  ${fields.map(_path).join()}
}

''';
  }

  static String _copy(StoredField field) =>
      FieldCode.copy(field, 'm.${field.name}');

  String _compare(StoredField field) =>
      'changes.check(${name}Fields.${field.name}, m.${field.name}, '
      'saved.${field.name});\n';

  static String _take(StoredField field) {
    String name = field.name;
    return '''
      if (names == null || names.contains(${Names.literal(field.stored)})) {
        m.$name = row.$name;
        saved.$name = rowSaved.$name;
      }
    ''';
  }

  static String _parameter(StoredField field) => 'this.${field.name}';

  static String _declaration(StoredField field) =>
      '${field.type.code}? ${field.name};\n';

  /// A field that can not be null has a default of the class. When the document
  /// does not have it, `save()` must write it, or a query does not find it.
  Iterable<int> get _withDefault => <int>[
    for (int i = 0; i < fields.length; i++)
      if (!fields[i].isNullable) i,
  ];

  String _flags() =>
      <String>[for (int i in _withDefault) 'bool has$i = false;'].join('\n');

  String _missing() => <String>[
    for (int i in _withDefault) 'if (!has$i) saved.${fields[i].name} = null;',
  ].join('\n');

  String _reads() {
    StringBuffer out = StringBuffer();
    for (int i = 0; i < fields.length; i++) {
      StoredField field = fields[i];
      String read = 'm.${field.name} = ${FieldCode.read(field.type)};';
      out.write(
        field.isNullable
            ? 'case $i: if (!reader.isNull) $read\n'
            : 'case $i: if (!reader.isNull) { $read has$i = true; }\n',
      );
    }
    return out.toString();
  }

  static String _write(StoredField field) => FieldCode.write(field, 'value');

  String _path(StoredField field) {
    (String, String) path = FieldCode.path(
      field,
      name,
      Names.literal(field.stored),
    );
    return 'static const ${path.$1} ${field.name} = ${path.$2};\n';
  }
}
