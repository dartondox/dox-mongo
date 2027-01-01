import 'package:dox_mongo/dox_mongo.dart';

import '../test/models/author.dart';
import '../test/models/post.dart';

/// Rows per second of `Post().get()`, and of the driver with a codec that is
/// written by hand for a plain class with the same fields.
///
/// `dart run benchmark/read.dart mongodb://localhost:27017/bench`
Future<void> main(List<String> arguments) async {
  Mongo.open(MongoConfig(url: arguments.single));
  await Mongo.database().collection('posts').drop();
  await Post().insertMany(<Post>[
    for (int i = 0; i < _rows; i++)
      Post()
        ..title = 'The title of the post $i'
        ..views = i
        ..categoryId = ObjectId()
        ..rating = i / 3
        ..tags = <String>['dart', 'mongo', 'dox']
        ..author = const Author(name: 'Aye', city: 'Yangon')
        ..publishedAt = DateTime.utc(2027),
  ]);
  MongoCollection<BsonDocument> documents = Mongo.database().collection(
    'posts',
  );
  MongoCollection<PlainPost> plain = documents.withCodec(const PlainCodec());
  BsonDocument all = BsonDocument();
  List<(String, Future<List<Object?>> Function())> runs =
      <(String, Future<List<Object?>> Function())>[
        ('driver, codec by hand', () => plain.find(all).toList()),
        ('Post().get()', () => Post().get()),
        ('driver, BsonDocument', () => documents.find(all).toList()),
      ];
  Map<String, List<double>> results = <String, List<double>>{};
  for (int round = 0; round < 10; round++) {
    for ((String, Future<List<Object?>> Function()) run
        in round.isEven ? runs : runs.reversed) {
      Stopwatch time = Stopwatch()..start();
      for (int i = 0; i < 10; i++) {
        if ((await run.$2()).length != _rows) throw StateError('rows');
      }
      double speed = 10 * _rows * 1e6 / time.elapsedMicroseconds;
      // the first rounds are the warmup
      if (round > 1) (results[run.$1] ??= <double>[]).add(speed);
    }
  }
  for (MapEntry<String, List<double>> result in results.entries) {
    List<double> speeds = result.value..sort();
    print(
      '${result.key.padRight(24)}'
      '${(speeds[speeds.length ~/ 2] / 1000).round()}K rows/s '
      '(${(speeds.first / 1000).round()}K - ${(speeds.last / 1000).round()}K)',
    );
  }
  Mongo.close();
}

const int _rows = 10000;

/// What an app would write with only the driver.
final class PlainPost {
  ObjectId? id;
  String? title;
  int? views;
  ObjectId? categoryId;
  Author? author;
  List<String>? tags;
  double? rating;
  String? status;
  DateTime? publishedAt;
  DateTime? createdAt;
  DateTime? updatedAt;
}

final class PlainCodec implements BsonCodec<PlainPost> {
  const PlainCodec();

  static final BsonFields _fields = BsonFields(const <String>[
    '_id',
    'title',
    'views',
    'category_id',
    'author',
    'tags',
    'rating',
    'status',
    'published_at',
    'created_at',
    'updated_at',
  ]);

  static final BsonFields _authorFields = BsonFields(const <String>[
    'name',
    'city',
  ]);

  @override
  PlainPost read(BsonReader reader) {
    PlainPost post = PlainPost();
    while (true) {
      switch (reader.nextField(_fields)) {
        case 0:
          post.id = reader.readObjectId();
        case 1:
          post.title = reader.readString();
        case 2:
          post.views = reader.readInt();
        case 3:
          post.categoryId = reader.readObjectId();
        case 4:
          post.author = _readAuthor(reader);
        case 5:
          List<String> tags = post.tags = <String>[];
          reader.startArray();
          while (reader.next()) {
            tags.add(reader.readString());
          }
          reader.end();
        case 6:
          post.rating = reader.readDouble();
        case 7:
          post.status = reader.readString();
        case 8:
          post.publishedAt = reader.readDateTime();
        case 9:
          post.createdAt = reader.readDateTime();
        case 10:
          post.updatedAt = reader.readDateTime();
        case BsonFields.end:
          return post;
      }
    }
  }

  static Author _readAuthor(BsonReader reader) {
    String name = '';
    String? city;
    reader.startDocument();
    while (true) {
      switch (reader.nextField(_authorFields)) {
        case 0:
          name = reader.readString();
        case 1:
          city = reader.readString();
        case BsonFields.end:
          reader.end();
          return Author(name: name, city: city);
      }
    }
  }

  @override
  void write(BsonWriter writer, PlainPost value) => throw UnsupportedError('');
}
