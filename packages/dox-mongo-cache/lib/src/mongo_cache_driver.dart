import 'dart:convert' as sdk show jsonDecode, jsonEncode, utf8;

import 'package:dox_cache/dox_cache.dart';
import 'package:dox_convert/dox_convert.dart';
import 'package:dox_mongo/dox_mongo.dart';

import 'cache_entry.dart';
import 'mongo_cache_lock.dart';

/// Keeps cache items in a MongoDB collection, so all servers that use the same
/// database share the cache, the locks and the sessions. It works on one
/// server and on a replica set.
///
/// A document has these fields:
/// - `_id`: [prefix] + the key.
/// - `value`: the value as JSON text. A plain `int` is a number, so that the
///   server can count with it.
/// - `expires_at`: a date. Without it, the item never expires.
///
/// An expired item reads as a miss. The server deletes it a little later,
/// through the index on `expires_at`. The first write with a ttl makes that
/// index.
///
/// Locks are documents in the same collection: the key is [prefix] + `lock:` +
/// name, the value is the owner token.
///
/// Each call is one atomic command, so two servers never both win. Only
/// [putMany] is many writes, and [increment] runs a second command for an
/// expired item, or when another caller made the item at the same time.
///
/// Times come from the [CacheClock] of this server, not the database. Keep the
/// clocks of the servers in sync. When two clocks differ, a key or a lock can
/// end early by that difference.
///
/// Cache calls are never a part of a `Mongo.transaction()`: they take effect at
/// once, and stay when the transaction rolls back.
///
/// Reads go where the connection string sends them. With a `readPreference`
/// for secondaries, a read can miss the last write. Give the store its own
/// [connection] then.
///
/// With an [encrypter], every value is encrypted before it is written. A plain
/// `int` stays a number, the same as the Redis driver. A value that can not be
/// decrypted reads as a miss.
class MongoCacheDriver extends CacheDriver {
  /// A [prefix] that does not end with `:` gets one, so `flush` of the prefix
  /// `app` never deletes the keys of `app2`.
  MongoCacheDriver({
    this.connection = Mongo.defaultName,
    this.collection = defaultCollection,
    String prefix = CacheConstants.defaultPrefix,
    this._clock = const CacheClock(),
    this.encrypter,
  }) : prefix = RedisDriver.withSeparator(prefix);

  /// The collection when the store sets none.
  static const String defaultCollection = 'cache';

  /// The driver name in the store config: `'driver': 'mongo'`.
  static const String driverName = 'mongo';

  /// Store config keys of this driver.
  static const String collectionOption = 'collection';
  static const String connectionOption = 'connection';

  /// The biggest document of MongoDB.
  static const int maxDocumentBytes = 16 * 1024 * 1024;

  /// More than the names, types and lengths of the fields of a document need.
  static const int _fieldBytes = 64;

  /// Runs of a write that another caller gets in the way of. Each time, that
  /// other one made progress.
  static const int _writeTries = 20;

  /// Error codes of the server for an `$inc`.
  static const int _badValue = 2;
  static const int _typeMismatch = 14;

  /// An index on the same field, or with the same name, has other options.
  static const int _otherOptions = 85;
  static const int _otherKeys = 86;

  /// The name of a `MongoConfig`.
  final String connection;

  /// The name of the cache collection.
  final String collection;

  @override
  final String prefix;

  final CacheClock _clock;

  /// Encrypts the values. Null means plain JSON.
  final CacheEncrypter? encrypter;

  MongoDatabase? _database;
  late MongoCollection<CacheEntry> _collection;

  bool _hasIndex = false;

  /// The app can open the connection again, eg. in tests.
  MongoCollection<CacheEntry> get _entries {
    MongoDatabase database = Mongo.database(connection);
    if (!identical(database, _database)) {
      _database = database;
      _collection = database
          .collection(collection)
          .withCodec(const CacheEntryCodec());
      _hasIndex = false;
    }
    return _collection;
  }

  // ---- read ----

  @override
  Future<dynamic> get(String key) async => _decode(await _liveValue(key));

