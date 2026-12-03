import 'package:astro_journal/data/models/exif_info.dart';
import 'package:astro_journal/data/models/gallery_item.dart';
import 'package:astro_journal/data/models/gallery_observation_projection.dart';
import 'package:astro_journal/data/models/shooting_record.dart';
import 'package:astro_journal/services/metadata_format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Gallery integration converts UI minutes to rounded integer seconds', () {
    expect(MetadataFormat.integrationSecondsFromMinutesInput(''), isNull);
    expect(MetadataFormat.integrationSecondsFromMinutesInput('0'), 0);
    expect(MetadataFormat.integrationSecondsFromMinutesInput('1.25'), 75);
    expect(MetadataFormat.integrationSecondsFromMinutesInput('1.234'), 74);
  });

  test('unitless UI minutes are not parsed as stored seconds', () {
    expect(MetadataFormat.integrationSecondsFromMinutesInput('90'), 5400);
    expect(MetadataFormat.integrationSecondsFromExposure('90'), 90);
    expect(MetadataFormat.integrationSecondsFromExposure('1분30초'), 90);
  });

  test('legacy exif JSON remains readable without canonical Gallery fields', () {
    final exif = ExifInfo.fromJson(const {
      'filename': 'legacy.fit',
      'equipment': 'Legacy free text',
      'exposure': '30분',
    });

    expect(exif.equipment, 'Legacy free text');
    expect(exif.exposure, '30분');
    expect(exif.equipmentId, isNull);
    expect(exif.integrationSeconds, isNull);
  });

  test('canonical Gallery identity survives exif JSON round trip', () {
    const original = ExifInfo(
      filename: 'linked.fit',
      size: '',
      date: '',
      equipment: 'Canonical Draco',
      equipmentId: '11111111-1111-4111-8111-111111111111',
      equipmentNameSnapshot: 'Original Draco',
      equipmentIsActive: false,
      equipmentDeleted: true,
      focal: '',
      fstop: '',
      exposure: '1분15초',
      integrationSeconds: 75,
      iso: '',
      resolution: '',
      address: 'Stored address',
      addressIsCanonical: true,
    );

    final restored = ExifInfo.fromJson(original.toJson());

    expect(restored.equipmentId, original.equipmentId);
    expect(restored.equipmentNameSnapshot, 'Original Draco');
    expect(restored.equipmentDeleted, isTrue);
    expect(restored.integrationSeconds, 75);
    expect(restored.address, 'Stored address');
    expect(restored.addressIsCanonical, isTrue);
  });

  test('Gallery refresh and unrelated metadata copies preserve local filter snapshots', () {
    final captureDate = DateTime.utc(2026, 10, 12);
    const snapshots = [
      {
        'source': 'external',
        'filterId': '00000000-0000-4000-8000-000000000031',
        'filterType': 'SII/OIII',
        'productNameSnapshot': '촬영 당시 제품명',
      },
    ];
    final remote = GalleryObservationProjection.fromGalleryItem(GalleryItem(
      backendRecordId: 'server-record', revision: 2, catalogObjectId: 'M42',
      capturedAt: captureDate, favorite: false, representative: false,
      backendFileId: 'server-file', thumbnailUrl: '', previewUrl: '', originalUrl: '',
      memo: 'server memo', equipmentFieldsPresent: true, equipmentDeleted: true,
    ));
    final local = ShootingRecord(
      id: 'local-record', celestialObjectId: 'M42', capturedAt: captureDate,
      createdAt: captureDate,
      exif: ExifInfo.fromJson(const {'captureFilters': snapshots}),
    );
    final projected = remote.toShootingRecord(localRecord: local);
    expect(projected.exif!.toJson()['captureFilters'], snapshots);
    final edited = projected.copyWith(memo: 'new memo', exif: projected.exif!.copyWith(lat: 37));
    expect(ShootingRecord.fromMap(edited.toMap()).exif!.toJson()['captureFilters'], snapshots);
    expect(remote.toShootingRecord().exif!.captureFilters, isNull);
  });
}
