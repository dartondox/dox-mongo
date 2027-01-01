import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_mongo_driver/src/mongo_exception.dart';
import 'package:ffi/ffi.dart';

typedef _InitC = Int32 Function(Pointer<Uint8>);
typedef _Init = int Function(Pointer<Uint8>);
typedef _CloseC = Void Function(Pointer<Uint8>);
typedef _Close = void Function(Pointer<Uint8>);
typedef _QueryC = Int32 Function(
  Pointer<Uint8>,
  Pointer<Utf8>,
  Int32,
  Int32,
  Pointer<Uint8>,
  Int32,
);
typedef _Query = int Function(
  Pointer<Uint8>,
  Pointer<Utf8>,
  int,
  int,
  Pointer<Uint8>,
  int,
);

/// The resolver of Linux and macOS.
///
/// Only the calls with a state of their own (`res_nquery`). Never `res_query`:
/// on macOS, two of them at the same time hang for ever.
abstract final class PosixDns {
  /// `struct __res_state` has 568 bytes on Linux (glibc, 64 bit) and 552 on
  /// macOS. The rest is for a system that has more.
  static const int _stateSize = 4096;

  /// The longest DNS message.
  static const int _answerSize = 0xffff;
  static const int _headerSize = 12;
  static const int _classIn = 1;

  /// The raw answer for [name]. Only its header when it has no records. Blocks
  /// until the server answers, or the OS gives up.
  static Uint8List ask(String name, int type) => using((Arena arena) {
    List<DynamicLibrary> libraries = _libraries();
    _Init init = _find(
      libraries,
      'ninit',
    ).cast<NativeFunction<_InitC>>().asFunction();
    _Query query = _find(
      libraries,
      'nquery',
    ).cast<NativeFunction<_QueryC>>().asFunction();
    // macOS keeps memory after nclose
    _Close close = _find(
      libraries,
      Platform.isMacOS ? 'ndestroy' : 'nclose',
    ).cast<NativeFunction<_CloseC>>().asFunction();
    // the arena gives zeros
    Pointer<Uint8> state = arena<Uint8>(_stateSize);
    Pointer<Uint8> answer = arena<Uint8>(_answerSize);
    if (init(state) != 0) {
      throw const MongoException('can not read the DNS settings of the system');
    }
    int length;
    try {
      length = query(
        state,
        name.toNativeUtf8(allocator: arena),
        _classIn,
        type,
        answer,
        _answerSize,
      );
    } finally {
      close(state);
    }
    if (length > _answerSize) {
      throw const MongoException('the answer from DNS is too long');
    }
    // An error is also a name with no records. The header says it.
    if (length < _headerSize) length = _headerSize;
    return Uint8List.fromList(answer.asTypedList(length));
  });

  static List<DynamicLibrary> _libraries() {
    List<DynamicLibrary> found = <DynamicLibrary>[];
    // new versions of glibc have all of it in libc
    for (String name
        in Platform.isMacOS
            ? const <String>['/usr/lib/libresolv.9.dylib']
            : const <String>['libresolv.so.2', 'libc.so.6']) {
      try {
        found.add(DynamicLibrary.open(name));
      } on ArgumentError {
        // the other one can be there
      }
    }
    return found;
  }

  static Pointer<Void> _find(List<DynamicLibrary> libraries, String name) {
    String symbol = Platform.isMacOS ? 'res_9_$name' : 'res_$name';
    for (DynamicLibrary library in libraries) {
      for (String text in <String>[symbol, '__$symbol']) {
        if (library.providesSymbol(text)) return library.lookup<Void>(text);
      }
    }
    throw const MongoException(
      'this system has no DNS resolver for "mongodb+srv://". Use "mongodb://" '
      'with all hosts',
    );
  }
}
