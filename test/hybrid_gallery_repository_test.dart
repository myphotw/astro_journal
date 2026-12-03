import 'dart:async';
import 'dart:convert';

import 'package:astro_journal/data/datasources/gallery_cache_local_datasource.dart';
import 'package:astro_journal/data/datasources/remote_gallery_datasource.dart';
import 'package:astro_journal/data/models/capture_filters_field.dart';
import 'package:astro_journal/data/models/gallery_item.dart';
import 'package:astro_journal/data/models/plate_solve_queue.dart';
import 'package:astro_journal/data/models/plate_solve_result.dart';
import 'package:astro_journal/data/repositories/hybrid_gallery_repository.dart';
import 'package:astro_journal/services/plate_solve/fits_wcs_parser.dart';
import 'package:astro_journal/services/tc_backend_settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime.utc(2026, 8, 7, 12);
  late TcBackendSettingsService settings;
  late _FakeCache cache;
  late _FakeRemote remote;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = TcBackendSettingsService();
    await settings.save(
      const TcBackendSettings(baseUrl: 'https://backend.test', enabled: true),
    );
    cache = _FakeCache();
    remote = _FakeRemote();
  });

  HybridGalleryRepository repository() => HybridGalleryRepository(
    settingsService: settings,
    cache: cache,
    remoteFactory: (_) => remote,
    now: () => now,
  );

  test('remote result is returned and cached', () async {
    remote.items = [_item('remote')];

    final result = await repository().getAll();

    expect(result.single.backendFileId, 'remote');
    expect(result.single.syncedAt, now);
    expect(remote.galleryCalls, 1);
    expect(cache.entries['astro:gallery:list'], isNotNull);
    expect(cache.entries['astro:gallery:full_snapshot']?.cachedAt, now);
  });

  test('filter Pull keeps list and detail aligned and preserves omission versus null', () async {
    final subject = repository();
    final original = _item('shared');
    final selected = CaptureFiltersField.fromMap(const {
      'capture_filters': [
        {
          'source': 'external',
          'filterId': '12345678-1234-1234-1234-123456789abc',
          'filterType': 'SII/OIII',
          'productNameSnapshot': 'At capture',
        },
      ],
    });
    final id = original.backendRecordId;
    await subject.upsertPulledItem(original.copyWith(revision: 2, captureFilters: selected));
    remote.items = [original.copyWith(revision: 3)]; // Older server omits the key.
    remote.detail = original.copyWith(revision: 3);
    expect((await subject.getAll(forceRefresh: true)).single.captureFilters.toWire(), selected.toWire());
    expect((await subject.getById(id, forceRefresh: true))!.captureFilters.toWire(), selected.toWire());
    await subject.upsertPulledItem(original.copyWith(
      revision: 4,
      captureFilters: const CaptureFiltersField.present(null),
    ));
    final list = (await subject.getCachedSnapshot()).items.single;
    final detail = cache.entries['astro:gallery:detail:$id']!;
    final cachedDetail = GalleryItem.fromJson(jsonDecode(detail.payloadJson) as Map<String, dynamic>);
    for (final item in [list, cachedDetail]) {
      expect(item.captureFilters.isPresent, isTrue);
      expect(item.captureFilters.value, isNull);
      expect(item.captureFiltersPreviouslyConfirmed, isTrue);
    }
  });

  test(
    'pull refresh reads partial cache without fetching a full snapshot',
    () async {
      final subject = repository();
      await subject.upsertPulledItem(_item('partial'));
      final snapshot = await subject.getCachedSnapshot();
      expect(snapshot.items.single.backendRecordId, 'record-partial');
      expect(remote.galleryCalls, 0);
      expect(cache.entries['astro:gallery:full_snapshot'], isNull);
      await subject.applyPulledDelete('record-partial', revision: 2);
      expect((await subject.getCachedSnapshot()).items, isEmpty);
      expect(remote.galleryCalls, 0);
    },
  );

  test('fresh cache is returned without backend call', () async {
    cache.putItems('astro:gallery:list', [_item('cached')], now);
    cache.putFullSnapshot(now);

    final result = await repository().getAll();

    expect(result.single.backendFileId, 'cached');
    expect(remote.galleryCalls, 0);
  });

  test('cache round-trip preserves full WCS, SIP, and dimensions', () async {
    await settings.save(
      const TcBackendSettings(baseUrl: 'https://backend.test', enabled: false),
    );
    final item = _item(
      'wcs',
      plateSolveStatus: PlateSolveQueueStatus.completed,
      plateSolve: PlateSolveResult.success(
        centerRa: 9.21934408057,
        centerDec: 42.0312821138,
        imageWidth: 1080,
        imageHeight: 1920,
        wcs: const FitsWcsHeader(
          crval1: 9.21934408057,
          crval2: 42.0312821138,
          crpix1: 340.218953451,
          crpix2: 330.937591553,
          cd11: -0.000579367118527,
          cd12: 0.00195210532111,
          cd21: -0.00195175170014,
          cd22: -0.000577940651391,
          imageW: 1080,
          imageH: 1920,
          ctype1: 'RA---TAN-SIP',
          ctype2: 'DEC--TAN-SIP',
          sip: FitsSipDistortion(
            aOrder: 2,
            bOrder: 2,
            apOrder: 2,
            bpOrder: 2,
            a: {'1_1': 1.09837440879e-6},
            b: {'1_1': 9.34627359294e-7},
            ap: {'0_0': -9.35011261859e-5},
            bp: {'0_0': -0.000184023072769},
          ),
        ),
      ),
    );
    cache.putItems('astro:gallery:list', [item], now);

    final result = (await repository().getAll()).single.plateSolve!;

    expect(result.imageWidth, 1080);
    expect(result.imageHeight, 1920);
    expect(result.wcs?.rasterWidth, 1080);
    expect(result.wcs?.rasterHeight, 1920);
    expect(result.wcs?.sip?.a['1_1'], 1.09837440879e-6);
    expect(result.wcs?.sip?.bp['0_0'], -0.000184023072769);
    expect(remote.galleryCalls, 0);
  });

  test('backend failure falls back to expired SQLite cache', () async {
    final staleSnapshotAt = now.subtract(const Duration(hours: 2));
    cache.putItems('astro:gallery:list', [_item('fallback')], staleSnapshotAt);
    cache.putFullSnapshot(staleSnapshotAt);
    remote.failure = const RemoteGalleryException('offline');

    final result = await repository().getAll();

    expect(remote.galleryCalls, 1);
    expect(result.single.backendFileId, 'fallback');
    expect(
      cache.entries['astro:gallery:full_snapshot']?.cachedAt,
      staleSnapshotAt,
    );
  });

  test('backend off uses SQLite cache only', () async {
    await settings.save(
      const TcBackendSettings(baseUrl: 'https://backend.test', enabled: false),
    );
    cache.putItems('astro:gallery:list', [
      _item('offline'),
    ], now.subtract(const Duration(days: 5)));

    final result = await repository().getAll();

    expect(result.single.backendFileId, 'offline');
    expect(remote.galleryCalls, 0);
  });

  test('expired cache refreshes from backend', () async {
    cache.putItems('astro:gallery:list', [
      _item('expired'),
    ], now.subtract(const Duration(minutes: 31)));
    cache.putFullSnapshot(now.subtract(const Duration(minutes: 31)));
    remote.items = [_item('fresh')];

    final result = await repository().getAll();

    expect(remote.galleryCalls, 1);
    expect(result.single.backendFileId, 'fresh');
    expect(cache.entries['astro:gallery:full_snapshot']?.cachedAt, now);
  });

  test(
    'remote list refresh preserves queue status learned by pull sync',
    () async {
      cache.putItems('astro:gallery:list', [
        _item('same', plateSolveStatus: PlateSolveQueueStatus.processing),
      ], now.subtract(const Duration(minutes: 31)));
      cache.putFullSnapshot(now.subtract(const Duration(minutes: 31)));
      remote.items = [_item('same')];

      final result = await repository().getAll();

      expect(result.single.plateSolveStatus, PlateSolveQueueStatus.processing);
    },
  );

  test('remote list refresh preserves a cached completed WCS result', () async {
    cache.putItems('astro:gallery:list', [
      _item(
        'same',
        commonFileId: 178,
        plateSolveStatus: PlateSolveQueueStatus.completed,
        plateSolveJobId: 'job-1',
        plateSolve: PlateSolveResult.success(
          centerRa: 83.8, centerDec: -5.4, fovWidth: 2, fovHeight: 1,
        ),
      ),
    ], now.subtract(const Duration(minutes: 31)));
    cache.putFullSnapshot(now.subtract(const Duration(minutes: 31)));
    remote.items = [
      _item(
        'same',
        commonFileId: 178,
        plateSolveStatus: PlateSolveQueueStatus.completed,
        plateSolveJobId: 'job-1',
      ),
    ];

    final result = await repository().getAll();

    expect(result.single.plateSolve?.centerRa, 83.8);
    expect(result.single.plateSolve?.centerDec, -5.4);
  });

  test(
    'completed detail without result is rehydrated and replaces local WCS',
    () async {
      final cached = _item(
        'cached',
        commonFileId: 178,
        plateSolveStatus: PlateSolveQueueStatus.completed,
        plateSolveJobId: 'job-1',
        plateSolve: PlateSolveResult.success(centerRa: 1, centerDec: 2),
      );
      // Simulate an old/incomplete detail cache whose persistent result was not
      // yet supported by the app.
      final payload = cached.toJson()..remove('plate_solve_result');
      cache.entries['astro:gallery:detail:record-cached'] = GalleryCacheEntry(
        key: 'astro:gallery:detail:record-cached',
        payloadJson: jsonEncode(payload),
        cachedAt: now,
      );
      remote.detail = _item(
        'cached',
        commonFileId: 178,
        plateSolveStatus: PlateSolveQueueStatus.completed,
        plateSolveJobId: 'job-1',
        plateSolve: PlateSolveResult.success(centerRa: 83.8, centerDec: -5.4),
      );

      final result = await repository().getById('record-cached');

      expect(remote.detailCalls, 1);
      expect(result?.plateSolve?.centerRa, 83.8);
      expect(result?.plateSolve?.centerDec, -5.4);
    },
  );

  test('completed detail requires scalars, not a raw or parsed WCS', () async {
    final incomplete = _item(
      'cached',
      commonFileId: 178,
      plateSolveStatus: PlateSolveQueueStatus.completed,
      plateSolveJobId: 'job-1',
      plateSolve: PlateSolveResult.success(centerRa: 1, centerDec: 2, rawWcsJson: '{}'),
    );
    cache.entries['astro:gallery:detail:record-cached'] = GalleryCacheEntry(
      key: 'astro:gallery:detail:record-cached',
      payloadJson: jsonEncode(incomplete.toJson()),
      cachedAt: now,
    );
    remote.detail = incomplete.copyWith(
      plateSolve: PlateSolveResult.success(
        centerRa: 1, centerDec: 2, fovWidth: 2, fovHeight: 1,
      ),
    );

    final repo = repository();
    expect((await repo.getById('record-cached'))?.plateSolve?.hasOverlayCoordinates, isTrue);
    expect(remote.detailCalls, 1);
    expect((await repo.getById('record-cached'))?.plateSolve?.wcs, isNull);
    expect(remote.detailCalls, 1);
  });

  test('list and detail do not carry a solution across new or failed jobs', () async {
    for (final (status, jobId) in [
      (PlateSolveQueueStatus.completed, 'job-2'),
      (PlateSolveQueueStatus.failed, 'job-1'),
    ]) {
      final original = _item(
        'photo',
        commonFileId: 178,
        plateSolveStatus: PlateSolveQueueStatus.completed,
        plateSolveJobId: 'job-1',
        plateSolve: PlateSolveResult.success(
          centerRa: 1, centerDec: 2, fovWidth: 2, fovHeight: 1,
        ),
      );
      final incoming = original.copyWith(
        plateSolveStatus: status, plateSolveJobId: jobId, clearPlateSolve: true,
      );
      final old = now.subtract(const Duration(hours: 1));
      cache.putItems('astro:gallery:list', [original], old);
      cache.putFullSnapshot(old);
      cache.entries['astro:gallery:detail:record-photo'] = GalleryCacheEntry(
        key: 'astro:gallery:detail:record-photo',
        payloadJson: jsonEncode(original.toJson()),
        cachedAt: old,
      );
      remote.items = [incoming];
      remote.detail = incoming;

      final repo = repository();
      final listed = (await repo.getAll()).single;
      final detailed = await repo.getById('record-photo', forceRefresh: true);
      expect(listed.plateSolve, isNull);
      expect(detailed?.plateSolve, isNull);
      expect(listed.plateSolveJobId, jobId);
      expect(detailed?.plateSolveStatus, status);
    }
  });

  test(
    'fresh detail cache without common file identity is rehydrated',
    () async {
      cache.putItems('unused', const [], now);
      cache.entries['astro:gallery:detail:record-cached'] = GalleryCacheEntry(
        key: 'astro:gallery:detail:record-cached',
        payloadJson: jsonEncode(_item('cached').toJson()),
        cachedAt: now,
      );
      remote.detail = _item('cached', commonFileId: 178);

      final result = await repository().getById('record-cached');

      expect(remote.detailCalls, 1);
      expect(result?.backendRecordId, 'record-cached');
      expect(result?.backendFileId, 'cached');
      expect(result?.commonFileId, 178);
    },
  );

  test(
    'fresh legacy detail cache missing general info is rehydrated',
    () async {
      final legacyPayload = _item('cached', commonFileId: 178).toJson()
        ..remove('equipment_ref_id')
        ..remove('equipment_name')
        ..remove('equipment_name_snapshot')
        ..remove('equipment_is_active')
        ..remove('equipment_deleted')
        ..remove('integration_seconds')
        ..remove('address');
      cache.entries['astro:gallery:detail:record-cached'] = GalleryCacheEntry(
        key: 'astro:gallery:detail:record-cached',
        payloadJson: jsonEncode(legacyPayload),
        cachedAt: now,
      );
      remote.detail = _item('cached', commonFileId: 178);

      final result = await repository().getById('record-cached');

      expect(remote.detailCalls, 1);
      expect(result?.equipmentFieldsPresent, isTrue);
      expect(result?.integrationSecondsPresent, isTrue);
      expect(result?.addressPresent, isTrue);
    },
  );

  test(
    'remote COMPLETED replaces stale WAITING and survives cache restart',
    () async {
      cache.entries['astro:gallery:detail:record-status'] = GalleryCacheEntry(
        key: 'astro:gallery:detail:record-status',
        payloadJson: jsonEncode(
          _item(
            'status',
            commonFileId: 178,
            plateSolveStatus: PlateSolveQueueStatus.waiting,
            plateSolveJobId: 'job-1',
          ).toJson(),
        ),
        cachedAt: now,
      );
      remote.detail = _item(
        'status',
        commonFileId: 178,
        plateSolveStatus: PlateSolveQueueStatus.completed,
        plateSolveJobId: 'job-1',
        plateSolve: PlateSolveResult.success(
          centerRa: 9.21934408057,
          centerDec: 42.0312821138,
          imageWidth: 1080,
          imageHeight: 1920,
          wcs: const FitsWcsHeader(
            crval1: 9.21934408057,
            crval2: 42.0312821138,
            crpix1: 340.218953451,
            crpix2: 330.937591553,
            cd11: -0.000579367118527,
            cd12: 0.00195210532111,
            cd21: -0.00195175170014,
            cd22: -0.000577940651391,
            imageW: 1080,
            imageH: 1920,
            ctype1: 'RA---TAN-SIP',
            ctype2: 'DEC--TAN-SIP',
            sip: FitsSipDistortion(
              aOrder: 2,
              bOrder: 2,
              apOrder: 2,
              bpOrder: 2,
              a: {'1_1': 1.09837440879e-6},
              b: {'1_1': 9.34627359294e-7},
              ap: {'0_0': -9.35011261859e-5},
              bp: {'0_0': -0.000184023072769},
            ),
          ),
        ),
      );

      final refreshed = await repository().getById(
        'record-status',
        forceRefresh: true,
      );

      expect(refreshed?.plateSolveStatus, PlateSolveQueueStatus.completed);
      expect(refreshed?.plateSolve?.wcs?.rasterWidth, 1080);
      expect(refreshed?.plateSolve?.wcs?.sip?.bp['0_0'], -0.000184023072769);

      await settings.save(
        const TcBackendSettings(
          baseUrl: 'https://backend.test',
          enabled: false,
        ),
      );
      final afterRestart = await repository().getById('record-status');

      expect(afterRestart?.plateSolveStatus, PlateSolveQueueStatus.completed);
      expect(afterRestart?.plateSolve?.imageWidth, 1080);
      expect(afterRestart?.plateSolve?.imageHeight, 1920);
      expect(afterRestart?.plateSolve?.wcs?.sip?.a['1_1'], 1.09837440879e-6);
    },
  );

  test('valid remote processing and failed statuses replace WAITING', () async {
    for (final status in const [
      PlateSolveQueueStatus.processing,
      PlateSolveQueueStatus.failed,
    ]) {
      final id = status.name;
      cache.entries['astro:gallery:detail:record-$id'] = GalleryCacheEntry(
        key: 'astro:gallery:detail:record-$id',
        payloadJson: jsonEncode(
          _item(
            id,
            commonFileId: 178,
            plateSolveStatus: PlateSolveQueueStatus.waiting,
            plateSolveJobId: 'job-1',
          ).toJson(),
        ),
        cachedAt: now,
      );
      remote.detail = _item(
        id,
        commonFileId: 178,
        plateSolveStatus: status,
        plateSolveJobId: 'job-1',
      );

      final result = await repository().getById(
        'record-$id',
        forceRefresh: true,
      );

      expect(result?.plateSolveStatus, status);
    }
  });

  test('missing remote status keeps cached local WAITING', () async {
    cache.entries['astro:gallery:detail:record-missing'] = GalleryCacheEntry(
      key: 'astro:gallery:detail:record-missing',
      payloadJson: jsonEncode(
        _item(
          'missing',
          commonFileId: 178,
          plateSolveStatus: PlateSolveQueueStatus.waiting,
          plateSolveJobId: 'job-1',
        ).toJson(),
      ),
      cachedAt: now,
    );
    remote.detail = _item('missing', commonFileId: 178);

    final result = await repository().getById(
      'record-missing',
      forceRefresh: true,
    );

    expect(result?.plateSolveStatus, PlateSolveQueueStatus.waiting);
  });

  test('legacy Common Gallery cache key is not reused', () async {
    await settings.save(
      const TcBackendSettings(baseUrl: 'https://backend.test', enabled: false),
    );
    cache.putItems('gallery:list', [_item('legacy')], now);

    final result = await repository().getAll();

    expect(result, isEmpty);
    expect(remote.galleryCalls, 0);
  });

  test(
    'local mutation updates and deletes the durable Gallery cache',
    () async {
      await settings.save(
        const TcBackendSettings(
          baseUrl: 'https://backend.test',
          enabled: false,
        ),
      );
      cache.putItems('astro:gallery:list', [_item('cached')], now);
      final subject = repository();

      await subject.applyLocalPatch('record-cached', const {
        'favorite': true,
        'memo': 'local memo',
        'location_name': 'New site',
        'latitude': 37.55,
        'longitude': 126.98,
      }, revision: 2);
      final updated = (await subject.getAll()).single;
      expect(updated.favorite, isTrue);
      expect(updated.memo, 'local memo');
      expect(updated.location, 'New site');
      expect(updated.latitude, 37.55);
      expect(updated.longitude, 126.98);
      expect(updated.revision, 2);

      await subject.applyLocalDelete('record-cached');
      expect(await subject.getAll(), isEmpty);
    },
  );

  test('pull projection is revision-aware and tombstone-safe', () async {
    await settings.save(
      const TcBackendSettings(baseUrl: 'https://backend.test', enabled: false),
    );
    final subject = repository();
    final revision1 = _item('pulled');
    final revision2 = GalleryItem(
      backendRecordId: revision1.backendRecordId,
      revision: 2,
      catalogObjectId: revision1.catalogObjectId,
      capturedAt: revision1.capturedAt,
      favorite: true,
      representative: revision1.representative,
      backendFileId: revision1.backendFileId,
      thumbnailUrl: revision1.thumbnailUrl,
      previewUrl: revision1.previewUrl,
      originalUrl: revision1.originalUrl,
    );

    expect(await subject.upsertPulledItem(revision1), isTrue);
    expect(await subject.upsertPulledItem(revision1), isFalse);
    expect(await subject.upsertPulledItem(revision2), isTrue);
    expect(await subject.getCachedRevision('record-pulled'), 2);
    expect(
      await subject.applyPulledDelete(
        'record-pulled',
        revision: 3,
        deletedAt: now,
      ),
      isTrue,
    );
    expect(await subject.upsertPulledItem(revision2), isFalse);
    expect(await subject.getAll(), isEmpty);
    expect(await subject.getAuthoritativeDeleteRevision('record-pulled'), 3);

    final revision4 = _item('pulled', revision: 4);
    // An actual DELETE is permanent for this record identity, even at a
    // higher revision. Soft absence recovery is covered by integration tests.
    expect(await subject.upsertPulledItem(revision4), isFalse);
    expect(await subject.getAuthoritativeDeleteRevision('record-pulled'), 3);
    expect(await subject.getAll(), isEmpty);
  });

  test(
    'partial pull cache without full snapshot marker fetches full gallery',
    () async {
      final subject = repository();
      final partial = _item('partial', catalogObjectId: 'M54');
      final second = _item('second', catalogObjectId: 'M31');

      expect(await subject.upsertPulledItem(partial), isTrue);
      expect(cache.entries['astro:gallery:full_snapshot'], isNull);
      remote.items = [partial, second];

      final result = await subject.getAll();

      expect(remote.galleryCalls, 1);
      expect(result, hasLength(2));
      expect(
        result.map((item) => item.backendRecordId),
        containsAll(['record-partial', 'record-second']),
      );
      expect(cache.entries['astro:gallery:full_snapshot']?.cachedAt, now);
    },
  );

  test('pull mutations do not extend full snapshot freshness', () async {
    await settings.save(
      const TcBackendSettings(baseUrl: 'https://backend.test', enabled: false),
    );
    final snapshotAt = now.subtract(const Duration(minutes: 5));
    cache.putItems('astro:gallery:list', [_item('existing')], snapshotAt);
    cache.putFullSnapshot(snapshotAt);
    final subject = repository();

    final created = _item('created', catalogObjectId: 'M31');
    expect(await subject.upsertPulledItem(created), isTrue);
    expect(cache.entries['astro:gallery:full_snapshot']?.cachedAt, snapshotAt);

    final updated = _item('created', catalogObjectId: 'M31', revision: 2);
    expect(await subject.upsertPulledItem(updated), isTrue);
    expect(cache.entries['astro:gallery:full_snapshot']?.cachedAt, snapshotAt);

    expect(
      await subject.applyPulledDelete('record-created', revision: 3),
      isTrue,
    );
    expect(cache.entries['astro:gallery:full_snapshot']?.cachedAt, snapshotAt);
  });

  test('full snapshot followed by pull keeps the complete list', () async {
    final subject = repository();
    remote.items = [
      _item('first', catalogObjectId: 'M8'),
      _item('second', catalogObjectId: 'M31'),
    ];

    final snapshot = await subject.getAll();
    expect(snapshot, hasLength(2));
    final snapshotAt = cache.entries['astro:gallery:full_snapshot']?.cachedAt;

    expect(
      await subject.upsertPulledItem(
        _item('third', catalogObjectId: 'NGC7293'),
      ),
      isTrue,
    );

    await settings.save(
      const TcBackendSettings(baseUrl: 'https://backend.test', enabled: false),
    );
    final result = await subject.getAll();
    expect(result, hasLength(3));
    expect(
      result.map((item) => item.backendRecordId),
      containsAll(['record-first', 'record-second', 'record-third']),
    );
    expect(cache.entries['astro:gallery:full_snapshot']?.cachedAt, snapshotAt);
  });

  test(
    'concurrent full snapshot then pull serializes list mutations',
    () async {
      final subject = repository();
      remote.items = [
        _item('first', catalogObjectId: 'M8'),
        _item('second', catalogObjectId: 'M31'),
      ];
      remote.galleryStarted = Completer<void>();
      remote.galleryRelease = Completer<void>();

      final snapshotFuture = subject.getAll();
      await remote.galleryStarted!.future;
      final pullFuture = subject.upsertPulledItem(
        _item('third', catalogObjectId: 'NGC7293'),
      );
      remote.galleryRelease!.complete();

      expect(await snapshotFuture, hasLength(2));
      expect(await pullFuture, isTrue);
      await settings.save(
        const TcBackendSettings(
          baseUrl: 'https://backend.test',
          enabled: false,
        ),
      );
      final result = await subject.getAll();
      expect(result, hasLength(3));
      expect(
        result.map((item) => item.backendRecordId),
        containsAll(['record-first', 'record-second', 'record-third']),
      );
    },
  );
}

