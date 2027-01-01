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
