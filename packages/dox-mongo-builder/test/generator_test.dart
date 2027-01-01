import 'package:test/test.dart';

import 'build_helper.dart';

// The whole code of a model is in packages/dox-mongo/test/models: its tests run
// it on a server.
void main() {
  test('a file with no model gets no code', () async {
    expect(await generateOne('class Post {}'), 'NONE');
  });

  test('names: snake case, a name of its own, and the collection', () async {
    String code = flat(
      await generateOne('''
@MongoModel()
class BlogPost extends BlogPostGenerator {
  @Field()
  String? categoryId;
  @Field(name: "it's")
  int? views;
  String? notStored;
}
'''),
    );
    expect(code, contains(r"Stringget$collection=>'blog_post';"));
    expect(
      code,
      contains(
        r"(const<String>['_id','category_id','it\'s','created_at','updated_at'])",
      ),
    );
    expect(code, isNot(contains('notStored')));
  });

  test('no timestamps, and soft deletes', () async {
    String code = flat(
      await generateOne('''
@MongoModel(timestamps: false, softDelete: true)
class Post extends PostGenerator {}
'''),
    );
    expect(
      code,
      contains('classPostGeneratorextendsModel<Post>withSoftDeletes<Post>{'),
    );
    expect(code, contains(r'boolget$timestamps=>false;'));
    expect(code, contains("['_id','deleted_at']"));
  });

  test('a hidden field is stored, and not in JSON', () async {
    String code = flat(
      await generateOne('''
@MongoModel()
class Post extends PostGenerator {
  @Field(hidden: true)
  String? password;
}
'''),
    );
    expect(code, contains("writer.writeString('password',v)"));
    expect(code, isNot(contains("writer.key('password')")));
  });

  test('a field of a mixin', () async {
    String code = flat(
      await generateOne('''
mixin Named { @Field() String? name; }
@MongoModel()
class Post extends PostGenerator with Named {}
'''),
    );
    expect(code, contains("writer.writeString('name',v)"));
  });

  test('an embedded class of another file, with a prefix', () async {
    String code = flat(
      await generate(<String, String>{
        'b.dart':
            "import 'package:dox_mongo/dox_mongo.dart';\npart 'b.g.dart';\n"
            '@Embedded()\nclass B { int? a; }\nenum Kind { x }',
        'a.dart': '''
import 'package:dox_mongo/dox_mongo.dart';
import 'b.dart' as o;
part 'a.g.dart';
@MongoModel()
class Post extends PostGenerator {
  @Field()
  List<o.B>? list;
  @Field()
  o.Kind? kind;
}
''',
      }),
    );
    expect(code, contains("o.BListFields<Post>('list')"));
    expect(code, contains('constListCodec<o.B>(o.BCodec()).readValue(reader)'));
    expect(code, contains('constEnumCodec<o.Kind>(o.Kind.values)'));
  });

  test('constructors of embedded classes', () async {
    String code = flat(
      await generateOne('''
class Base { int? above; }
@Embedded()
class A extends Base {
  A(this.first, {this.size = 3, this.city = 'x', int? other}) : _p = other;
  final String first;
  final int size;
  final String city;
  int? later;
  List<int> list = <int>[];
  int? _p;
  static int? shared;
  int get twice => size * 2;
}
'''),
    );
    expect(code, contains("['first','size','city','later','list','above']"));
    expect(
      code,
      contains(
        "A(v0??EmbeddedCodec.missing('A','first'),size:v1??3,city:v2??'x');",
      ),
    );
    expect(code, contains('if(v3!=null)value.later=v3;'));
    expect(
      code,
      contains('..list=constListCodec<int>(IntCodec()).copy(value.list)'),
    );
  });

  test('a default that is a static name of the class', () async {
    String code = await generateOne(r'''
const int top = 1;
@Embedded()
class A {
  const A({
    this.a = max,
    this.b = top,
    this.c = const <int>[max, A._min, top],
    this.d = '${max} of a  b',
    this.e = '$max-x $top',
  });
  static const int max = 9;
  static const int _min = 0;
  final int a;
  final int b;
  final List<int> c;
  final String d;
  final String e;
}
''');
    expect(code, contains('v0 ?? A.max'));
    expect(code, contains('v1 ?? top'));
    expect(flat(code), contains('v2??const<int>[A.max,A._min,top]'));
    expect(code, contains(r"v3 ?? '${A.max} of a  b'"));
    expect(code, contains(r"v4 ?? '${A.max}-x $top'"));
  });

  test('an embedded class that can not change has no copy()', () async {
    String code = flat(
      await generateOne('''
@Embedded()
class A { const A(this.a, this.b); final int? a; final B? b; }
@Embedded()
class B { const B(this.a, this.all); final A? a; final List<int>? all; }
@Embedded()
class C { const C(this.a, this.next); final int? a; final C? next; }
'''),
    );
    expect(code, contains('Acopy(Avalue)'));
    expect(code, contains('Bcopy(Bvalue)'));
    expect(code, isNot(contains('Ccopy(Cvalue)')));
  });
}
