import 'package:dox_annotation/dox_annotation.dart';

/// `findOrFail()` or `firstOrFail()` found no document.
///
/// In a Dox app the answer is 404. The collection and the id are not in it.
final class ModelNotFoundException extends IHttpException implements Exception {
  ModelNotFoundException(this.collection, {this.id}) {
    code = 404;
    errorCode = 'not_found';
    message = 'Not Found';
  }

  final String collection;

  /// What `findOrFail()` looked for. Null for `firstOrFail()`.
  final String? id;

  @override
  String toString() {
    String what = id == null ? '' : ' with the id $id';
    return 'ModelNotFoundException: no document$what in "$collection"';
  }
}
