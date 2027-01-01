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

  /// True when an import with the prefix of [import] gives [name] of the library
  /// [home] to [library]. It also finds a name that is not generated yet.
  static bool isVisible(
    LibraryImport import,
    LibraryElement library,
    LibraryElement home,
    String name,
  ) {
    String? prefix = import.prefix?.element.name;
    for (LibraryFragment fragment in library.fragments) {
      for (LibraryImport each in fragment.libraryImports) {
        if (each.prefix?.element.name == prefix &&
            _allows(each.combinators, name) &&
            _gives(each.importedLibrary, home, name, <LibraryElement>{})) {
          return true;
        }
      }
    }
    return false;
  }

  /// True when [library] is [home], or exports [name] of it.
  static bool _gives(
    LibraryElement? library,
    LibraryElement home,
    String name,
    Set<LibraryElement> seen,
  ) {
    if (library == home) return true;
    if (library == null || !seen.add(library)) return false;
    for (LibraryFragment fragment in library.fragments) {
      for (LibraryExport export in fragment.libraryExports) {
        if (_allows(export.combinators, name) &&
            _gives(export.exportedLibrary, home, name, seen)) {
          return true;
        }
      }
    }
    return false;
  }

  /// False for a `show` without [name], or a `hide` with it.
  static bool _allows(List<NamespaceCombinator> combinators, String name) {
    for (NamespaceCombinator combinator in combinators) {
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
