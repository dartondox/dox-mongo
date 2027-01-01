import 'package:test/test.dart';

import 'unified.dart';

void main() {
  group('CRUD', UnifiedSpec('crud/tests/unified', onSet: false).declare);
}
