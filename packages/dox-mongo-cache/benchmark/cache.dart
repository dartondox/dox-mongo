import 'package:dox_cache/dox_cache.dart';
import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_cache/dox_mongo_cache.dart';

/// Calls per second of the store, and of the driver alone, 16 at a time.
///
/// `dart run benchmark/cache.dart mongodb://localhost:27017/bench`
Future<void> main(List<String> arguments) async {
  Mongo.open(MongoConfig(url: arguments.single));
  await Bench().run();
  Mongo.close();
}

class Bench {
  static const int _keys = 20000;
  static const Duration _day = Duration(days: 1);

  final CacheStore _cache = CacheStore(MongoCacheDriver());
  final MongoCollection<BsonDocument> _plain = Mongo.database().collection(
    'plain',
  );
  final Map<String, dynamic> _value = <String, dynamic>{
    'id': 1,
    'name': 'Aye',
    'tags': <String>['dart', 'mongo'],
    'text': 'x' * 400,
  };

  Future<void> run() async {
    await Mongo.database().collection('cache').drop();
    await _plain.drop();
    for (int i = 0; i < _keys; i++) {
      await Future.wait(<Future<void>>[_put(i), _updateOne(i)]);
    }
    Map<String, Future<Object?> Function(int i)> runs =
        <String, Future<Object?> Function(int i)>{
          'driver findOne': _findOne,
          'get': _get,
          'driver updateOne': _updateOne,
          'put': _put,
          'add of a live key': _add,
          'increment': _increment,
        };
    for (int round = 0; round < 3; round++) {
      for (MapEntry<String, Future<Object?> Function(int i)> run
          in runs.entries) {
        Stopwatch time = Stopwatch()..start();
        await Future.wait(<Future<void>>[
          for (int lane = 0; lane < 16; lane++) _lane(lane, run.value),
        ]);
        int speed = _keys * 1000000 ~/ time.elapsedMicroseconds;
        // the first round is the warmup
        if (round > 0) print('${run.key.padRight(20)} $speed/s');
      }
    }
  }

  Future<void> _lane(int lane, Future<Object?> Function(int i) call) async {
    for (int i = lane; i < _keys; i += 16) {
      await call(i);
    }
  }

  Future<Object?> _get(int i) => _cache.get('key$i');
  Future<void> _put(int i) => _cache.put('key$i', _value, _day);
  Future<Object?> _add(int i) => _cache.add('key$i', _value, _day);
  Future<Object?> _increment(int i) => _cache.increment('hits${i % 100}');

  BsonDocument _id(int i) =>
      BsonDocument()..setString('_id', 'dox_cache:key$i');

  Future<Object?> _findOne(int i) => _plain.findOne(_id(i));

  Future<Object?> _updateOne(int i) => _plain.updateOne(
    _id(i),
    BsonDocument()..setDocument(
      r'$set',
      BsonDocument()
        ..setString('value', _text)
        ..setDateTime('expires_at', DateTime.now().add(_day)),
    ),
    upsert: true,
  );

  static final String _text = '{"id":1,"name":"Aye","text":"${'x' * 440}"}';
}
