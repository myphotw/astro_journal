import 'package:astro_journal/data/models/capture_filters_field.dart';
import 'package:astro_journal/data/models/exif_info.dart';
import 'package:astro_journal/data/models/gallery_item.dart';
import 'package:astro_journal/data/models/gallery_observation_projection.dart';
import 'package:astro_journal/data/models/shooting_record.dart';
import 'package:flutter_test/flutter_test.dart';

const _example = {
  'source': 'external',
  'filterId': '12345678-1234-1234-1234-123456789abc',
  'filterType': 'Hα/OIII',
  'productNameSnapshot': '촬영 당시',
};
const _base = <String, dynamic>{
  'record_id': 'record-1',
  'revision': 3,
  'catalog_object_id': 'M42',
  'captured_at': '2026-12-03T10:00:00Z',
  'favorite': false,
  'representative': false,
  'file_id': 'sha',
  'thumbnail_url': '/thumb',
  'preview_url': '/preview',
  'original_url': '/original',
};

void main() {
  test('Gallery wire and cache retain missing, null, empty and populated values', () {
    final inputs = <Map<String, dynamic>>[
      _base,
      {..._base, 'capture_filters': null},
      {..._base, 'capture_filters': const []},
      {..._base, 'capture_filters': const [_example]},
    ];
    for (final input in inputs) {
      final item = GalleryItem.fromJson(input);
      final cached = GalleryItem.fromJson(item.copyWith(revision: 4).toJson());
      expect(cached.captureFilters.isPresent, input.containsKey('capture_filters'));
      expect(cached.captureFilters.toWire(), input['capture_filters']);
      expect(cached.revision, 4);
    }
    final invalid = CaptureFiltersField.fromMap({
      'capture_filters': [_example, {'source': 'invalid'}],
    });
    expect(invalid.isPresent, isFalse);
    expect(invalid.confirms(CaptureFiltersField.fromMap({
      'capture_filters': [_example],
    })), isFalse);
  });

  test('legacy values survive missing and unacknowledged null; acknowledged null clears', () {
    final local = ShootingRecord(
      id: 'legacy-local',
      celestialObjectId: 'M42',
      capturedAt: DateTime.utc(2026),
      createdAt: DateTime.utc(2026),
      exif: ExifInfo.placeholder(filename: 'legacy.jpg').copyWith(
        filter: 'Legacy LP',
        captureFilters: CaptureFiltersField.fromMap({
          'capture_filters': [_example],
        }).value,
      ),
    );
    GalleryObservationProjection projection(Map<String, dynamic> fields) =>
        GalleryObservationProjection.fromGalleryItem(
          GalleryItem.fromJson({..._base, ...fields}),
        );
    expect(projection({}).toShootingRecord(localRecord: local).exif!.captureFilters, hasLength(1));
    final cleared = projection({'capture_filters': null});
    expect(cleared.toShootingRecord(localRecord: local).exif!.captureFilters, hasLength(1));
    expect(
      cleared.toShootingRecord(localRecord: local, captureFiltersAcknowledged: true).exif!.captureFilters,
      isNull,
    );
    final empty = projection({'capture_filters': const []}).toShootingRecord(localRecord: local);
    expect(empty.exif!.captureFilters, isEmpty);
    expect(empty.exif!.filter, 'Legacy LP');
    final pulled = projection({'capture_filters': const [_example]}).toShootingRecord();
    expect(pulled.id, 'remote:record-1');
    expect(pulled.exif!.captureFilters!.single.toJson(), _example);
  });
}
