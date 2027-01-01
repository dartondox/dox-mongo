// GENERATED CODE - DO NOT MODIFY BY HAND
// Made by dox_builder. Run `dart run build_runner build`.
// ignore_for_file: type=lint

import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo_test_app/app/post.controller.dart' as i1;
import 'package:dox_mongo_test_app/providers/mongo_provider.dart' as i2;
import 'package:dox_mongo_test_app/routes/api.dart' as i3;

/// Puts every class of the app into the container: the
/// `@Inject()` classes, routers, providers, model binders and the
/// JSON writers of the `@Serialize()` classes.
/// Use it in `AppConfig(container: registerContainer)`.
void registerContainer(IocContainer c) {
  c.singleton<i1.PostController>((IocContainer c) => i1.PostController());
  c.provider<i2.MongoProvider>((IocContainer c) => i2.MongoProvider());
  c.router<i3.ApiRouter>((IocContainer c) => i3.ApiRouter());
}