  /// The stored JSON text. No decode.
  @override
  Future<String?> getRaw(String key) async {
    Object? value = await _liveValue(key);
    if (value is int) return '$value';
    String? text = _plainText(value as String?);
    return text == null ? null : CacheDriver.liveText(text);
  }

  Future<Object?> _liveValue(String key) async {
    CacheEntry? entry = await _entries.findOne(_byKey(prefix + key));
    return entry != null && entry.isLive(_clock.nowMs()) ? entry.value : null;
  }

  /// One query for all keys.
  @override
  Future<Map<String, dynamic>> many(List<String> keys) async {
    if (keys.isEmpty) return <String, dynamic>{};
    BsonDocument filter = BsonDocument()
      ..setDocument(
        CacheEntry.keyField,
        BsonDocument()..setArray(
          r'$in',
          BsonArray.strings(<String>[for (String key in keys) prefix + key]),
        ),
      );
    Map<String, Object?> found = <String, Object?>{};
    int now = _clock.nowMs();
    await for (CacheEntry entry in _entries.find(filter)) {
      if (entry.isLive(now)) found[entry.key] = entry.value;
    }
    return <String, dynamic>{
      for (String key in keys) key: _decode(found[prefix + key]),
    };
  }

  // ---- write ----

  @override
  Future<void> put(String key, Object? value, Duration? ttl) async {
    await _replace(<CacheEntry>[_entry(key, value, _expiresAt(ttl))]);
  }

  /// All writes in one command. They are not a transaction, which one server
  /// alone does not have: after an error, some of them can be done.
  @override
  Future<void> putMany(Map<String, Object?> values, Duration? ttl) async {
    if (values.isEmpty) return;
    int? expiresAt = _expiresAt(ttl);
    await _replace(<CacheEntry>[
      for (MapEntry<String, Object?> item in values.entries)
        _entry(item.key, item.value, expiresAt),
    ]);
  }

  Future<void> _replace(List<CacheEntry> entries) async {
    MongoCollection<CacheEntry> collection = _entries;
    if (entries.first.expiresAt != null && !_hasIndex) {
      await _makeIndex(collection);
    }
    List<MongoWrite<CacheEntry>> writes = <MongoWrite<CacheEntry>>[
      for (CacheEntry entry in entries)
        ReplaceOne<CacheEntry>(_byKey(entry.key), entry, upsert: true),
    ];
    for (int run = 1; ; run++) {
      try {
        await collection.bulkWrite(writes, ordered: false);
        return;
      } on MongoWriteException catch (e) {
        List<MongoWriteError> others = <MongoWriteError>[
          for (MongoWriteError error in e.errors)
            if (!error.isDuplicateKey) error,
        ];
        if (others.isNotEmpty || e.concernError != null) {
          // without the duplicates: their text has the key
          throw MongoWriteException(
            errors: others,
            concernError: e.concernError,
            result: e.result,
            labels: e.labels,
          );
        }
        // two upserts of a new key at the same time: the second one finds the
        // document now
        if (run == _writeTries) throw _busy;
        writes = <MongoWrite<CacheEntry>>[
          for (MongoWriteError error in e.errors) writes[error.index],
        ];
      }
    }
  }

  /// The error of the server has the key, and that can be a secret, eg. the id
  /// of a session.
  static const MongoException _busy = MongoException(
    'the cache write met a duplicate key $_writeTries times in a row',
  );

  @override
  Future<bool> add(String key, Object? value, Duration? ttl) async {
    return _insertIfMissing(_entry(key, value, _expiresAt(ttl)));
  }

  /// One upsert that looks for an expired document: it replaces that one, or
  /// makes a new one. For a live key, the new one is a duplicate.
  Future<bool> _insertIfMissing(CacheEntry entry) async {
    MongoCollection<CacheEntry> entries = _entries;
    if (entry.expiresAt != null && !_hasIndex) await _makeIndex(entries);
    try {
      await entries.replaceOne(
        _ifExpired(entry.key, _clock.nowMs()),
        entry,
        upsert: true,
      );
      return true;
    } on MongoWriteException catch (e) {
      if (e.isDuplicateKey) return false;
      rethrow;
    }
  }

