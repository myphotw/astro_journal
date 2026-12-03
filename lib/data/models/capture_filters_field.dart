import 'capture_filter_snapshot.dart';

/// Presence-aware wire value shared by record mutations and Gallery reads.
final class CaptureFiltersField {
  const CaptureFiltersField.absent() : isPresent = false, value = null;
  const CaptureFiltersField.present(this.value) : isPresent = true;

  static const key = 'capture_filters';
  // Local-only metadata in the existing Outbox payload, never sent over HTTP.
  static const syncKey = 'capture_filters_sync';
  static const confirmed = 'confirmed';
  static const unconfirmed = 'unconfirmed';
  final bool isPresent;
  final List<CaptureFilterSnapshot>? value;

  factory CaptureFiltersField.fromMap(Map<String, Object?> map) {
    if (!map.containsKey(key)) return const CaptureFiltersField.absent();
    final raw = map[key];
    if (raw == null) return const CaptureFiltersField.present(null);
    final decoded = CaptureFilterSnapshot.decodeList(raw);
    // Do not acknowledge or overwrite a snapshot with a partially parsed list.
    if (raw is! List || decoded == null || decoded.length != raw.length) {
      return const CaptureFiltersField.absent();
    }
    return CaptureFiltersField.present(decoded);
  }

  Object? toWire() => value?.map((item) => item.toJson()).toList();

  bool confirms(CaptureFiltersField requested) =>
      isPresent && requested.isPresent && sameValues(value, requested.value);

  static bool sameValues(
    List<CaptureFilterSnapshot>? first,
    List<CaptureFilterSnapshot>? second,
  ) {
    if (first == null || second == null) return first == second;
    if (first.length != second.length) return false;
    for (var i = 0; i < first.length; i++) {
      final a = first[i], b = second[i];
      if (a.key != b.key ||
          a.filterType != b.filterType ||
          a.productNameSnapshot != b.productNameSnapshot) {
        return false;
      }
    }
    return true;
  }
}
