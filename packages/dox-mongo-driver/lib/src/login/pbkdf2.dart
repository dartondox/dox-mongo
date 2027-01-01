import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// PBKDF2 with HMAC-SHA-256 and a key of 32 bytes.
///
/// `package:crypto` does the start. But its HMAC hashes the password again in
/// each round and makes new objects, and MongoDB wants 15000 rounds for each
/// login. This one keeps the two states after the password. So a round is two
/// blocks in place of four, with no allocation.
final class Pbkdf2 {
  Pbkdf2(Uint8List password) : _password = password {
    Uint8List key = Uint8List(64);
    key.setAll(
      0,
      password.length > 64 ? sha256.convert(password).bytes : password,
    );
    _afterKey(key, 0x36, _inner);
    _afterKey(key, 0x5c, _outer);
  }

  final Uint8List _password;

  /// The states of SHA-256 after the block with the password.
  final Uint32List _inner = Uint32List(8);
  final Uint32List _outer = Uint32List(8);

  /// The block to hash in its first 16 words. The others are work space.
  final Uint32List _words = Uint32List(64);

  void _afterKey(Uint8List key, int pad, Uint32List state) {
    ByteData data = ByteData.sublistView(key);
    int pads = pad * 0x01010101;
    for (int i = 0; i < 16; i++) {
      _words[i] = data.getUint32(i * 4) ^ pads;
    }
    _hash(_start, state);
  }

  /// Blocks the isolate for all [rounds].
  Uint8List derive(List<int> salt, int rounds) {
    Digest first = Hmac(sha256, _password).convert(<int>[...salt, 0, 0, 0, 1]);
    ByteData data = ByteData.sublistView(Uint8List.fromList(first.bytes));
    Uint32List words = _words;
    Uint32List sum = Uint32List(8);
    for (int i = 0; i < 8; i++) {
      sum[i] = words[i] = data.getUint32(i * 4);
    }
    // a block has always one digest, the end mark, and the size in bits: the
    // block of the password and the digest
    words.fillRange(8, 15, 0);
    words[8] = 0x80000000;
    words[15] = (64 + 32) * 8;
    for (int round = 1; round < rounds; round++) {
      _hash(_inner, words);
      _hash(_outer, words);
      for (int i = 0; i < 8; i++) {
        sum[i] ^= words[i];
      }
    }
    ByteData out = ByteData(32);
    for (int i = 0; i < 8; i++) {
      out.setUint32(i * 4, sum[i]);
    }
    return out.buffer.asUint8List();
  }

  /// One block of SHA-256 (FIPS 180-4) from [_words], after [state]. The new
  /// state goes to the first 8 words of [out], which can be [_words].
  ///
  /// A word has 32 bits, an int 64. So the high half of a sum has no meaning,
  /// and only the variables of the next round are cut. A rotation is a shift of
  /// a number that has the word two times.
  void _hash(Uint32List state, Uint32List out) {
    Uint32List w = _words;
    Uint32List k = _constants;
    for (int i = 16; i < 64; i++) {
      int x = w[i - 15];
      int y = w[i - 2];
      int xx = x | x << 32;
      int yy = y | y << 32;
      w[i] =
          w[i - 16] +
          w[i - 7] +
          ((xx >>> 7) ^ (xx >>> 18) ^ (x >>> 3)) +
          ((yy >>> 17) ^ (yy >>> 19) ^ (y >>> 10));
    }
    int a = state[0];
    int b = state[1];
    int c = state[2];
    int d = state[3];
    int e = state[4];
    int f = state[5];
    int g = state[6];
    int h = state[7];
    for (int i = 0; i < 64; i++) {
      int ee = e | e << 32;
      int aa = a | a << 32;
      int t =
          h +
          ((ee >>> 6) ^ (ee >>> 11) ^ (ee >>> 25)) +
          (g ^ (e & (f ^ g))) +
          k[i] +
          w[i];
      h = g;
      g = f;
      f = e;
      e = (d + t) & 0xffffffff;
      d = c;
      int most = (a & b) | (c & (a | b));
      c = b;
      b = a;
      a = (t + ((aa >>> 2) ^ (aa >>> 13) ^ (aa >>> 22)) + most) & 0xffffffff;
    }
    out[0] = state[0] + a;
    out[1] = state[1] + b;
    out[2] = state[2] + c;
    out[3] = state[3] + d;
    out[4] = state[4] + e;
    out[5] = state[5] + f;
    out[6] = state[6] + g;
    out[7] = state[7] + h;
  }

  static final Uint32List _start = Uint32List.fromList(const <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ]);

  static final Uint32List _constants = Uint32List.fromList(const <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, //
    0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc,
    0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
    0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
    0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
    0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ]);
}
