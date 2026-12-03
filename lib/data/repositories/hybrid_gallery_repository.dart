import 'dart:async';
import 'dart:convert';

import '../../services/app_logger.dart';
import '../../services/tc_backend_settings_service.dart';
import '../datasources/gallery_cache_local_datasource.dart';
import '../datasources/remote_gallery_datasource.dart';
import '../models/capture_filters_field.dart';
import '../models/gallery_item.dart';
import '../models/tc_backend_change.dart';
import '../models/plate_solve_queue.dart';
import 'gallery_repository.dart';
import '../../services/tc_backend_auth_service.dart';

typedef GalleryRemoteFactory = GalleryRemoteDataSource Function(String baseUrl);

class HybridGalleryRepository
    implements
        GalleryRepository,
        CachedGallerySnapshotReader,
        GalleryResourceStateRepository,
        GalleryVisibilityRepository {
  static const _listCacheKey = 'astro:gallery:list';
  static const _fullSnapshotCacheKey = 'astro:gallery:full_snapshot';

  factory HybridGalleryRepository({
    required TcBackendSettingsService settingsService,
    required GalleryCacheDataSource cache,
    GalleryRemoteFactory? remoteFactory,
    DateTime Function()? now,
    Duration listTtl = const Duration(minutes: 30),
    Duration detailTtl = const Duration(hours: 24),
    TcBackendAuthHeaders? authHeaders,
  }) => HybridGalleryRepository._(
    settingsService,
    cache,
    remoteFactory ??
        ((baseUrl) => RemoteGalleryDataSource(
          baseUrl: baseUrl,
          authHeaders: authHeaders,
        )),
    now ?? DateTime.now,
    listTtl,
    detailTtl,
  );

  HybridGalleryRepository._(
    this._settingsService,
    this._cache,
    this._remoteFactory,
    this._now,
    this.listTtl,
    this.detailTtl,
  );

  final TcBackendSettingsService _settingsService;
  final GalleryCacheDataSource _cache;
  final GalleryRemoteFactory _remoteFactory;
  final DateTime Function() _now;
  final Duration listTtl;
  final Duration detailTtl;
  Future<void> _listMutationTail = Future<void>.value();

  @override
  Future<List<GalleryItem>> getAll({bool forceRefresh = false}) async =>
      (await getSnapshot(forceRefresh: forceRefresh)).items;

  @override
  Future<GallerySnapshot> getCachedSnapshot() =>
      _serializeListMutation(() async {
        final entry = await _cache.read(_listCacheKey);
        final settings = await _settingsService.load();
        return GallerySnapshot(
          items: await _visibleItems(_cachedItems(entry)),
          source: entry == null
              ? GallerySnapshotSource.none
              : GallerySnapshotSource.cache,
          backendEnabled: settings.enabled,
        );
      });

  @override
  Future<GallerySnapshot> getSnapshot({bool forceRefresh = false}) =>
      _serializeListMutation(
        () => _getSnapshotLocked(forceRefresh: forceRefresh),
      );

  Future<GallerySnapshot> _getSnapshotLocked({
    required bool forceRefresh,
  }) async {
    final settings = await _settingsService.load();
    final baseUrl = TcBackendSettings.normalizeBaseUrl(settings.baseUrl);
    final cached = await _cache.read(_listCacheKey);
    final fullSnapshot = await _cache.read(_fullSnapshotCacheKey);
    final cachedItems = await _visibleItems(_cachedItems(cached));
    if (!settings.enabled || baseUrl == null) {
      return GallerySnapshot(
        items: cachedItems,
        source: cached == null
            ? GallerySnapshotSource.none
            : GallerySnapshotSource.cache,
        backendEnabled: false,
      );
    }
    if (!forceRefresh && cached != null && _isFresh(fullSnapshot, listTtl)) {
      return GallerySnapshot(
        items: cachedItems,
        source: GallerySnapshotSource.cache,
        backendEnabled: true,
      );
    }
    try {
      final syncedAt = _now();
      final fetched = await _remoteFactory(baseUrl).getGallery();
      final cachedByRecordId = {
        for (final item in cachedItems) item.backendRecordId: item,
      };
      final synced = await _visibleItems(
        fetched
            .map(
              (item) => _mergePlateSolve(
                item.copyWith(syncedAt: syncedAt),
                cachedByRecordId[item.backendRecordId],
              ),
            )
            .toList(growable: false),
      );
      await _write(_listCacheKey, synced.map((item) => item.toJson()).toList());
      await _write(_fullSnapshotCacheKey, const {'completed': true});
      return GallerySnapshot(
        items: synced,
        source: GallerySnapshotSource.remote,
        backendEnabled: true,
      );
    } on RemoteGalleryException {
      return GallerySnapshot(
        items: cachedItems,
        source: cached == null
            ? GallerySnapshotSource.none
            : GallerySnapshotSource.cache,
        backendEnabled: true,
        remoteFailed: true,
      );
    }
  }

  @override
  Future<GalleryItem?> getById(
    String backendRecordId, {
    bool forceRefresh = false,
  }) async {
    if (await getAuthoritativeDeleteRevision(backendRecordId) != null ||
        await getHiddenRevision(backendRecordId) != null) {
      return null;
    }
    final key = 'astro:gallery:detail:$backendRecordId';
    final settings = await _settingsService.load();
    final baseUrl = TcBackendSettings.normalizeBaseUrl(settings.baseUrl);
    final cached = await _cache.read(key);
    final cachedItem = _cachedItem(cached);
    if (cachedItem?.plateSolve != null) {
      AppLogger.info(
        'HybridGalleryRepository',
        '[WCS_DEBUG] gallery_cache_read '
            'backend_record_id=$backendRecordId '
            'wcs=${cachedItem?.plateSolve?.wcs != null}',
      );
    }
    if (!settings.enabled || baseUrl == null) return cachedItem;
    // Older/current Gallery detail cache entries can legitimately lack the
    // numeric CommonFile identity because Astro Gallery exposes only its
    // SHA-256 `file_id`. Do not let a fresh but incomplete cache prevent the
    // remote detail datasource from recovering the canonical record `file_id`.
    if (!forceRefresh &&
        _isDetailHydrated(cachedItem) &&
        _isFresh(cached, detailTtl)) {
      return cachedItem;
    }
    try {
      final fetched = await _remoteFactory(baseUrl).getDetail(backendRecordId);
      final synced = _mergePlateSolve(
        fetched.copyWith(syncedAt: _now()),
        cachedItem,
      );
      if (synced.plateSolve != null) {
        AppLogger.info(
          'HybridGalleryRepository',
          '[WCS_DEBUG] gallery_cache_write '
              'backend_record_id=$backendRecordId '
              'wcs=${synced.plateSolve?.wcs != null}',
        );
      }
      await _write(key, synced.toJson());
      return synced;
    } on RemoteGalleryException {
      return cachedItem;
    }
  }

  @override
  Future<List<GalleryItem>> search(
    String query, {
    bool forceRefresh = false,
  }) async {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return getAll(forceRefresh: forceRefresh);
    return (await getAll(forceRefresh: forceRefresh))
        .where((item) {
          return item.catalogObjectId.toLowerCase().contains(normalized) ||
              (item.originalFilename?.toLowerCase().contains(normalized) ??
                  false) ||
              (item.location?.toLowerCase().contains(normalized) ?? false) ||
              item.memo.toLowerCase().contains(normalized);
        })
        .toList(growable: false);
  }

  @override
  Future<Map<String, dynamic>> getTimeline({bool forceRefresh = false}) async {
    final buckets = <String, int>{};
    for (final item in await getAll(forceRefresh: forceRefresh)) {
      final date = item.capturedAt;
      final key =
          '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}';
      buckets[key] = (buckets[key] ?? 0) + 1;
    }
    return {'buckets': buckets};
  }

  @override
  Future<Map<String, dynamic>> getStatistics({
    bool forceRefresh = false,
  }) async {
    final items = await getAll(forceRefresh: forceRefresh);
    return {
      'total': items.length,
      'favorites': items.where((item) => item.favorite).length,
    };
  }

  @override
  Future<void> applyLocalPatch(
    String backendRecordId,
    Map<String, Object?> fields, {
    int? revision,
  }) => _serializeListMutation(
    () => _applyLocalPatchLocked(backendRecordId, fields, revision: revision),
  );

  Future<void> _applyLocalPatchLocked(
    String backendRecordId,
    Map<String, Object?> fields, {
    int? revision,
  }) async {
    final listEntry = await _cache.read(_listCacheKey);
    final items = _cachedItems(listEntry);
    GalleryItem? target;
    for (final item in items) {
      if (item.backendRecordId == backendRecordId) {
        target = item;
        break;
      }
    }
    if (target != null) {
      final updated = _applyFields(target, fields, revision: revision);
      final representative = fields['representative'] == true;
      final rewritten = items
          .map((item) {
            if (item.backendRecordId == backendRecordId) return updated;
            if (representative &&
                item.catalogObjectId == target!.catalogObjectId) {
              return item.copyWith(representative: false);
            }
            return item;
          })
          .toList(growable: false);
      await _write(
        _listCacheKey,
        rewritten.map((item) => item.toJson()).toList(),
      );
    }

    final detailKey = 'astro:gallery:detail:$backendRecordId';
    final detail = _cachedItem(await _cache.read(detailKey));
    if (detail != null) {
      await _write(
        detailKey,
        _applyFields(detail, fields, revision: revision).toJson(),
      );
    }
  }

  @override
  Future<void> applyLocalDelete(String backendRecordId) =>
      _serializeListMutation(() => _applyLocalDeleteLocked(backendRecordId));

  Future<void> _applyLocalDeleteLocked(String backendRecordId) async {
    final entry = await _cache.read(_listCacheKey);
    if (entry != null) {
      final before = _cachedItems(entry);
      final remaining = before
          .where((item) => item.backendRecordId != backendRecordId)
          .toList(growable: false);
      await _write(
        _listCacheKey,
        remaining.map((item) => item.toJson()).toList(growable: false),
      );
    }
    // An invalidated detail entry parses as null and cannot resurrect a
    // locally deleted record while the durable DELETE is pending.
    await _write('astro:gallery:detail:$backendRecordId', const {});
  }

  @override
  Future<int?> getCachedRevision(String backendRecordId) async {
    final revisions = <int>[];
    final detail = _cachedItem(
      await _cache.read('astro:gallery:detail:$backendRecordId'),
    );
    if (detail != null) revisions.add(detail.revision);
    for (final item in _cachedItems(await _cache.read(_listCacheKey))) {
      if (item.backendRecordId == backendRecordId) {
        revisions.add(item.revision);
        break;
      }
    }
    final tombstone = _tombstone(
      await _cache.read('astro:gallery:tombstone:$backendRecordId'),
    );
    if (tombstone != null) revisions.add(tombstone.revision);
    final visibility = await _visibility(backendRecordId);
    if (visibility != null) revisions.add(visibility.revision);
    if (revisions.isEmpty) return null;
    return revisions.reduce((left, right) => left > right ? left : right);
  }

  @override
  Future<int?> getAuthoritativeDeleteRevision(String backendRecordId) =>
      _serializeListMutation(
        () => _getAuthoritativeDeleteRevisionLocked(backendRecordId),
      );

  Future<int?> _getAuthoritativeDeleteRevisionLocked(
    String backendRecordId,
  ) async {
    final tombstone = _tombstone(
      await _cache.read('astro:gallery:tombstone:$backendRecordId'),
    );
    // Legacy tombstones without a state are actual DELETEs too. No live
    // revision can implicitly undo an authoritative DELETE for this identity.
    return tombstone?.revision;
  }

  Future<({int revision, String state, String? cursor})?> _visibility(
    String id,
  ) async {
    final entry = await _cache.read('astro:gallery:visibility:$id');
    if (entry == null) return null;
    final json = jsonDecode(entry.payloadJson) as Map;
    return (
      revision: (json['revision'] as num).toInt(),
      state: json['state'] as String,
      cursor: json['event_cursor']?.toString(),
    );
  }

  Future<List<GalleryItem>> _visibleItems(List<GalleryItem> items) async {
    final visible = <GalleryItem>[];
    for (final item in items) {
      if (await _getAuthoritativeDeleteRevisionLocked(item.backendRecordId) ==
              null &&
          await getHiddenRevision(item.backendRecordId) == null) {
        visible.add(item);
      }
    }
    return visible;
  }

  @override
  Future<int?> getHiddenRevision(String id) async {
    final visibility = await _visibility(id);
    return visibility != null && visibility.state != 'ACTIVE'
        ? visibility.revision
        : null;
  }

  @override
  Future<bool> shouldFetchPulledItem(String id, int? revision) async {
    if (await getAuthoritativeDeleteRevision(id) != null) return false;
    final cached = await getCachedRevision(id);
    if (revision == null || cached == null || revision > cached) return true;
    final hidden = await getHiddenRevision(id);
    return revision == cached && hidden != null && hidden <= revision;
  }

  @override
  Future<bool> applyPulledHidden(
    String id, {
    required int revision,
    required TcBackendResourceState state,
  }) => _serializeListMutation(
    () => _applyPulledHiddenLocked(id, revision: revision, state: state),
  );

  Future<bool> _applyPulledHiddenLocked(
    String id, {
    required int revision,
    required TcBackendResourceState state,
    String? visibilityCursor,
  }) async {
    if (state != TcBackendResourceState.missing &&
        state != TcBackendResourceState.unavailable) {
      throw ArgumentError.value(state, 'state');
    }
    if (await _getAuthoritativeDeleteRevisionLocked(id) != null) return false;
    final visibility = await _visibility(id);
    // A successful ACTIVE fetch wins over replayed soft absence at this revision.
    if (visibility != null &&
        (visibility.revision > revision ||
            (visibilityCursor == null &&
                visibility.state == 'ACTIVE' &&
                visibility.revision >= revision))) {
      return false;
    }
    final cached = await getCachedRevision(id);
    if (cached != null && cached > revision) return false;
    final current = _cachedItems(await _cache.read(_listCacheKey));
    final detail = _cachedItem(await _cache.read('astro:gallery:detail:$id'));
    final changed =
        visibility == null ||
        visibility.revision != revision ||
        current.any((item) => item.backendRecordId == id) ||
        detail != null;
    // Persist the hiding decision first; a replay finishes interrupted cleanup.
    final previousEntry = await _cache.read('astro:gallery:visibility:$id');
    final previousPayload = previousEntry == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(
            jsonDecode(previousEntry.payloadJson) as Map,
          );
    await _write('astro:gallery:visibility:$id', {
      ...previousPayload,
      'revision': revision,
      'state': state.name.toUpperCase(),
      'event_cursor': visibilityCursor ?? visibility?.cursor,
      if (previousPayload['next_retry_at'] == null)
        'next_retry_at': _now()
            .toUtc()
            .add(const Duration(minutes: 1))
            .toIso8601String(),
    });
    await _applyLocalDeleteLocked(id);
    return changed;
  }

  @override
  Future<bool> upsertPulledItem(GalleryItem item) =>
      _serializeListMutation(() => _upsertPulledItemLocked(item));

  Future<bool> _upsertPulledItemLocked(
    GalleryItem item, {
    String? visibilityCursor,
  }) async {
    if (await _getAuthoritativeDeleteRevisionLocked(item.backendRecordId) !=
        null) {
      return false;
    }
    final currentRevision = await getCachedRevision(item.backendRecordId);
    final hiddenRevision = await getHiddenRevision(item.backendRecordId);
    if (currentRevision != null &&
        (currentRevision > item.revision ||
            (currentRevision == item.revision &&
                (visibilityCursor == null && hiddenRevision == null ||
                    hiddenRevision != null &&
                        hiddenRevision > item.revision)))) {
      return false;
    }
    final current = _cachedItems(await _cache.read(_listCacheKey));
    final synced = item.copyWith(syncedAt: _now(), syncState: 'SYNCED');
    var replaced = false;
    final updated = current.map((existing) {
      if (existing.backendRecordId != item.backendRecordId) return existing;
      replaced = true;
      return _mergePlateSolve(synced, existing);
    }).toList();
    if (!replaced) updated.add(_mergePlateSolve(synced, null));
    await _write(
      _listCacheKey,
      updated.map((entry) => entry.toJson()).toList(),
    );
    final detailKey = 'astro:gallery:detail:${item.backendRecordId}';
    final existingDetail = _cachedItem(await _cache.read(detailKey));
    final mergedDetail = _mergePlateSolve(synced, existingDetail);
    await _write(detailKey, mergedDetail.toJson());
    // Keep an ACTIVE watermark so an old soft-absence event cannot hide the
    // restored row again, including after restarting the app.
    await _write('astro:gallery:visibility:${item.backendRecordId}', {
      'revision': item.revision,
      'state': 'ACTIVE',
      'event_cursor':
          visibilityCursor ?? (await _visibility(item.backendRecordId))?.cursor,
    });
    return true;
  }

  @override
  Future<bool> shouldApplyVisibilityEvent(String id, String cursor) =>
      _serializeListMutation(() => _canApplyVisibility(id, cursor));

  Future<bool> _canApplyVisibility(String id, String cursor) async {
    if (await _getAuthoritativeDeleteRevisionLocked(id) != null) return false;
    final incoming = BigInt.tryParse(cursor);
    if (incoming == null || incoming < BigInt.zero) return false;
    final marker = await _visibility(id);
    final previous = BigInt.tryParse(marker?.cursor ?? '');
    if (previous == null) return true;
    if (incoming < previous) return false;
    // Hidden writes precede cleanup, so an equal-cursor replay may finish it.
    return incoming > previous || marker?.state != 'ACTIVE';
  }

  @override
  Future<bool> applyVisibilityHidden(
    String id, {
    required int revision,
    required TcBackendResourceState state,
    required String cursor,
  }) => _serializeListMutation(() async {
    if (!await _canApplyVisibility(id, cursor)) return false;
    return _applyPulledHiddenLocked(
      id,
      revision: revision,
      state: state,
      visibilityCursor: cursor,
    );
  });

  @override
  Future<bool> upsertVisibilityItem(GalleryItem item, String cursor) =>
      _serializeListMutation(() async {
        if (!await _canApplyVisibility(item.backendRecordId, cursor)) {
          return false;
        }
        return _upsertPulledItemLocked(item, visibilityCursor: cursor);
      });

  @override
  Future<List<String>> takeHiddenRechecks({
    int limit = 5,
  }) => _serializeListMutation(() async {
    final cache = _cache;
    if (limit <= 0 || cache is! GalleryCachePrefixReader) return [];
    const prefix = 'astro:gallery:visibility:';
    final entries = await (cache as GalleryCachePrefixReader).readPrefix(
      prefix,
    );
    // Old markers without retry metadata are due immediately. Sorting by
    // due time ensures a permanently missing first ID cannot starve others.
    entries.sort((a, b) {
      final left = jsonDecode(a.payloadJson) as Map;
      final right = jsonDecode(b.payloadJson) as Map;
      return (left['next_retry_at']?.toString() ?? '').compareTo(
        right['next_retry_at']?.toString() ?? '',
      );
    });
    final due = <String>[];
    for (final entry in entries) {
      if (due.length >= limit) break;
      final marker = Map<String, dynamic>.from(
        jsonDecode(entry.payloadJson) as Map,
      );
      if (marker['state'] != 'MISSING' && marker['state'] != 'UNAVAILABLE') {
        continue;
      }
      final id = entry.key.substring(prefix.length);
      final next = DateTime.tryParse(marker['next_retry_at']?.toString() ?? '');
      if (next != null && next.isAfter(_now())) continue;
      if (await _getAuthoritativeDeleteRevisionLocked(id) != null) continue;
      final attempts = ((marker['retry_attempts'] as num?)?.toInt() ?? 0).clamp(
        0,
        9,
      );
      // Persist reservation before I/O; crashes cannot cause a retry storm.
      await _write(entry.key, {
        ...marker,
        'retry_attempts': attempts + 1,
        'next_retry_at': _now()
            .toUtc()
            .add(Duration(minutes: (1 << attempts).clamp(1, 360)))
            .toIso8601String(),
      });
      due.add(id);
    }
    return due;
  });

  @override
  Future<bool> applyPulledDelete(
    String backendRecordId, {
    required int revision,
    DateTime? deletedAt,
  }) => _serializeListMutation(
    () => _applyPulledDeleteLocked(
      backendRecordId,
      revision: revision,
      deletedAt: deletedAt,
    ),
  );

  Future<bool> _applyPulledDeleteLocked(
    String backendRecordId, {
    required int revision,
    DateTime? deletedAt,
  }) async {
    final tombstoneKey = 'astro:gallery:tombstone:$backendRecordId';
    final existingTombstone = _tombstone(await _cache.read(tombstoneKey));
    if (existingTombstone != null && existingTombstone.revision >= revision) {
      return false;
    }
    final currentRevision = await getCachedRevision(backendRecordId);
    if (currentRevision != null && currentRevision > revision) return false;
    await _applyLocalDeleteLocked(backendRecordId);
    await _write(tombstoneKey, {
      'record_id': backendRecordId,
      'revision': revision,
      'state': 'DELETED',
      'deleted_at': (deletedAt ?? _now()).toUtc().toIso8601String(),
    });
    return true;
  }

  GalleryItem _applyFields(
    GalleryItem item,
    Map<String, Object?> fields, {
    int? revision,
  }) => item.copyWith(
    revision: revision,
    catalogObjectId: fields['catalog_object_id'] as String?,
    updateCatalogObjectId: fields.containsKey('catalog_object_id'),
    capturedAt: fields.containsKey('captured_at')
        ? _dateTime(fields['captured_at'])
        : null,
    favorite: fields.containsKey('favorite')
        ? fields['favorite'] as bool?
        : null,
    representative: fields.containsKey('representative')
        ? fields['representative'] as bool?
        : null,
    memo: fields.containsKey('memo') ? fields['memo'] as String? : null,
    location: fields['location_name'] as String?,
    updateLocation: fields.containsKey('location_name'),
    latitude: (fields['latitude'] as num?)?.toDouble(),
    updateLatitude: fields.containsKey('latitude'),
    longitude: (fields['longitude'] as num?)?.toDouble(),
    updateLongitude: fields.containsKey('longitude'),
    equipmentRefId: fields['equipment_ref_id']?.toString(),
    updateEquipmentRefId: fields.containsKey('equipment_ref_id'),
    equipmentName: fields['equipment_name'] as String?,
    updateEquipmentName:
        fields.containsKey('equipment_name') ||
        fields.containsKey('equipment_ref_id'),
    equipmentNameSnapshot: fields['equipment_name_snapshot'] as String?,
    updateEquipmentNameSnapshot: fields.containsKey('equipment_name_snapshot'),
    equipmentIsActive: fields['equipment_is_active'] as bool?,
    updateEquipmentIsActive:
        fields.containsKey('equipment_is_active') ||
        fields.containsKey('equipment_ref_id'),
    equipmentDeleted: fields['equipment_deleted'] as bool?,
    updateEquipmentDeleted:
        fields.containsKey('equipment_deleted') ||
        fields.containsKey('equipment_ref_id'),
    integrationSeconds: (fields['integration_seconds'] as num?)?.toInt(),
    updateIntegrationSeconds: fields.containsKey('integration_seconds'),
    address: fields['address'] as String?,
    updateAddress: fields.containsKey('address'),
    captureFilters: CaptureFiltersField.fromMap(fields).isPresent
        ? CaptureFiltersField.fromMap(fields)
        : null,
    captureFiltersPreviouslyConfirmed: item.captureFiltersPreviouslyConfirmed ||
        CaptureFiltersField.fromMap(fields).value != null,
    syncState: revision == null ? 'QUEUED' : 'SYNCED',
  );

  DateTime? _dateTime(Object? value) {
    if (value is DateTime) return value.toLocal();
    return DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  }

  bool _isFresh(GalleryCacheEntry? entry, Duration ttl) =>
      entry != null && _now().difference(entry.cachedAt) <= ttl;

  GalleryItem _mergePlateSolve(GalleryItem item, GalleryItem? previous) {
    final sameAsset =
        previous != null &&
        previous.backendRecordId == item.backendRecordId &&
        previous.backendFileId == item.backendFileId &&
        (item.commonFileId == null ||
            previous.commonFileId == null ||
            item.commonFileId == previous.commonFileId);
    final prior = sameAsset ? previous : null;
    final sameOrUnknownJob =
        item.plateSolveJobId == null || item.plateSolveJobId == prior?.plateSolveJobId;
    final status = item.plateSolveStatus ??
        (sameOrUnknownJob ? prior?.plateSolveStatus : null);
    final result = galleryPlateSolveForJob(
      status: status,
      jobId: item.plateSolveJobId,
      result: item.plateSolve,
      previousJobId: prior?.plateSolveJobId,
      previousResult: galleryPlateSolveForJob(
        status: prior?.plateSolveStatus,
        jobId: prior?.plateSolveJobId,
        result: prior?.plateSolve,
      ),
    );
    return item.copyWith(
      captureFilters: prior != null &&
              prior.captureFilters.isPresent &&
              (!item.captureFilters.isPresent || prior.revision > item.revision)
          ? prior.captureFilters
          : item.captureFilters,
      captureFiltersPreviouslyConfirmed: item.captureFiltersPreviouslyConfirmed ||
          (prior?.captureFiltersPreviouslyConfirmed ?? false),
      plateSolveStatus: status,
      // An explicit status without a job ID does not identify the old job.
      plateSolveJobId: item.plateSolveJobId ??
          (item.plateSolveStatus == null ? prior?.plateSolveJobId : null),
      plateSolve: result,
      clearPlateSolve: result == null,
    );
  }

  bool _isDetailHydrated(GalleryItem? item) {
    if (item?.commonFileId == null) return false;
    if (!item!.equipmentFieldsPresent ||
        !item.integrationSecondsPresent ||
        !item.addressPresent) {
      return false;
    }
    final status = item.plateSolveStatus;
    if (status == null) return true;
    if (item.plateSolveJobId == null) return false;
    if (status != PlateSolveQueueStatus.completed) return true;
    return item.plateSolve?.hasOverlayCoordinates == true;
  }

  List<GalleryItem> _cachedItems(GalleryCacheEntry? entry) {
    if (entry == null) return const [];
    try {
      final decoded = jsonDecode(entry.payloadJson);
      if (decoded is! List) return const [];
      return decoded
          .map(
            (item) => GalleryItem.fromJson(
              Map<String, dynamic>.from(item as Map),
            ).copyWith(syncedAt: entry.cachedAt),
          )
          .toList(growable: false);
    } on Object {
      return const [];
    }
  }

  GalleryItem? _cachedItem(GalleryCacheEntry? entry) {
    if (entry == null) return null;
    try {
      return GalleryItem.fromJson(
        Map<String, dynamic>.from(jsonDecode(entry.payloadJson) as Map),
      ).copyWith(syncedAt: entry.cachedAt);
    } on Object {
      return null;
    }
  }

  ({int revision, DateTime? deletedAt})? _tombstone(GalleryCacheEntry? entry) {
    if (entry == null) return null;
    try {
      final decoded = jsonDecode(entry.payloadJson);
      if (decoded is! Map || decoded['revision'] is! num) return null;
      return (
        revision: (decoded['revision'] as num).toInt(),
        deletedAt: DateTime.tryParse(decoded['deleted_at']?.toString() ?? ''),
      );
    } on FormatException {
      return null;
    }
  }

  Future<void> _write(String key, Object payload) async {
    await _cache.write(
      GalleryCacheEntry(
        key: key,
        payloadJson: jsonEncode(payload),
        cachedAt: _now().toUtc(),
      ),
    );
  }

  Future<T> _serializeListMutation<T>(Future<T> Function() operation) async {
    final previous = _listMutationTail;
    final completed = Completer<void>();
    _listMutationTail = completed.future;
    try {
      await previous;
    } on Object {
      // A failed operation must not permanently block later cache work.
    }
    try {
      return await operation();
    } finally {
      completed.complete();
    }
  }
}