GalleryItem _item(
  String id, {
  int revision = 1,
  String catalogObjectId = 'M42',
  int? commonFileId,
  PlateSolveQueueStatus? plateSolveStatus,
  String? plateSolveJobId,
  PlateSolveResult? plateSolve,
}) => GalleryItem(
  backendRecordId: 'record-$id',
  revision: revision,
  catalogObjectId: catalogObjectId,
  capturedAt: DateTime.utc(2026, 8, 7),
  favorite: false,
  representative: false,
  backendFileId: id,
  commonFileId: commonFileId,
  plateSolveStatus: plateSolveStatus,
  plateSolveJobId: plateSolveJobId,
  plateSolve: plateSolve,
  thumbnailUrl: 'https://backend.test/thumbnail/$id',
  previewUrl: 'https://backend.test/preview/$id',
  originalUrl: 'https://backend.test/original/$id',
  equipmentFieldsPresent: true,
  integrationSecondsPresent: true,
  addressPresent: true,
);

class _FakeCache implements GalleryCacheDataSource {
  final Map<String, GalleryCacheEntry> entries = {};

  void putItems(String key, List<GalleryItem> items, DateTime cachedAt) {
    entries[key] = GalleryCacheEntry(
      key: key,
      payloadJson: jsonEncode(items.map((item) => item.toJson()).toList()),
      cachedAt: cachedAt,
    );
  }

