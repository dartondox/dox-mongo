import 'dart:typed_data';

import 'package:dox_mongo_driver/bson.dart';
import 'package:test/test.dart';

void main() {
  test('the codec of a document reads and writes only the fields', () {
    BsonDocument row = BsonDocument()
      ..setInt('a', 1)
      ..setDocument('b', BsonDocument()..setString('c', 'x'));
    const BsonDocumentCodec codec = BsonDocumentCodec();
    BsonWriter writer = BsonWriter()..startDocument();
    codec.write(writer, row);
    writer.end();
    expect(writer.toBytes(), row.toBytes());
    BsonReader reader = BsonReader(writer.toBytes());
    expect(codec.read(reader).toBytes(), row.toBytes());
    expect(reader.next(), isFalse);
  });

  test('a text that was cut in the middle of a character', () {
    Uint8List bytes =
        (BsonDocument()
              ..setString('e', 'abcé')
              ..setInt('n', 1))
            .toBytes();
    // the last byte of the é
    bytes[bytes.indexOf(0xA9)] = 0x20;
    expect(
      () => (BsonReader(bytes)..next()).readString(),
      throwsA(isA<BsonException>()),
    );
    BsonReader reader = BsonReader(bytes)..next();
    expect(reader.readBrokenString(), 'abc\uFFFD ');
    reader.next();
    expect(reader.readInt(), 1);
    expect(reader.readBrokenString, throwsStateError);
  });
}
