import 'dart:io';

import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo_test_app/generated/container.g.dart';
import 'package:dox_mongo_test_app/generated/dtos.g.dart';

AppConfig appConfig = AppConfig(
  appKey: '01234567890123456789012345678901',
  serverPort: int.parse(Platform.environment['APP_PORT'] ?? '3000'),
  totalIsolate: 4,
  container: registerContainer,
  dtos: dtos,
  flags: CoreFlags(
    isolateGroups: Platform.environment['APP_ISOLATE_GROUPS'] == 'true',
    sdkJsonEncoder: Platform.environment['APP_SDK_JSON'] == 'true',
  ),
);
