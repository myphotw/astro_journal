import 'astro_filter.dart';

/// A filter as it was selected for a capture, independent of any live link.
final class CaptureFilterSnapshot {
  const CaptureFilterSnapshot({
    required this.source,
    required this.filterId,
    required this.filterType,
    required this.productNameSnapshot,
  });

  factory CaptureFilterSnapshot.fromAvailable(AvailableEquipmentFilter filter) =>
      CaptureFilterSnapshot(
        source: filter.source,
        filterId: filter.filterId,
        filterType: filter.type,
        productNameSnapshot: filter.productName,
      );

  factory CaptureFilterSnapshot.fromJson(Map<String, dynamic> json) =>
      CaptureFilterSnapshot(
        source: switch (json['source']) {
          'built_in' => AvailableFilterSource.builtIn,
          'external' => AvailableFilterSource.external,
          _ => throw const FormatException('Unknown capture filter source.'),
        },
        filterId: parseAstroFilterId(json, 'filterId'),
        filterType: AstroFilterType.fromWire(json['filterType']),
        productNameSnapshot: filterProductName(json['productNameSnapshot']),
      );

  final AvailableFilterSource source;
  final String filterId;
  final AstroFilterType filterType;
  final String productNameSnapshot;

  (AvailableFilterSource, String) get key => (source, filterId);

  String get sourceLabel => source == AvailableFilterSource.builtIn ? '내장' : '외부';

  String get displayLabel => '$productNameSnapshot · ${filterType.wireValue} · $sourceLabel';

  Map<String, Object?> toJson() => {
    'source': source == AvailableFilterSource.builtIn ? 'built_in' : 'external',
    'filterId': filterId,
    'filterType': filterType.wireValue,
    'productNameSnapshot': productNameSnapshot,
  };

  static List<CaptureFilterSnapshot>? decodeList(Object? value) {
    if (value is! List) return null;
    if (value.isEmpty) return const [];
    final result = <CaptureFilterSnapshot>[];
    final seen = <(AvailableFilterSource, String)>{};
    for (final item in value) {
      if (item is! Map<String, dynamic>) continue;
      try {
        final filter = CaptureFilterSnapshot.fromJson(item);
        if (seen.add(filter.key)) result.add(filter);
      } on FormatException {
        // An invalid optional snapshot must not prevent opening the photo.
      }
    }
    return result.isEmpty ? null : List.unmodifiable(result);
  }
}