  /// The server adds [by], and gives the new value. A missing or expired key
  /// starts at 0 with no expiry time. A live key keeps its expiry time.
  @override
  Future<int> increment(String key, int by) async {
    String fullKey = prefix + key;
    BsonDocument amount = BsonDocument()..setInt(CacheEntry.valueField, by);
    BsonDocument add = BsonDocument()..setDocument(r'$inc', amount);
    BsonDocument restart = BsonDocument()
      ..setDocument(r'$set', amount)
      ..setDocument(
        r'$unset',
        BsonDocument()..setString(CacheEntry.expiresAtField, ''),
      );
    for (int run = 1; ; run++) {
      try {
        CacheEntry? entry = await _entries.findOneAndUpdate(
          _ifLive(fullKey, _clock.nowMs()),
          add,
          upsert: true,
          returnNew: true,
        );
        return entry!.value! as int;
      } on MongoServerException catch (e) {
        if (e.code == _typeMismatch || e.code == _badValue) {
          throw StateError(
            'Cache value of "$key" is not an integer, or the increment goes '
            'past the 64-bit limit',
          );
        }
        if (!e.isDuplicateKey) rethrow;
        if (run == _writeTries) throw _busy;
      }
      // The document is there, but it was not live: it is expired, or another
      // caller made it just now. Then the next run finds it.
      CacheEntry? expired = await _entries.findOneAndUpdate(
        _ifExpired(fullKey, _clock.nowMs()),
        restart,
      );
      if (expired != null) return by;
    }
  }

  /// Deletes the live document and gives its value, so only one caller gets
  /// it.
  @override
  Future<dynamic> pull(String key) async {
    CacheEntry? entry = await _entries.findOneAndDelete(
      _ifLive(prefix + key, _clock.nowMs()),
    );
    return _decode(entry?.value);
  }

  @override
  Future<bool> touch(String key, Duration? ttl) async {
    MongoCollection<CacheEntry> entries = _entries;
    if (ttl != null && !_hasIndex) await _makeIndex(entries);
    int? expiresAt = _expiresAt(ttl);
    BsonDocument change = expiresAt == null
        ? (BsonDocument()..setDocument(
            r'$unset',
            BsonDocument()..setString(CacheEntry.expiresAtField, ''),
          ))
        : (BsonDocument()..setDocument(
            r'$set',
            BsonDocument()..set(
              CacheEntry.expiresAtField,
              BsonDateTime.fromMilliseconds(expiresAt),
            ),
          ));
    MongoUpdateResult result = await entries.updateOne(
      _ifLive(prefix + key, _clock.nowMs()),
      change,
    );
    return result.matchedCount > 0;
  }

  /// True when a document was deleted. One that expired but was not deleted yet
  /// counts too.
  @override
  Future<bool> forget(String key) => _delete(_byKey(prefix + key));

  Future<bool> _delete(BsonDocument filter) async {
    return (await _entries.deleteOne(filter)).deletedCount > 0;
  }

  /// Delete the documents of this store: the keys that start with [prefix]. Its
  /// locks go too. Other stores in the same collection keep theirs.
  @override
  Future<void> flush() async {
    if (prefix.isEmpty) {
      throw StateError(
        'MongoCacheDriver.flush needs a prefix. '
        'It will not delete the whole collection.',
      );
    }
    // A prefix ends with `:`, and `;` is the character after it. So this is a
    // part of the `_id` index, with no regex.
    String end = '${prefix.substring(0, prefix.length - 1)};';
    await _entries.deleteMany(
      BsonDocument()..setDocument(
        CacheEntry.keyField,
        BsonDocument()
          ..setString(r'$gte', prefix)
          ..setString(r'$lt', end),
      ),
    );
  }

  // ---- locks ----

  @override
  CacheLock lock(String name, Duration? ttl, [String? owner]) {
    return MongoCacheLock(this, name, ttl, owner);
  }

  /// Insert the document of the lock when it is free. True when taken.
  Future<bool> acquireLock(String name, String owner, Duration? ttl) async {
    return _insertIfMissing(CacheEntry(_lockKey(name), owner, _expiresAt(ttl)));
  }

