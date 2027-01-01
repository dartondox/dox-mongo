import 'package:dox_mongo/dox_mongo.dart';

part 'post.g.dart';

@MongoModel(collection: 'posts')
class Post extends PostGenerator {
  @Field()
  String? title;

  @Field()
  int? views;

  @Field()
  ObjectId? categoryId; // stored as category_id

  @Field()
  Author? author; // an embedded document

  // in the middle, because the README shows it later
  @override
  List<ModelIndex<Post>> get indexes => <ModelIndex<Post>>[
    ModelIndex<Post>(<IndexKey<Post>>[PostFields.title.asc()], unique: true),
    ModelIndex<Post>(<IndexKey<Post>>[
      PostFields.author.city.asc(),
      PostFields.createdAt.desc(),
    ]),
  ];

  @Field()
  List<String>? tags;
}

@Embedded()
class Author {
  const Author({required this.name, this.city});
  final String name;
  final String? city;
}

@Embedded()
class PostTitle {
  const PostTitle({required this.title, this.views = 0});
  final String title;
  final int views;
}

@MongoModel(softDelete: true)
class Note extends NoteGenerator {
  @Field()
  String? text;
}

@MongoModel()
class Session extends SessionGenerator {
  @Field()
  DateTime? lastSeen;

  @override
  List<ModelIndex<Session>> get indexes => <ModelIndex<Session>>[
    ModelIndex<Session>(<IndexKey<Session>>[
      SessionFields.lastSeen.asc(),
    ], expireAfter: const Duration(days: 7)),
  ];
}
