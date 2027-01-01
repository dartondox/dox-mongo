import 'dart:ffi';
import 'package:ffi/ffi.dart';
typedef QC = Int32 Function(Pointer<Utf16>, Uint16, Uint32, Pointer<Void>, Pointer<Pointer<Void>>, Pointer<Void>);
typedef QD = int Function(Pointer<Utf16>, int, int, Pointer<Void>, Pointer<Pointer<Void>>, Pointer<Void>);
void main() {
  QD q = DynamicLibrary.open('dnsapi.dll').lookupFunction<QC, QD>('DnsQuery_W');
  for (String n in ['_mongodb._tcp.test4.test.build.10gen.cc','_mongodb._tcp.nope-3.test.build.10gen.cc','nope-3.test.build.10gen.cc','_mongodb._tcp.nope-3.example.com','nope-3.example.com','_mongodb._tcp.nope-3.mongodb.net','_mongodb._tcp.test1.test.build.10gen.cc','test1.test.build.10gen.cc']) {
    for (int type in [33, 16]) {
      for (int o in [0, 0x1000, 0x1800, 0x1808, 0x1802]) {
        var out = calloc<Pointer<Void>>();
        Stopwatch w = Stopwatch()..start();
        int e = q(n.toNativeUtf16(), type, o, nullptr, out, nullptr);
        print('$n type $type options ${o.toRadixString(16)}: $e list ${out.value != nullptr} ${w.elapsedMilliseconds} ms');
      }
    }
  }
}
