import 'package:test/test.dart';

import 'unified.dart';

/// The official tests that need a replica set.
void main() {
  for (String path in const <String>[
    'change-streams/tests/unified',
    'retryable-reads/tests/unified',
    'retryable-writes/tests/unified',
    'sessions/tests',
    'transactions/tests/unified',
    'transactions-convenient-api/tests/unified',
    'client-backpressure/tests',
    'server-discovery-and-monitoring/tests/unified',
  ]) {
    group(path, UnifiedSpec(path, onSet: true).declare);
  }
}
