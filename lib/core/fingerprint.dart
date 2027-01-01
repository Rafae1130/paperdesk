import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;

/// Tells one row of bytes from another.
typedef Fingerprint = ({int size, String md5});

Fingerprint fingerprintOf(Uint8List bytes) => (size: bytes.length, md5: '${md5.convert(bytes)}');
