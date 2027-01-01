import 'package:dox_annotation/dox_annotation.dart';
import 'package:dox_mongo/src/json_object.dart';

/// One page of `paginate()`. A controller can return it as it is.
final class Pagination<T> implements JsonWritable {
  const Pagination({
    required this.total,
    required this.perPage,
    required this.lastPage,
    required this.currentPage,
    required this.data,
  });

  /// How many documents all pages have.
  final int total;
  final int perPage;

  /// 0 when there are no documents.
  final int lastPage;
  final int currentPage;
  final List<T> data;

  @override
  void writeJson(JsonWriter writer) {
    writer
      ..startObject()
      ..key('total')
      ..integer(total)
      ..key('per_page')
      ..integer(perPage)
      ..key('last_page')
      ..integer(lastPage)
      ..key('current_page')
      ..integer(currentPage)
      ..key('data')
      ..value(data)
      ..endObject();
  }

  /// For `jsonEncode()`.
  JsonObject toJson() => JsonObject.of(this);
}
