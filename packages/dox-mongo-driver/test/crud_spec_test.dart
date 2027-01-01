import 'package:test/test.dart';

import 'unified.dart';

void main() {
  for (String path in const <String>[
    'crud/tests/unified',
    'server-discovery-and-monitoring/tests/unified',
  ]) {
    group(path, UnifiedSpec(path, onSet: false).declare);
  }
}
