/// Identifiers the local copy makes on the device.
library;

import 'dart:convert';
import 'dart:math';

final _random = Random.secure();

/// A new device key: 32 bytes from a secure source, base64 (FR-SY-04).
String newDeviceKey() =>
    base64.encode(List<int>.generate(32, (_) => _random.nextInt(256)));

/// A new replay id: a UUID version 4, lowercase, in the `"d"` format.
String newReplayId() {
  final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
  return '${hex.sublist(0, 4).join()}-${hex.sublist(4, 6).join()}-'
      '${hex.sublist(6, 8).join()}-${hex.sublist(8, 10).join()}-'
      '${hex.sublist(10).join()}';
}
