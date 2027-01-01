import 'dart:convert';
import 'dart:typed_data';

/// Percent encoding, for text that can also have other Unicode characters.
/// `Uri.decodeComponent` refuses a text that has both.
abstract final class Percent {
  /// Null when [text] has a `%` with no two hex digits after it, or its bytes
  /// are not UTF-8. A `+` stays a `+`.
  static String? decode(String text) {
    if (!text.contains('%')) return text;
    Uint8List bytes = utf8.encode(text);
    int length = 0;
    for (int i = 0; i < bytes.length; i++) {
      int byte = bytes[i];
      if (byte == 0x25) {
        if (i + 2 >= bytes.length) return null;
        int high = _hex(bytes[i + 1]);
        int low = _hex(bytes[i + 2]);
        if (high < 0 || low < 0) return null;
        byte = high << 4 | low;
        i += 2;
      }
      bytes[length++] = byte;
    }
    try {
      return utf8.decode(Uint8List.sublistView(bytes, 0, length));
    } on FormatException {
      return null;
    }
  }

  static int _hex(int char) {
    if (char >= 0x30 && char <= 0x39) return char - 0x30;
    int lower = char | 0x20;
    return lower >= 0x61 && lower <= 0x66 ? lower - 0x57 : -1;
  }
}
