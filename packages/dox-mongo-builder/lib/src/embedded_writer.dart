import 'package:dox_mongo_builder/src/class_reader.dart';
import 'package:dox_mongo_builder/src/field_code.dart';
import 'package:dox_mongo_builder/src/names.dart';

/// The code of one `@Embedded()` class: `AuthorCodec`, and `AuthorFields` and
/// `AuthorListFields` for the paths.
final class EmbeddedWriter {
  const EmbeddedWriter(
    this.name,
    this.fields,
    this.arguments, {
    required this.isFixed,
  });

  final String name;
  final List<StoredField> fields;
  final List<Argument> arguments;

  /// The objects can not change in place.
  final bool isFixed;

  String write() {
    String list = 'List<$name>';
    return '''
/// Reads and writes [$name] as BSON.
final class ${name}Codec extends EmbeddedCodec<$name> {
  const ${name}Codec();

  ${FieldCode.names(fields)}

  @override
  List<String> get fields => const <String>[
    ${fields.map(_literal).join(', ')}
  ];

  @override
  $name read(BsonReader reader) {
    final BsonFields names = _names;
    ${_locals()}
    while (true) {
      switch (reader.nextField(names)) {
        ${_reads()}
        case BsonFields.end:
          ${_build()}
      }
    }
  }

  @override
  void write(BsonWriter writer, $name value) {
    ${fields.map(_write).join()}
  }

  @override
  void writeJson(JsonWriter writer, $name value) {
    ${FieldCode.json(fields, 'value')}
  }
  ${_copy()}
}

mixin _\$${name}Paths<M> {
  String get \$path;
  bool get \$hasItems;

  ${fields.map(_path).join()}
}

/// The fields of a [$name] in the model [M].
final class ${name}Fields<M>
    extends ModelFieldOf<M, $name, $name Function($name)>
    with _\$${name}Paths<M> {
  const ${name}Fields(String path, [bool isInList = false])
    : super(path, const ${name}Codec(), isInList);
}

/// The fields of the items of a list of [$name] in the model [M].
final class ${name}ListFields<M>
    extends ModelFieldOf<M, $list, $list Function($list)>
    with _\$${name}Paths<M> {
  const ${name}ListFields(String path, [bool isInList = false])
    : super(path, const ListCodec<$name>(${name}Codec()), isInList);

  @override
  bool get \$hasItems => true;
}

''';
  }

  static String _literal(StoredField field) => Names.literal(field.stored);

  static String _write(StoredField field) => FieldCode.write(field, 'value');

  String _path(StoredField field) {
    String end = Names.literal(field.stored);
    (String, String) path = FieldCode.path(
      field,
      'M',
      "'\${\$path}.${end.substring(1)}",
      r', $hasItems',
    );
    return '${path.$1} get ${field.name} => ${path.$2};\n';
  }

  String _locals() {
    StringBuffer out = StringBuffer();
    for (int i = 0; i < fields.length; i++) {
      out.write('${fields[i].type.code}? v$i;\n');
    }
    return out.toString();
  }

  String _reads() {
    StringBuffer out = StringBuffer();
    for (int i = 0; i < fields.length; i++) {
      out.write(
        'case $i: if (!reader.isNull) v$i = '
        '${FieldCode.read(fields[i].type)};\n',
      );
    }
    return out.toString();
  }

  /// Makes the object from the locals of [_locals].
  String _build() {
    StringBuffer out = StringBuffer();
    Set<StoredField> done = <StoredField>{};
    List<String> values = <String>[];
    for (Argument argument in arguments) {
      StoredField field = argument.field;
      done.add(field);
      String value = 'v${fields.indexOf(field)}';
      if (argument.defaultCode != null) {
        value = '$value ?? ${argument.defaultCode}';
      } else if (!field.isNullable) {
        value =
            '$value ?? EmbeddedCodec.missing(${Names.literal(name)}, '
            '${_literal(field)})';
      }
      values.add(argument.name == null ? value : '${argument.name}: $value');
    }
    out.write('final $name value = $name(${values.join(', ')});\n');
    for (int i = 0; i < fields.length; i++) {
      if (done.contains(fields[i])) continue;
      out.write('if (v$i != null) value.${fields[i].name} = v$i;\n');
    }
    return '${out}return value;';
  }

  /// Nothing when the objects can not change: the same object is the copy.
  String _copy() {
    List<StoredField> set = <StoredField>[
      for (StoredField field in fields)
        if (!arguments.any((Argument each) => each.field == field)) field,
    ];
    if (isFixed) return '';
    String values = <String>[
      for (Argument argument in arguments)
        '${argument.name == null ? '' : '${argument.name}: '}'
            '${_copyOf(argument.field)}',
    ].join(', ');
    return '''

  @override
  $name copy($name value) => $name($values)
    ${<String>[for (StoredField field in set) '..${field.name} = ${_copyOf(field)}'].join('\n')};
''';
  }

  static String _copyOf(StoredField field) =>
      FieldCode.copy(field, 'value.${field.name}');
}
