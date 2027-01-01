import 'dart:ffi';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
typedef QC = Int32 Function(Pointer<Utf16>, Uint16, Uint32, Pointer<Void>, Pointer<Pointer<Void>>, Pointer<Void>);
typedef QD = int Function(Pointer<Utf16>, int, int, Pointer<Void>, Pointer<Pointer<Void>>, Pointer<Void>);
Future<String> q(String n, int type, int o) => Isolate.run(() {
  QD q = DynamicLibrary.open('dnsapi.dll').lookupFunction<QC, QD>('DnsQuery_W');
  var out = calloc<Pointer<Void>>();
  Stopwatch w = Stopwatch()..start();
  int e = q(n.toNativeUtf16(), type, o, nullptr, out, nullptr);
  return '$e/${w.elapsedMilliseconds}ms';
});
Future<void> main() async {
  String d = 'test.build.10gen.cc';
  for (int o in [0, 0x1800, 0x1808]) {
    String t = 'o${o.toRadixString(16)}';
    for (int round = 0; round < 3; round++) {
      String a = '$t-a$round.$d', b = '$t-b$round.$d', c = '$t-c$round.$d';
      List<String> s = [for (int i = 0; i < 3; i++) await q('_mongodb._tcp.$a', 33, o)];
      print('$t alone: $s');
      List<String> p = await Future.wait([q(b, 16, o), q('_mongodb._tcp.$b', 33, o)]);
      print('$t txt+srv together: $p');
      print('$t   again srv: ${[for (int i = 0; i < 4; i++) await q('_mongodb._tcp.$b', 33, o)]} txt: ${await q(b, 16, o)}');
      List<String> r = [await q(c, 16, o), await q('_mongodb._tcp.$c', 33, o), await q('_mongodb._tcp.$c', 33, o)];
      print('$t txt then srv: $r');
      print('$t 8 together: ${await Future.wait([for (int i = 0; i < 8; i++) q('_mongodb._tcp.$t-d$round.$d', 33, o)])}');
      print('$t 8 together, name that is there: ${await Future.wait([for (int i = 0; i < 8; i++) q('_mongodb._tcp.test${round + 1}.$d', 33, o)])}');
    }
  }
}
