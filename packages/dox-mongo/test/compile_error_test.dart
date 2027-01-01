@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

/// A value of the wrong type must not compile. `dart analyze` reads each line
/// of [lines] in a file next to the models.
void main() {
  // the code, and the start of the error. Null: it must compile
  const List<(String, String?)> lines = <(String, String?)>[
    ("Post().where(PostFields.title, 'a')", null),
    ('Post().where(PostFields.title, 5)', 'argument_type_not_assignable'),
    ('Post().where(PostFields.title, null)', 'argument_type_not_assignable'),
    ("Post().where(PostFields.views, 'a')", 'argument_type_not_assignable'),
    ('Post().where(PostFields.views, 1.5)', 'argument_type_not_assignable'),
    ('Post().where(PostFields.rating, 1)', 'argument_type_not_assignable'),
    ('Post().where(PostFields.rating, 1.0)', null),
    ('Post().sum(PostFields.views)', null),
    ('Post().where(PostFields.author.city, 5)', 'argument_type_not_assignable'),
    ("Post().where(PostFields.author, 'Aye')", 'argument_type_not_assignable'),
    ("Post().where(PostFields.status, 'live')", 'argument_type_not_assignable'),
    (
      "Post().whereOp(PostFields.views, Op.gt, '1')",
      'argument_type_not_assignable',
    ),
    (
      "Post().whereIn(PostFields.views, <String>['a'])",
      'argument_type_not_assignable',
    ),
    ("Post().whereIn(PostFields.views, ['a'])", 'argument_type_not_assignable'),
    (
      'Post().whereContains(PostFields.tags, 5)',
      'argument_type_not_assignable',
    ),
    (
      "Post().whereContains(PostFields.title, 'a')",
      'argument_type_not_assignable',
    ),
    // a field of another model
    ("Post().where(NoteFields.text, 'a')", 'argument_type_not_assignable'),
    (
      'Post().update(<Change<Post>>[NoteFields.rank.set(1)])',
      'list_element_type_not_assignable',
    ),
    ('PostFields.views.set(0)', null),
    ("PostFields.views.set('a')", 'argument_type_not_assignable'),
    ('PostFields.title.increment()', 'undefined_method'),
    ('PostFields.title.push(1)', 'undefined_method'),
    ('PostFields.tags.push(1)', 'argument_type_not_assignable'),
    ('Post().sum(PostFields.title)', 'argument_type_not_assignable'),
    (
      'ModelIndex<Post>(<IndexKey<Post>>[NoteFields.rank.asc()])',
      'list_element_type_not_assignable',
    ),
  ];

  test('wrong types are compile errors', () async {
    File file = File('test/models/wrong_types_$pid.dart');
    StringBuffer code = StringBuffer('''
import 'package:dox_mongo/dox_mongo.dart';
import 'others.dart';
import 'post.dart';
List<Object?> all() => <Object?>[
''');
    int first = '\n'.allMatches('$code').length + 1;
    for ((String, String?) line in lines) {
      code.writeln('${line.$1},');
    }
    code.writeln('];');
    file.writeAsStringSync('$code');
    String output;
    try {
      ProcessResult result = await Process.run(
        Platform.resolvedExecutable,
        <String>['analyze', '--format=machine', file.path],
      );
      output = '${result.stdout}${result.stderr}';
    } finally {
      file.deleteSync();
    }
    // SEVERITY|TYPE|CODE|FILE|LINE|COLUMN|LENGTH|TEXT
    Map<int, List<String>> errors = <int, List<String>>{};
    for (String line in output.split('\n')) {
      List<String> parts = line.split('|');
      if (parts.length < 8 || parts.first != 'ERROR') continue;
      errors
          .putIfAbsent(int.parse(parts[4]), () => <String>[])
          .add(parts[2].toLowerCase());
    }
    for (int i = 0; i < lines.length; i++) {
      String? wanted = lines[i].$2;
      expect(
        errors[first + i],
        wanted == null ? isNull : contains(startsWith(wanted)),
        reason: lines[i].$1,
      );
    }
  });
}
