import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_test_app/app/post.dart';

@Inject()
class PostController {
  Future<Pagination<Post>> index(DoxRequest req) => Post()
      .orderBy(PostFields.title)
      .paginate(
        currentPage: int.tryParse('${req.input('page')}') ?? 1,
        perPage: 2,
      );

  Future<List<JsonWritable>> titles(DoxRequest req) async {
    const PostTitleCodec codec = PostTitleCodec();
    return codec.jsonList(await Post().getAs(codec));
  }

  Post show(DoxRequest req, Post post) => post;

  Future<Post> store(DoxRequest req, CreatePostDto dto) async {
    String? author = dto.author;
    Post post = Post()
      ..title = dto.title
      ..author = author == null ? null : Author(name: author)
      ..tags = <String>['new']
      ..secret = 'not in JSON';
    await post.save();
    return post;
  }
}
