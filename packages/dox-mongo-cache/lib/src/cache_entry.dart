import 'package:dox_mongo/dox_mongo.dart';

/// One document of the cache collection.
final class CacheEntry {
  const CacheEntry(this.key, this.value, this.expiresAt);

  /// The `_id`: the prefix and the key.
  final String key;

  /// An `int`, or else a `String` with JSON text, secret text or the owner of a
  /// lock.
  final Object? value;

  /// In milliseconds since epoch. Null: never.
  final int? expiresAt;

  static const String keyField = '_id';
  static const String valueField = 'value';
  static const String expiresAtField = 'expires_at';

  /// The server deletes an expired document only once a minute, so each read
  /// looks at the time too.
  bool isLive(int now) {
    int? end = expiresAt;
    return end == null || end > now;
  }
}

/// Reads and writes a [CacheEntry] with no [BsonDocument] in between.
final class CacheEntryCodec implements BsonCodec<CacheEntry> {
  const CacheEntryCodec();

  static final BsonFields _fields = BsonFields(const <String>[
    CacheEntry.keyField,
    CacheEntry.valueField,
    CacheEntry.expiresAtField,
  ]);

  @override
  CacheEntry read(BsonReader reader) {
    String key = '';
    Object? value;
    int? expiresAt;
    while (true) {
      switch (reader.nextField(_fields)) {
        case 0:
          key = reader.readString();
        case 1:
          value = reader.type == BsonType.string
              ? reader.readString()
              : reader.readInt();
        case 2:
          expiresAt = reader.readDateTime().millisecondsSinceEpoch;
        case BsonFields.end:
          return CacheEntry(key, value, expiresAt);
      }
    }
  }

  @override
  void write(BsonWriter writer, CacheEntry entry) {
    writer.writeString(CacheEntry.keyField, entry.key);
    Object? value = entry.value;
    if (value is int) {
      writer.writeInt(CacheEntry.valueField, value);
    } else {
      writer.writeString(CacheEntry.valueField, value! as String);
    }
    int? expiresAt = entry.expiresAt;
    if (expiresAt != null) {
      writer.writeDateTime(
        CacheEntry.expiresAtField,
        DateTime.fromMillisecondsSinceEpoch(expiresAt, isUtc: true),
      );
    }
  }
}
