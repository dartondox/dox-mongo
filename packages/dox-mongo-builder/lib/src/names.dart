import 'package:analyzer/dart/element/element.dart';

/// Names of the generated code.
abstract final class Names {
  /// The same rule as the columns of dox_orm: `categoryId` is `category_id`.
  static String snakeCase(String name) {
    StringBuffer out = StringBuffer();
    for (int i = 0; i < name.length; i++) {
      String char = name[i];
      // only letters have an upper case: digits and `_` stay as they are
      if (char != char.toLowerCase() && i > 0) out.write('_');
      out.write(char.toLowerCase());
    }
    return out.toString().replaceAll(RegExp('_+'), '_');
  }

  /// [text] as a Dart literal.
  static String literal(String text) {
    String escaped = text
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll(r'$', r'\$')
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r');
    return "'$escaped'";
  }

  /// The import of [library] that gives [element], or null: it is in
  /// [library], or in one of its `dart:core` names.
  static LibraryImport? importOf(Element element, LibraryElement library) {
    String? name = element.name;
    if (name == null || element.library == library) return null;
    LibraryImport? found;
    for (LibraryFragment fragment in library.fragments) {
      for (LibraryImport import in fragment.libraryImports) {
        if (import.namespace.definedNames2[name] != element) continue;
        if (import.prefix == null) return import;
        found ??= import;
      }
    }
    return found;
  }

  /// The prefix of [element] in [library], eg. `o.`, or empty.
  static String prefixOf(Element element, LibraryElement library) {
    String? prefix = importOf(element, library)?.prefix?.element.name;
    return prefix == null ? '' : '$prefix.';
  }

  /// False when [import] has a `show` without [name], or a `hide` with it.
  static bool isVisible(LibraryImport import, String name) {
    for (NamespaceCombinator combinator in import.combinators) {
      switch (combinator) {
        case ShowElementCombinator():
          if (!combinator.shownNames.contains(name)) return false;
        case HideElementCombinator():
          if (combinator.hiddenNames.contains(name)) return false;
      }
    }
    return true;
  }
}
