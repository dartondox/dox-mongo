import 'package:dox_mongo/dox_mongo.dart';

part 'author.g.dart';

@Embedded()
class Author {
  const Author({required this.name, this.city});
  final String name;
  final String? city;
}

/// It can change in place, and it has itself in it.
@Embedded()
class Comment {
  Comment(this.text, {this.likes = 0});

  String text;
  int likes;
  Author? by;
  List<Comment>? replies;
}
