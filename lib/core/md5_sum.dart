/// MD5 that can be taken in the middle, and carried on from there: the sum of a paper and that of the paper with marks behind it cost
/// one pass over the paper instead of two.
library;

import 'dart:typed_data';

class Md5Sum {
  Md5Sum();

  final _h = Uint32List.fromList(const [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476]);
  final _block = Uint8List(64);
  final _words = Uint32List(16);
  int _length = 0;

  Md5Sum copy() => Md5Sum()
    .._h.setAll(0, _h)
    .._block.setAll(0, _block)
    .._length = _length;

  void add(Uint8List b) {
    var i = 0, used = _length % 64;
    _length += b.length;
    if (used > 0) {
      while (used < 64 && i < b.length) {
        _block[used++] = b[i++];
      }
      if (used < 64) return;
      _mix(_block, 0);
    }
    for (; i + 64 <= b.length; i += 64) {
      _mix(b, i);
    }
    for (var k = 0; i < b.length; k++, i++) {
      _block[k] = b[i];
    }
  }

  String close() {
    final bits = _length * 8, pad = Uint8List((_length % 64 < 56 ? 64 : 128) - _length % 64);
    pad[0] = 0x80;
    var rest = bits;
    for (var k = pad.length - 8; k < pad.length; k++) {
      pad[k] = rest % 256;
      rest = rest ~/ 256;
    }
    add(pad);
    return [
      for (final h in _h)
        for (final s in const [0, 8, 16, 24]) (h >> s & 255).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  static const _turns = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21];
  static final _k = Uint32List.fromList(const [
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501, //
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
  ]);

  void _mix(Uint8List b, int from) {
    final w = _words;
    for (var i = 0, p = from; i < 16; i++, p += 4) {
      w[i] = b[p] | b[p + 1] << 8 | b[p + 2] << 16 | b[p + 3] << 24;
    }
    var a = _h[0], x = _h[1], c = _h[2], d = _h[3];
    for (var i = 0; i < 64; i++) {
      final int f, g;
      if (i < 16) {
        f = (x & c) | (~x & 0xffffffff & d);
        g = i;
      } else if (i < 32) {
        f = (d & x) | (~d & 0xffffffff & c);
        g = (5 * i + 1) & 15;
      } else if (i < 48) {
        f = x ^ c ^ d;
        g = (3 * i + 5) & 15;
      } else {
        f = c ^ (x | (~d & 0xffffffff));
        g = (7 * i) & 15;
      }
      final sum = (a + f + _k[i] + w[g]) & 0xffffffff, turn = _turns[(i >> 4) * 4 + (i & 3)];
      a = d;
      d = c;
      c = x;
      x = (x + (((sum << turn) & 0xffffffff) | (sum >> (32 - turn)))) & 0xffffffff;
    }
    _h[0] = _h[0] + a;
    _h[1] = _h[1] + x;
    _h[2] = _h[2] + c;
    _h[3] = _h[3] + d;
  }
}
