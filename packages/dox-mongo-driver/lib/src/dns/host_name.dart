import 'package:saslprep/saslprep.dart';

/// Names of hosts in the one form that can be compared: lower case ASCII, with
/// no dot at the end. `Bücher.example.` is `xn--bcher-kva.example`.
///
/// This is a security rule. A name of DNS is compared with the domain of the
/// connection string, and then used for the connection. Both must see the same
/// text.
abstract final class HostName {
  /// The dots of IDNA.
  static final RegExp _dots = RegExp('[.\u3002\uff0e\uff61]');
  static final RegExp _other = RegExp(r'[^\x00-\x7f]');
  static final RegExp _label = RegExp(r'^[a-z0-9_-]{1,63}$');

  /// Null when it is no name that a connection can use, eg. one with `[`, `:`
  /// or an empty label.
  static String? normalize(String name) {
    String text = name.replaceAll(_dots, '.');
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
    List<String> labels = <String>[];
    for (String label in text.split('.')) {
      String? ascii = _ascii(label);
      if (ascii == null || !_label.hasMatch(ascii)) return null;
      labels.add(ascii);
    }
    String result = labels.join('.');
    return result.length > 253 ? null : result;
  }

  static String? _ascii(String label) {
    if (label.length > 255) return null;
    String lower = label.toLowerCase();
    if (_other.hasMatch(label)) {
      // the normal form of Unicode (NFKC), as the nameprep of IDNA 2003
      try {
        lower = Saslprep.saslprep(
          Saslprep.saslprep(
            label,
            options: SaslprepOptions(true),
          ).toLowerCase(),
          options: SaslprepOptions(true),
        );
      } on Exception {
        return null;
      }
    }
    return _other.hasMatch(lower)
        ? 'xn--${_punycode(lower.runes.toList())}'
        : lower;
  }

  /// RFC 3492.
  static String _punycode(List<int> runes) {
    StringBuffer out = StringBuffer();
    for (int rune in runes) {
      if (rune < 0x80) out.writeCharCode(rune);
    }
    int basic = out.length;
    int done = basic;
    if (basic > 0) out.write('-');
    int n = 0x80;
    int delta = 0;
    int bias = 72;
    while (done < runes.length) {
      int next = 0x110000;
      for (int rune in runes) {
        if (rune >= n && rune < next) next = rune;
      }
      delta += (next - n) * (done + 1);
      n = next;
      for (int rune in runes) {
        if (rune < n) delta++;
        if (rune != n) continue;
        int q = delta;
        for (int k = 36; ; k += 36) {
          int t = (k - bias).clamp(1, 26);
          if (q < t) break;
          out.writeCharCode(_digit(t + (q - t) % (36 - t)));
          q = (q - t) ~/ (36 - t);
        }
        out.writeCharCode(_digit(q));
        bias = _adapt(delta, done + 1, isFirst: done == basic);
        delta = 0;
        done++;
      }
      delta++;
      n++;
    }
    return out.toString();
  }

  /// `a` to `z`, then `0` to `9`.
  static int _digit(int value) => value < 26 ? 0x61 + value : 0x16 + value;

  static int _adapt(int delta, int count, {required bool isFirst}) {
    int left = isFirst ? delta ~/ 700 : delta ~/ 2;
    left += left ~/ count;
    int k = 0;
    for (; left > 455; k += 36) {
      left ~/= 35;
    }
    return k + 36 * left ~/ (left + 38);
  }
}
