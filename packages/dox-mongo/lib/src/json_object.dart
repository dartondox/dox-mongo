import 'dart:convert';

import 'package:dox_annotation/dox_annotation.dart';

/// What `toJson()` gives: `jsonEncode()` can write it.
///
/// To read a value, use the model and not this.
extension type const JsonObject._(Map<String, Object?> _fields) {
  /// The JSON that [object] writes, which must be a JSON object.
  factory JsonObject.of(JsonWritable object) =>
      JsonObject._(TreeWriter.valueOf(object)! as Map<String, Object?>);
}

/// Makes the maps that `jsonEncode()` needs from a [JsonWritable]. So a class
/// has one place for its JSON.
final class TreeWriter implements JsonWriter {
  TreeWriter._();

  Object? _root;
  final List<Map<String, Object?>> _open = <Map<String, Object?>>[];
  String _key = '';

  static Object? valueOf(Object? value) {
    switch (value) {
      case JsonWritable():
        TreeWriter writer = TreeWriter._();
        value.writeJson(writer);
        return writer._root;
      case List<Object?>():
        return <Object?>[for (Object? item in value) valueOf(item)];
      case DateTime():
        return value.toIso8601String();
    }
    return value;
  }

  void _add(Object? value) =>
      _open.isEmpty ? _root = value : _open.last[_key] = value;

  @override
  void startObject() {
    Map<String, Object?> fields = <String, Object?>{};
    _add(fields);
    _open.add(fields);
  }

  @override
  void key(String key) => _key = key;

  @override
  void endObject() => _open.removeLast();

  @override
  void string(String? value) => _add(value);

  @override
  void integer(int? value) => _add(value);

  @override
  void boolean(bool? value) => _add(value);

  @override
  void dateTime(DateTime? value) => _add(value?.toIso8601String());

  @override
  void value(Object? value) => _add(valueOf(value));

  // only DocumentCodec writes one, and it is a whole value
  @override
  void run(JsonRun run) => _add(jsonDecode(utf8.decode(run.bytes)));
}
