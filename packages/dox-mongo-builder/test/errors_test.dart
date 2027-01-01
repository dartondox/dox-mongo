import 'package:test/test.dart';

import 'build_helper.dart';

/// A model with the [fields].
String model(String fields) =>
    '@MongoModel()\nclass Post extends PostGenerator {\n$fields\n}';

void main() {
  /// The code, and what the error must have: the text, and the line of the
  /// element.
  const List<(String, String, List<String>)> cases =
      <(String, String, List<String>)>[
        (
          'a type that is not supported',
          '@Field()\nDuration? length;',
          <String>[
            'The type Duration? of the field "length" is not supported.',
            'Use String, int, double',
            'Duration? length;',
          ],
        ),
        (
          'a Map',
          '@Field()\nMap<String, int>? counts;',
          <String>['Map<String, int>?', 'BsonDocument for data of any form'],
        ),
        (
          'a type with no import',
          '@Field()\nNothing? nothing;',
          <String>['The type of the field "nothing" is not known'],
        ),
        (
          'a list with null items',
          '@Field()\nList<int?>? list;',
          <String>['The list "list" can not have null items', 'Use List<int>'],
        ),
        (
          'a field with the name of a method of the model',
          '@Field()\nint? count;',
          <String>[
            'The field "count" has the name of a member of the model class',
            "@Field(name: 'count')",
            'int? count;',
          ],
        ),
        (
          'a field with the name of a field of the model',
          '@Field()\nDateTime? createdAt;',
          <String>['The field "createdAt" has the name of a member'],
        ),
        (
          'two fields with the same stored name',
          "@Field()\nint? viewCount;\n@Field(name: 'view_count')\nint? other;",
          <String>[
            'The fields "viewCount" and "other" of Post have the same stored '
                'name "view_count"',
            'int? other;',
          ],
        ),
        (
          'the stored name of a time of the model',
          "@Field(name: 'updated_at')\nint? other;",
          <String>['"other" and "updatedAt"', '"updated_at"'],
        ),
        (
          'the JSON name of the id',
          "@Field(name: 'id')\nint? other;",
          <String>['"id" and "other"'],
        ),
        (
          'a stored name that is an operator',
          "@Field(name: r'\$where')\nString? other;",
          <String>[r'The stored name "$where" of the field "other" is not'],
        ),
        (
          'a stored name with a dot',
          "@Field(name: 'a.b')\nString? other;",
          <String>['The stored name "a.b"'],
        ),
        (
          'a final field',
          '@Field()\nfinal int views = 1;',
          <String>['The @Field() "views" can not be final'],
        ),
        (
          'a static field',
          '@Field()\nstatic int? views;',
          <String>['can not be static'],
        ),
        (
          'a private field',
          '@Field()\nint? _views;',
          <String>['can not be private'],
        ),
        (
          'a late field',
          '@Field()\nlate int views;',
          <String>['can not be late'],
        ),
        (
          'a field that can be null, with a default',
          '@Field()\nint? a = null;\n@Field()\nint? views = 5;',
          <String>[
            'The field "views" can be null, and has a default',
            'Remove the "?", or the default.',
            'int? views = 5;',
          ],
        ),
        (
          'a default in the constructor for a field that can be null',
          'Post({this.a, this.views = 5});\n'
              '@Field()\nint? a;\n@Field()\nint? views;',
          <String>['The field "views" can be null, and has a default'],
        ),
        (
          'a constructor with a required parameter',
          'Post(this.note);\nString note;',
          <String>['needs a constructor with no required parameters'],
        ),
      ];
  for ((String, String, List<String>) each in cases) {
    test(each.$1, () async {
      String output = await generateOne(model(each.$2));
      expect(output, startsWith('ERROR: '));
      expect(output, contains('package:app/a.dart'));
      for (String text in each.$3) {
        expect(output, contains(text));
      }
    });
  }

  test('no part file', () async {
    String output = await generate(<String, String>{
      'a.dart': "import 'package:dox_mongo/dox_mongo.dart';\n${model('')}",
    });
    expect(output, contains('The file of Post has no part'));
    expect(output, contains("Add \"part 'a.g.dart';\" after the imports"));
  });

  test('a model that does not extend its generated class', () async {
    expect(
      await generateOne('@MongoModel()\nclass Post {}'),
      contains('The @MongoModel() class Post must extend PostGenerator.'),
    );
  });

  test('not on a class', () async {
    expect(
      await generateOne('@MongoModel()\nenum Post { a }'),
      contains('@MongoModel() can only be on a class'),
    );
  });

  test('a bad collection name', () async {
    expect(
      await generateOne(
        "@MongoModel(collection: '')\nclass Post extends PostGenerator {}",
      ),
      contains('The collection name "" is not valid'),
    );
  });

  group('embedded', () {
    test('a final field that is not in the constructor', () async {
      expect(
        await generateOne("@Embedded()\nclass A { final String name = 'a'; }"),
        contains('The final field "name" is not in the constructor of A'),
      );
    });

    test('a parameter that is no field', () async {
      expect(
        await generateOne(
          '@Embedded()\nclass A { A(int x) : name = x; int name; }',
        ),
        contains('The parameter "x" of A() is not a public field'),
      );
    });

    test('no fields, type parameters, abstract', () async {
      expect(
        await generateOne('@Embedded()\nclass A {}'),
        contains('has no public fields'),
      );
      expect(
        await generateOne('@Embedded()\nclass A<T> { int? a; }'),
        contains('can not have type parameters'),
      );
      expect(
        await generateOne('@Embedded()\nabstract class A { int? a; }'),
        contains('can not be abstract'),
      );
    });

    test('a field that can be null, with a default', () async {
      for (String body in <String>[
        'A({this.b, this.a = 1}); final int? a; final int? b;',
        'int? b = null; int? a = 1;',
      ]) {
        expect(
          await generateOne('@Embedded()\nclass A { $body }'),
          allOf(
            contains('The field "a" can be null, and has a default'),
            isNot(contains('"b"')),
          ),
        );
      }
    });

    test('the name of a codec of dox_mongo', () async {
      for (String name in <String>['Document', 'String', 'Bson']) {
        expect(
          await generateOne('@Embedded()\nclass $name { int? a; }'),
          contains('can not be called $name: dox_mongo has a ${name}Codec'),
        );
        expect(
          await generateOne(
            "part 'a.g.dart';\n@MongoModel()\n"
            'class $name extends ${name}Generator {}',
          ),
          contains('can not be called $name: dox_mongo has a ${name}Codec'),
        );
      }
    });

    test('a late field', () async {
      for (String body in <String>['late int a;', 'A(this.a); late int a;']) {
        expect(
          await generateOne('@Embedded()\nclass A { $body }'),
          contains('The field "a" can not be late: use a type with "?"'),
        );
      }
    });

    test('JSON code of Dox for a hidden or renamed field', () async {
      Future<String> run(String field) => generateOne(
        '@Embedded()\n@Serialize()\nclass A { A(this.a); $field }',
        imports: "import 'package:dox_annotation/dox_annotation.dart';\n",
      );
      String hidden = await run('@Field(hidden: true) final int? a;');
      expect(
        hidden,
        contains('The field "a" of A is hidden, but @Serialize()'),
      );
      expect(hidden, contains('return ACodec().json(value)'));
      expect(
        await run("@Field(name: 'b') final int? a;"),
        contains('The field "a" of A is renamed, but @Serialize()'),
      );
      expect(await run('final int? a;'), isNot(startsWith('ERROR')));
    });

    test('a type that the file of the model does not import', () async {
      Future<String> run(String type, String imports) =>
          generate(<String, String>{
            'b.dart':
                "import 'package:dox_mongo/dox_mongo.dart';\n"
                "part 'b.g.dart';\n"
                '@Embedded()\nclass B { int? a; }\nenum Kind { x }',
            'c.dart':
                "import 'dart:typed_data';\n"
                "import 'package:dox_mongo/dox_mongo.dart';\n"
                "import 'b.dart';\nmixin C { @Field()\n$type? some; }",
            'a.dart':
                "import 'package:dox_mongo/dox_mongo.dart';\n"
                "import 'c.dart';\n$imports\npart 'a.g.dart';\n"
                '@MongoModel()\nclass Post extends PostGenerator with C {}',
          });
      for (String type in <String>['B', 'Kind', 'List<B>']) {
        String output = await run(type, '');
        expect(
          output,
          contains('of the field "some" is not imported in package:app/a.dart'),
        );
        expect(output, contains("import 'package:app/b.dart';"));
        expect(await run(type, "import 'b.dart';"), isNot(contains('ERROR')));
      }
      expect(await run('Uint8List', ''), contains("import 'dart:typed_data';"));
      expect(await run('DateTime', ''), isNot(contains('ERROR')));
    });

    test('a file between that hides the generated classes', () async {
      Future<String> run(String export, [String more = '']) =>
          generate(<String, String>{
            'b.dart':
                "import 'package:dox_mongo/dox_mongo.dart';\n"
                "part 'b.g.dart';\n@Embedded()\nclass B { int? a; }",
            'all.dart': export,
            'a.dart':
                "import 'package:dox_mongo/dox_mongo.dart';\n"
                "import 'all.dart';\n$more\npart 'a.g.dart';\n"
                '${model('@Field()\nB? b;')}',
          });
      String output = await run("export 'b.dart' show B;");
      expect(output, contains('hides the generated class BCodec'));
      expect(output, contains("import 'package:app/b.dart';"));
      expect(output, contains('B? b;'));
      expect(await run("export 'b.dart';"), isNot(contains('ERROR')));
      expect(
        await run("export 'b.dart' show B;", "import 'b.dart';"),
        isNot(contains('ERROR')),
      );
    });

    test('an import that hides the generated classes', () async {
      String output = await generate(<String, String>{
        'b.dart':
            "import 'package:dox_mongo/dox_mongo.dart';\npart 'b.g.dart';\n"
            '@Embedded()\nclass B { int? a; }',
        'a.dart':
            "import 'package:dox_mongo/dox_mongo.dart';\n"
            "import 'b.dart' show B;\npart 'a.g.dart';\n"
            '${model('@Field()\nB? b;')}',
      });
      expect(
        output,
        contains('The import of B hides the generated class BCodec'),
      );
    });
  });
}
