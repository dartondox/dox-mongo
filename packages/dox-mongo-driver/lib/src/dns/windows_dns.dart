import 'dart:ffi';

import 'package:dox_mongo_driver/src/dns/dns_message.dart';
import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:ffi/ffi.dart';

/// The start of a `DNS_RECORDW`. Its data comes after it.
final class _Record extends Struct {
  external Pointer<_Record> next;
  external Pointer<Utf16> name;
  @Uint16()
  external int type;
  @Uint16()
  external int dataLength;
  @Uint32()
  external int flags;
  @Uint32()
  external int ttl;
  @Uint32()
  external int reserved;
}

/// `DNS_SRV_DATAW`
final class _Srv extends Struct {
  external Pointer<Utf16> target;
  @Uint16()
  external int priority;
  @Uint16()
  external int weight;
  @Uint16()
  external int port;
  @Uint16()
  external int pad;
}

/// `DNS_TXT_DATAW`
final class _Txt extends Struct {
  @Uint32()
  external int count;
  @Array.variable()
  external Array<Pointer<Utf16>> strings;
}

typedef _QueryC = Int32 Function(
  Pointer<Utf16>,
  Uint16,
  Uint32,
  Pointer<Void>,
  Pointer<Pointer<_Record>>,
  Pointer<Void>,
);
typedef _Query = int Function(
  Pointer<Utf16>,
  int,
  int,
  Pointer<Void>,
  Pointer<Pointer<_Record>>,
  Pointer<Void>,
);
typedef _FreeC = Void Function(Pointer<_Record>, Int32);
typedef _Free = void Function(Pointer<_Record>, int);

/// The resolver of Windows. It reads the DNS message itself and gives a list.
abstract final class WindowsDns {
  static const int _noSuchName = 9003;
  static const int _noRecords = 9501;
  static const int _freeList = 1;

  /// - `DNS_QUERY_TREAT_AS_FQDN`: the name is complete, so never add the domains
  ///   of the system to it.
  /// - `DNS_QUERY_NO_MULTICAST`: ask only DNS servers, not every machine in the
  ///   local network. Any of them could answer.
  /// - `DNS_QUERY_BYPASS_CACHE`: with a "no such name" in the cache of Windows,
  ///   the next lookup gives the error 1460 (timeout) at once. Most hosts have no
  ///   TXT record, so this must work.
  static const int _options = 0x1000 | 0x800 | 0x8;

  static List<SrvRecord> srv(String name) => <SrvRecord>[
    for (Pointer<Void> data in _ask(name, DnsMessage.typeSrv))
      _readSrv(data.cast<_Srv>().ref),
  ];

  static SrvRecord _readSrv(_Srv data) =>
      SrvRecord(data.target.toDartString(), data.port);

  static List<String> txt(String name) => <String>[
    for (Pointer<Void> data in _ask(name, DnsMessage.typeTxt))
      _readTxt(data.cast<_Txt>().ref),
  ];

  static String _readTxt(_Txt data) => <String>[
    for (int i = 0; i < data.count; i++) data.strings[i].toDartString(),
  ].join();

  /// The data of each record with [type]. It is free after the loop.
  static Iterable<Pointer<Void>> _ask(String name, int type) sync* {
    DynamicLibrary library = DynamicLibrary.open('dnsapi.dll');
    _Query query = library.lookupFunction<_QueryC, _Query>('DnsQuery_W');
    _Free free = library.lookupFunction<_FreeC, _Free>('DnsFree');
    Arena arena = Arena();
    Pointer<Pointer<_Record>> first = arena<Pointer<_Record>>();
    try {
      int error = query(
        name.toNativeUtf16(allocator: arena),
        type,
        _options,
        nullptr,
        first,
        nullptr,
      );
      if (error == _noSuchName || error == _noRecords) return;
      if (error != 0) {
        throw MongoException('DnsQuery_W gave the error $error');
      }
      // the list also has other records, eg. the addresses of the hosts
      for (
        Pointer<_Record> record = first.value;
        record != nullptr;
        record = record.ref.next
      ) {
        if (record.ref.type == type) yield (record + 1).cast<Void>();
      }
    } finally {
      if (first.value != nullptr) free(first.value, _freeList);
      arena.releaseAll();
    }
  }
}
