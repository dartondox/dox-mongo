import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo_test_app/config/app.dart';

Future<void> main() async {
  Dox().initialize(appConfig);
  await Dox().startServer();
  // for the test. With isolateGroups, each isolate runs this main()
  print('ready');
}