  void putFullSnapshot(DateTime cachedAt) {
    entries['astro:gallery:full_snapshot'] = GalleryCacheEntry(
      key: 'astro:gallery:full_snapshot',
      payloadJson: jsonEncode(const {'completed': true}),
      cachedAt: cachedAt,
    );
  }

  @override
  Future<GalleryCacheEntry?> read(String key) async => entries[key];

  @override
  Future<void> write(GalleryCacheEntry entry) async {
    entries[entry.key] = entry;
  }
}

class _FakeRemote implements GalleryRemoteDataSource {
  int galleryCalls = 0;
  int detailCalls = 0;
  List<GalleryItem> items = const [];
  GalleryItem? detail;
  RemoteGalleryException? failure;
  Completer<void>? galleryStarted;
  Completer<void>? galleryRelease;

  @override
  Future<List<GalleryItem>> getGallery({Map<String, String>? query}) async {
    galleryCalls++;
    if (failure case final error?) throw error;
    final started = galleryStarted;
    if (started != null && !started.isCompleted) started.complete();
    final release = galleryRelease;
    if (release != null) await release.future;
    return items;
  }

  @override
  Future<GalleryItem> getDetail(String fileId) async {
    detailCalls++;
    if (failure case final error?) throw error;
    return detail ?? _item(fileId);
  }
}
