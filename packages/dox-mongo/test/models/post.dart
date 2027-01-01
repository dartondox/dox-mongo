import 'package:dox_mongo/dox_mongo.dart';

import 'author.dart';

part 'post.g.dart';

enum Status { draft, live }

/// The model of the README, with one field of each type.
@MongoModel(collection: 'posts')
class Post extends PostGenerator {
  @Field()
  String? title;

  @Field()
  int? views;

  @Field()
  ObjectId? categoryId;

  @Field()
  Author? author;

  @Field()
  List<String>? tags;

  @Field()
  double? rating;

  @Field()
  Status status = Status.draft;

  @Field()
  DateTime? publishedAt;

  @Field()
  List<Comment>? comments;

  @Field(name: 'pw', hidden: true)
  String? secret;

  /// Not stored.
  String? note;

  @override
  List<ModelIndex<Post>> get indexes => <ModelIndex<Post>>[
    ModelIndex<Post>(
      <IndexKey<Post>>[PostFields.title.asc()],
      unique: true,
      where: Post().where(PostFields.status, Status.live),
    ),
    ModelIndex<Post>(<IndexKey<Post>>[
      PostFields.author.city.asc(),
      PostFields.createdAt.desc(),
    ]),
    ModelIndex<Post>(
      <IndexKey<Post>>[PostFields.publishedAt.asc()],
      name: 'old_posts',
      expireAfter: const Duration(days: 30),
    ),
  ];
}

/// The rows of a query that needs only these fields.
@Embedded()
class PostTitle {
  const PostTitle({required this.id, required this.title, this.views = 0});

  @Field(name: '_id')
  final ObjectId id;
  final String title;
  final int views;
}

@Embedded()
class PostSecret {
  const PostSecret({this.title, this.writer, this.secret});

  final String? title;
  @Field(name: 'author')
  final Author? writer;
  @Field(name: 'pw', hidden: true)
  final String? secret;
}
