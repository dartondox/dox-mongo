import 'package:dox_core/dox_core.dart';
import 'package:dox_mongo/dox_mongo.dart';

part 'post.g.dart';

@Embedded()
class Author {
  const Author({required this.name, this.city});
  final String name;
  final String? city;
}

@MongoModel(collection: 'posts')
class Post extends PostGenerator {
  @Field()
  String? title;

  @Field()
  int? views;

  @Field()
  Author? author;

  @Field()
  List<String>? tags;

  @Field(hidden: true)
  String? secret;
}

@Embedded()
class PostTitle {
  const PostTitle({required this.title, this.secret});
  final String title;

  @Field(hidden: true)
  final String? secret;
}

/// In the same file as the model: both builders write into `post.g.dart`.
@Dto()
class CreatePostDto {
  CreatePostDto({required this.title, this.author});

  @MinLength(3)
  final String title;
  final String? author;
}
