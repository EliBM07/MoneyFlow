import 'dart:math';

final Random _secureRandom = Random.secure();

/// Creates an RFC 4122 version 4 UUID without an additional package.
String newSyncId() {
  final bytes = List<int>.generate(16, (_) => _secureRandom.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;

  final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}

/// Stable identity for predefined records that must converge across devices.
/// This is an identifier, not a cryptographic digest or a security token.
String stableSyncId(String namespace, String value) {
  final input = '$namespace\u0000$value'.codeUnits;
  final seeds = [0x811c9dc5, 0x9e3779b9, 0x85ebca6b, 0xc2b2ae35];
  final words = <int>[];
  for (var seedIndex = 0; seedIndex < seeds.length; seedIndex++) {
    var hash = seeds[seedIndex];
    for (final unit in input) {
      hash = ((hash ^ unit) * (0x01000193 + seedIndex * 2)) & 0xffffffff;
    }
    words.add(hash);
  }
  final bytes = <int>[
    for (final word in words)
      ...[
        (word >> 24) & 0xff,
        (word >> 16) & 0xff,
        (word >> 8) & 0xff,
        word & 0xff,
      ],
  ];
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}
