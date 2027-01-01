import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo_test_app/app/account.controller.dart';
import 'package:dox_mongo_test_app/app/post.controller.dart';
import 'package:dox_mongo_test_app/app/post.dart';

class ApiRouter extends Router {
  @override
  void register() {
    Route.bind<Post>('post', _post);
    Route.get<PostController>('/posts', (PostController c) => c.index);
    Route.get<PostController>('/titles', (PostController c) => c.titles);
    Route.get<PostController>('/posts/{post}', (PostController c) => c.show);
    Route.post<PostController>('/posts', (PostController c) => c.store);
    Route.post<AccountController>(
      '/transfers',
      (AccountController c) => c.transfer,
    );
  }

  static Future<Post?> _post(String id) => Post().findByHex(id);
}