  /// Delete the document of the lock only when [owner] holds it and it has not
  /// expired.
  Future<bool> releaseLock(String name, String owner) {
    return _delete(
      _ifLive(_lockKey(name), _clock.nowMs())
        ..setString(CacheEntry.valueField, owner),
    );
  }

  /// Delete the document of the lock, whoever holds it.
  Future<bool> forceReleaseLock(String name) => _delete(_byKey(_lockKey(name)));

  String _lockKey(String name) => '$prefix${CacheConstants.lockKeyPart}$name';

  // ---- index ----

  /// Makes the index that deletes expired documents, before the first write with
  /// a ttl. The server does nothing when it is there already. An error goes to
  /// the caller, and the next write tries again.
  Future<void> _makeIndex(MongoCollection<CacheEntry> entries) async {
    try {
      await entries.createIndexes(<MongoIndex>[
        MongoIndex(
          BsonDocument()..setInt(CacheEntry.expiresAtField, 1),
          expireAfter: Duration.zero,
          // items with no end cost nothing here
          sparse: true,
        ),
      ]);
    } on MongoServerException catch (e) {
      if (e.code != _otherOptions && e.code != _otherKeys) rethrow;
      // one that the app made is fine, when it deletes too
      if (!(await entries.listIndexes()).any(_deletesExpired)) rethrow;
    }
    _hasIndex = true;
  }

  static bool _deletesExpired(BsonDocument index) {
    BsonDocument keys = index.getDocument('key');
    return keys.length == 1 &&
        keys.contains(CacheEntry.expiresAtField) &&
        index.contains('expireAfterSeconds');
  }

  // ---- filters ----

  static BsonDocument _byKey(String fullKey) =>
      BsonDocument()..setString(CacheEntry.keyField, fullKey);

  static BsonDocument _ifExpired(String fullKey, int now) =>
      _byKey(fullKey)..setDocument(CacheEntry.expiresAtField, _until(now));

  /// `$not` also finds a document with no `expires_at`.
  static BsonDocument _ifLive(String fullKey, int now) => _byKey(fullKey)
    ..setDocument(
      CacheEntry.expiresAtField,
      BsonDocument()..setDocument(r'$not', _until(now)),
    );

  static BsonDocument _until(int now) =>
      BsonDocument()..set(r'$lte', BsonDateTime.fromMilliseconds(now));

  int? _expiresAt(Duration? ttl) =>
      ttl == null ? null : _clock.nowMs() + ttl.inMilliseconds;

  // ---- values ----

  CacheEntry _entry(String key, Object? value, int? expiresAt) {
    String fullKey = prefix + key;
    if (value is int) return CacheEntry(fullKey, value, expiresAt);
    CacheEncrypter? secret = encrypter;
    // dox_convert keeps text in a buffer: not for text that is encrypted
    String text = secret == null
        ? jsonEncode(value)
        : secret.encrypt(sdk.jsonEncode(value));
    // a character has 3 bytes at most, so a usual value needs no count
    int room = maxDocumentBytes - _fieldBytes - fullKey.length * 3;
    if (text.length * 3 > room && sdk.utf8.encode(text).length > room) {
      throw ArgumentError(
        // not the key: it can be a secret, eg. the id of a session
        'The cache value is too big: '
        'a MongoDB document has at most 16 MB',
      );
    }
    return CacheEntry(fullKey, text, expiresAt);
  }

  /// The JSON text of a [stored] text, decrypted when needed. Null for a miss,
  /// also when it can not be decrypted.
  String? _plainText(String? stored) {
    CacheEncrypter? secret = encrypter;
    if (stored == null || secret == null) return stored;
    try {
      return secret.decrypt(stored);
    } on Object {
      return null;
    }
  }

  dynamic _decode(Object? stored) {
    if (stored is int) return stored;
    String? text = _plainText(stored as String?);
    if (text == null) return null;
    return encrypter == null ? jsonDecode(text) : sdk.jsonDecode(text);
  }
}
