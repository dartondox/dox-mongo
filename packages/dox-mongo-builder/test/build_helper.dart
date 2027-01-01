import 'dart:convert';

import 'package:build/build.dart';
import 'package:build_test/build_test.dart';
import 'package:dox_mongo_builder/dox_mongo_builder.dart';
import 'package:glob/glob.dart';

/// The real sources of dox_mongo and of all packages that it imports.
final Map<String, Object> _packages = <String, Object>{};

final RegExp _directive = RegExp(
  r'''^\s*(?:import|export|part)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

Future<void> _load() async {
  if (_packages.isNotEmpty) return;
  PackageAssetReader reader = await PackageAssetReader.currentIsolate();
  Set<String> packages = <String>{};
  Set<AssetId> seen = <AssetId>{};
  List<AssetId> todo = <AssetId>[AssetId('dox_mongo', 'lib/dox_mongo.dart')];
  while (todo.isNotEmpty) {
    AssetId id = todo.removeLast();
    if (!seen.add(id) || !await reader.canRead(id)) continue;
    packages.add(id.package);
    String text = utf8.decode(await reader.readAsBytes(id));
    for (Match match in _directive.allMatches(text)) {
      Uri uri = Uri.parse(match[1]!);
      if (uri.scheme != 'dart') todo.add(AssetId.resolve(uri, from: id));
    }
  }
  for (String package in packages) {
    await for (AssetId id in reader.findAssets(
      Glob('lib/**.dart'),
      package: package,
    )) {
      _packages['$id'] = await reader.readAsBytes(id);
    }
  }
}

/// Runs the builder on the [files] of `lib/` of an app. Gives the code of
/// `lib/a.dart`, or `ERROR: ` and the errors of the build.
Future<String> generate(Map<String, String> files) async {
  await _load();
  TestBuilderResult result = await testBuilder(
    buildDoxMongo(BuilderOptions.empty),
    <String, Object>{
      ..._packages,
      for (MapEntry<String, String> file in files.entries)
        'app|lib/${file.key}': file.value,
    },
    rootPackage: 'app',
    isInput: _isApp,
    onLog: _ignore,
    flattenOutput: true,
  );
  if (!result.succeeded) return 'ERROR: ${result.errors.join('\n')}';
  AssetId part = AssetId('app', 'lib/a.dox_mongo.g.part');
  return result.readerWriter.testing.exists(part)
      ? result.readerWriter.testing.readString(part)
      : 'NONE';
}

bool _isApp(String id) => id.startsWith('app|');

void _ignore(Object record) {}

/// [body] in a file `a.dart` with its import and part.
Future<String> generateOne(String body, {String imports = ''}) =>
    generate(<String, String>{
      'a.dart':
          "import 'dart:typed_data';\n"
          "import 'package:dox_mongo/dox_mongo.dart';\n"
          "${imports}part 'a.g.dart';\n$body",
    });

/// [code] without white space and trailing commas, so that formatting does not
/// matter.
String flat(String code) => code
    .replaceAll(RegExp(r'\s'), '')
    .replaceAllMapped(RegExp(r',([)\]}])'), _closer);

String _closer(Match match) => match[1]!;
