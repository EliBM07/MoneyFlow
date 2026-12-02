import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

/// Encodes Firestore snapshots for local conflict retention.
String encodeSyncSnapshot(Map<String, dynamic> snapshot) {
  dynamic normalize(Object? value) {
    if (value is Timestamp) return value.toDate().toUtc().toIso8601String();
    if (value is DateTime) return value.toIso8601String();
    if (value is Map) {
      return value.map(
        (key, nested) => MapEntry(key.toString(), normalize(nested)),
      );
    }
    if (value is Iterable) return value.map(normalize).toList();
    if (value == null || value is String || value is num || value is bool) {
      return value;
    }
    return value.toString();
  }

  return jsonEncode(normalize(snapshot));
}
