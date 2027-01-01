@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:dox_mongo/dox_mongo.dart';
import 'package:dox_mongo_test_app/app/account.dart';
import 'package:test/test.dart';

import '../../dox-mongo-driver/test/replica_set.dart';
import 'app.dart';

/// The primary goes away while the app gets requests, each one a transaction.
/// Every request must end with a good answer, and with one transfer.
void main() {
  late ReplicaSet set;

  setUpAll(() async {
    set = await ReplicaSet.start();
    Mongo.open(MongoConfig(url: set.url()));
  });
  tearDownAll(Mongo.close);

  for (bool isGroups in <bool>[false, true]) {
    test('the primary dies under load, isolateGroups: $isGroups', () async {
      await set.isReady();
      await Mongo.database().collection('accounts').drop();
      await Mongo.database().collection('transfers').drop();
      await Account().insertMany(<Account>[
        for (int i = 0; i < _Load.accounts; i++)
          Account()
            ..name = 'a$i'
            ..balance = 1000,
      ]);
      App app = await App.start(<String, String>{
        'MONGO_URL': set.url(),
        'APP_ISOLATE_GROUPS': '$isGroups',
      });
      _Load load = _Load(app);
      int? dead;
      try {
        Future<void> all = load.run();
        await Future<void>.delayed(const Duration(seconds: 2));
        int primary = await set.primary();
        await set.kill(primary);
        dead = primary;
        await Future<void>.delayed(const Duration(seconds: 8));
        load.isOver = true;
        await all;
      } finally {
        if (dead != null) await set.startMember(dead);
        expect(await app.stop(), 0);
      }
      await load.check();
    });
  }
}

final class _Load {
  _Load(this._app);

  static const int accounts = 20;

  final App _app;
  final List<String> _done = <String>[];
  final List<String> _failed = <String>[];
  bool isOver = false;
  int _next = 0;
  Duration _longest = Duration.zero;

  Future<void> run() =>
      Future.wait(<Future<void>>[for (int i = 0; i < 16; i++) _user()]);

  Future<void> _user() async {
    while (!isOver) {
      int n = _next++;
      Stopwatch time = Stopwatch()..start();
      (int, Object?) answer = await _app.send(
        'POST',
        '/transfers',
        <String, String>{
          'code': 't$n',
          'from': 'a${n % accounts}',
          'to': 'a${(n * 7 + 3) % accounts}',
        },
      );
      if (time.elapsed > _longest) _longest = time.elapsed;
      answer.$1 == 200 ? _done.add('t$n') : _failed.add('$n: $answer');
    }
  }

  Future<void> check() async {
    printOnFailure('${_done.length} done, longest $_longest');
    expect(_failed, isEmpty);
    List<Transfer> transfers = await Transfer().get();
    // each one is there, and only once
    expect(
      transfers.map((Transfer t) => t.code).toList()..sort(),
      _done..sort(),
    );
    Map<String, int> balances = <String, int>{
      for (int i = 0; i < accounts; i++) 'a$i': 1000,
    };
    for (Transfer t in transfers) {
      balances[t.from!] = balances[t.from]! - 1;
      balances[t.to!] = balances[t.to]! + 1;
    }
    expect(<String, int>{
      for (Account a in await Account().get()) a.name!: a.balance!,
    }, balances);
    expect(_done.length, greaterThan(100));
    // the other members need about 2 s to elect a new one
    expect(_longest, lessThan(const Duration(seconds: 30)));
  }
}
