import 'package:source_gen/source_gen.dart';

/// A wrong class or field of the app. The build shows the line of the element.
final class ModelError extends InvalidGenerationSource {
  /// [hint]: how to fix it. The build does not show `todo`, so it goes in the
  /// message.
  ModelError(String message, {String? hint, super.element})
    : super(hint == null ? message : '$message\n$hint');
}
