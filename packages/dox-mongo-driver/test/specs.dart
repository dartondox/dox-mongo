import 'dart:convert';
import 'dart:io';

/// The official MongoDB specs, see `ci/get-specs.sh`.
abstract final class Specs {
  static Directory folder(String path) {
    // the tests run in the folder of the package, or in the root of the repo
    for (String root in const <String>['../..', '.']) {
      Directory found = Directory('$root/.specs/source/$path');
      if (found.existsSync()) return found;
    }
    throw StateError('no MongoDB specs: run ci/get-specs.sh');
  }

  /// The content of each JSON file in [path], by the name of the file.
  static Map<String, Map<String, Object?>> read(String path) {
    List<File> files =
        folder(path)
            .listSync()
            .whereType<File>()
            .where((File file) => file.path.endsWith('.json'))
            .toList()
          ..sort((File a, File b) => a.path.compareTo(b.path));
    return <String, Map<String, Object?>>{
      for (File file in files)
        file.uri.pathSegments.last:
            jsonDecode(file.readAsStringSync()) as Map<String, Object?>,
    };
  }
}
