import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../core/constants/catalog_sort_order.dart';
import '../../../core/constants/catalog_type.dart';
import '../../../core/constants/gallery_object_category.dart';
import '../../../data/models/catalog_object.dart';
import '../../../data/models/equipment.dart';
import '../../../data/models/shooting_record.dart';
import '../../../data/repositories/catalog_repository.dart';
import '../../../data/repositories/equipment_repository.dart';
import '../../../data/repositories/shooting_record_repository.dart';
import '../../../services/catalog_object_sorter.dart';
import '../../../services/catalog_search_service.dart';
import '../../../services/target_photo_order_service.dart';
import '../models/gallery_equipment_selection.dart';

enum GallerySortOrder {
  newestFirst,
  oldestFirst,
  nameAsc,
  shootCountDesc,
}

enum GalleryViewMode { byDate, byObject }

extension GallerySortOrderLabel on GallerySortOrder {
  String get label {
    switch (this) {
      case GallerySortOrder.newestFirst:
        return '최신 촬영순';
      case GallerySortOrder.oldestFirst:
        return '오래된 촬영순';
      case GallerySortOrder.nameAsc:
        return '대상명 가나다순';
      case GallerySortOrder.shootCountDesc:
        return '촬영횟수 많은 순';
    }
  }
}

class DateGroup {
  const DateGroup({required this.date, required this.records});

  final DateTime date;
  final List<ShootingRecord> records;
}

/// 동일 촬영대상 그룹.
class TargetGroup {
  const TargetGroup({
    required this.object,
    required this.representativeRecord,
    required this.photoCount,
    required this.records,
  });

  final CatalogObject object;
  final ShootingRecord representativeRecord;
  final int photoCount;

  /// 사진이 있는 기록, 촬영일 최신순.
  final List<ShootingRecord> records;
}

class GalleryViewModel extends ChangeNotifier {
  GalleryViewModel(
    this._shootingRecordRepository,
    this._catalogRepository,
    this._catalogSearchService, {
    EquipmentRepository? equipmentRepository,
    TargetPhotoOrderService? photoOrder,
    this.onCanonicalRecordsLoaded,
  }) : _equipmentRepository = equipmentRepository,
       _photoOrder = photoOrder {
    _photoOrder?.addListener(notifyListeners);
  }

  final ShootingRecordRepository _shootingRecordRepository;
  final CatalogRepository _catalogRepository;
  final CatalogSearchService _catalogSearchService;
  final EquipmentRepository? _equipmentRepository;
  final TargetPhotoOrderService? _photoOrder;
  final void Function(List<ShootingRecord>)? onCanonicalRecordsLoaded;

  int get photoOrderRevision => _photoOrder?.revision ?? 0;

  @override
  void dispose() {
    _photoOrder?.removeListener(notifyListeners);
    super.dispose();
  }

  bool _isLoading = false;
  bool _loadInProgress = false;
  bool _reloadAfterCurrent = false;
  Completer<void>? _reloadCompleter;
  bool _reloadFromPull = false;
  bool _hasLoaded = false;
  String? _errorMessage;
  List<ShootingRecord> _allRecords = [];
  Map<String, CatalogObject> _catalogMap = {};

  GallerySortOrder _sortOrder = GallerySortOrder.newestFirst;
  GalleryViewMode _viewMode = GalleryViewMode.byObject;
  GalleryObjectCategory _categoryFilter = GalleryObjectCategory.all;
  String _searchQuery = '';
  bool _favoritesOnly = false;
  String? _filterLocation;

  List<ShootingRecord>? _cachedPipelineRecords;
  bool _pipelineCacheDirty = true;

  void _invalidatePipelineCache() {
    _pipelineCacheDirty = true;
    _cachedPipelineRecords = null;
  }

  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  String? get errorMessage => _errorMessage;
  GallerySortOrder get sortOrder => _sortOrder;
  GalleryViewMode get viewMode => _viewMode;
  GalleryObjectCategory get categoryFilter => _categoryFilter;
  String get searchQuery => _searchQuery;
  bool get favoritesOnly => _favoritesOnly;
  String? get filterLocation => _filterLocation;
  bool get hasCategoryOrLocationFilter =>
      _categoryFilter != GalleryObjectCategory.all || _filterLocation != null;
  bool get hasActiveFilters =>
      hasCategoryOrLocationFilter ||
      _searchQuery.trim().isNotEmpty ||
      _favoritesOnly;

  List<CatalogObject> get allCatalogObjects => List.unmodifiable(
        CatalogObjectSorter.sort(
          _catalogMap.values.toList(),
          CatalogSortOrder.catalogNumber,
        ),
      );

  CatalogObject? catalogObjectFor(String celestialObjectId) =>
      _catalogMap[celestialObjectId];

  ShootingRecord? recordForId(String recordId) {
    for (final record in _allRecords) {
      if (record.id == recordId) return record;
    }
    return null;
  }

  List<String> get availableLocations {
    final locations = <String>{};
    for (final record in _allRecords) {
      final label = _locationLabel(record);
      if (label != null) locations.add(label);
    }
    final sorted = locations.toList()..sort();
    return sorted;
  }

  /// 필터 파이프라인을 거친 기록.
  List<ShootingRecord> get _pipelineRecords {
    if (!_pipelineCacheDirty && _cachedPipelineRecords != null) {
      return _cachedPipelineRecords!;
    }

    var records = List<ShootingRecord>.from(_allRecords);

    if (_filterLocation != null && _filterLocation!.isNotEmpty) {
      records = records
          .where((record) => _locationLabel(record) == _filterLocation)
          .toList();
    }

    if (_categoryFilter != GalleryObjectCategory.all) {
      records = records.where((record) {
        final obj = _catalogMap[record.celestialObjectId];
        if (obj == null) {
          return _categoryFilter == GalleryObjectCategory.other;
        }
        return GalleryCategoryMapper.matches(obj, _categoryFilter);
      }).toList();
    }

    if (_searchQuery.trim().isNotEmpty) {
      final matchedIds = _matchedObjectIds(_searchQuery);
      records = records
          .where((r) => matchedIds.contains(r.celestialObjectId))
          .toList();
    }

    if (_favoritesOnly) {
      records = records.where((r) => r.isFavorite).toList();
    }

    _cachedPipelineRecords = records;
    _pipelineCacheDirty = false;
    return records;
  }

  List<ShootingRecord> get filteredRecords {
    final records = List<ShootingRecord>.from(_pipelineRecords);
    records.sort(_compareRecordsByCapturedAt);
    return records;
  }

  /// Home preview ignores the Gallery screen's temporary search and filters.
  List<ShootingRecord> get recentPhotoRecords {
    final records = _allRecords
        .where((record) => record.photoUri?.isNotEmpty == true)
        .toList()
      ..sort((a, b) => b.capturedAt.compareTo(a.capturedAt));
    return records;
  }

  /// 대상별 보기: 천체당 대표사진 그룹.
  List<TargetGroup> get targetGroups {
    final map = <String, List<ShootingRecord>>{};

    for (final record in _pipelineRecords) {
      if (record.photoUri == null || record.photoUri!.isEmpty) continue;
      (map[record.celestialObjectId] ??= []).add(record);
    }

    final groups = <TargetGroup>[];
    for (final entry in map.entries) {
      final object = _catalogMap[entry.key];
      if (object == null) continue;

      final records = List<ShootingRecord>.from(entry.value)
        ..sort((a, b) => b.capturedAt.compareTo(a.capturedAt));

      var representative = records.first;
      for (final record in records) {
        if (record.isRepresentative) {
          representative = record;
          break;
        }
      }

      groups.add(
        TargetGroup(
          object: object,
          representativeRecord: representative,
          photoCount: records.length,
          records: _photoOrder?.apply(entry.key, records) ?? records,
        ),
      );
    }

    _sortTargetGroups(groups);
    return groups;
  }

  /// 대상별 보기의 정렬·필터 결과를 상세 화면의 연속 탐색 순서로 펼친다.
  static List<ShootingRecord> photosInTargetOrder(List<TargetGroup> groups) => [
        for (final group in groups) ...group.records,
      ];

  /// 하위 호환 — 대상별 1장 목록.
  List<ShootingRecord> get objectViewRecords =>
      targetGroups.map((g) => g.representativeRecord).toList();

  String? representativePhotoUriFor(String celestialObjectId) {
    final records = _allRecords
        .where((r) => r.celestialObjectId == celestialObjectId)
        .where((r) => r.photoUri != null && r.photoUri!.isNotEmpty)
        .toList()
      ..sort((a, b) => b.capturedAt.compareTo(a.capturedAt));

    for (final record in records) {
      if (record.isRepresentative) return record.photoUri;
    }
    return records.isNotEmpty ? records.first.photoUri : null;
  }

  int photoCountFor(String celestialObjectId) {
    return _pipelineRecords
        .where((r) => r.celestialObjectId == celestialObjectId)
        .where((r) => r.photoUri != null && r.photoUri!.isNotEmpty)
        .length;
  }

  /// 날짜별 보기 상세 스와이프용.
  List<ShootingRecord> get photoRecordsForGalleryDetail {
    return filteredRecords
        .where((r) => r.photoUri != null && r.photoUri!.isNotEmpty)
        .toList();
  }

  List<DateGroup> get recordsGroupedByDate {
    final records = filteredRecords;
    final map = <String, List<ShootingRecord>>{};

    for (final record in records) {
      final key =
          '${record.capturedAt.year}-${record.capturedAt.month.toString().padLeft(2, '0')}-${record.capturedAt.day.toString().padLeft(2, '0')}';
      (map[key] ??= []).add(record);
    }

    final groups = map.entries.map((entry) {
      final parts = entry.key.split('-');
      return DateGroup(
        date: DateTime(
          int.parse(parts[0]),
          int.parse(parts[1]),
          int.parse(parts[2]),
        ),
        records: entry.value,
      );
    }).toList();

    groups.sort((a, b) => _sortOrder == GallerySortOrder.oldestFirst
        ? a.date.compareTo(b.date)
        : b.date.compareTo(a.date));

    return groups;
  }

  Set<String> _matchedObjectIds(String query) {
    final catalogObjects = _catalogMap.values.toList();
    final results = _catalogSearchService.search(query, catalogObjects);
    if (results.isNotEmpty) {
      return results.map((o) => o.id).toSet();
    }

    final lower = query.toLowerCase();
    return catalogObjects
        .where(
          (obj) =>
              obj.displayName.toLowerCase().contains(lower) ||
              obj.displayCommonName.toLowerCase().contains(lower) ||
              obj.aliases.any((a) => a.toLowerCase().contains(lower)) ||
              obj.crossCatalogRefs.any((a) => a.toLowerCase().contains(lower)),
        )
        .map((o) => o.id)
        .toSet();
  }

  int _compareRecordsByCapturedAt(ShootingRecord a, ShootingRecord b) {
    return _sortOrder == GallerySortOrder.oldestFirst
        ? a.capturedAt.compareTo(b.capturedAt)
        : b.capturedAt.compareTo(a.capturedAt);
  }

  void _sortTargetGroups(List<TargetGroup> groups) {
    switch (_sortOrder) {
      case GallerySortOrder.newestFirst:
        groups.sort(
          (a, b) => b.representativeRecord.capturedAt
              .compareTo(a.representativeRecord.capturedAt),
        );
      case GallerySortOrder.oldestFirst:
        groups.sort(
          (a, b) => a.representativeRecord.capturedAt
              .compareTo(b.representativeRecord.capturedAt),
        );
      case GallerySortOrder.nameAsc:
        // 문자열 사전순(M10→M100)이 아니라 카탈로그 번호순(M10→M11→…→M100)
        groups.sort(
          (a, b) => CatalogObjectSorter.compare(
            a.object,
            b.object,
            CatalogSortOrder.catalogNumber,
          ),
        );
      case GallerySortOrder.shootCountDesc:
        groups.sort((a, b) {
          final byCount = b.photoCount.compareTo(a.photoCount);
          if (byCount != 0) return byCount;
          return b.representativeRecord.capturedAt
              .compareTo(a.representativeRecord.capturedAt);
        });
    }
  }

  Future<void> load({bool silent = false, bool afterPull = false}) async {
    if (_loadInProgress) {
      _reloadAfterCurrent = true;
      _reloadFromPull = _reloadFromPull || afterPull;
      return (_reloadCompleter ??= Completer<void>()).future;
    }
    _loadInProgress = true;
    if (!silent) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    }

    try {
      final repository = _shootingRecordRepository;
      final records = await _resolveEquipmentNames(
        afterPull && repository is ShootingRecordPullReader
            ? await (repository as ShootingRecordPullReader).getAllAfterPull()
            : await repository.getAll(),
      );
      final catalogObjects = await _catalogRepository.getAll(listOnly: true);
      try {
        await _photoOrder?.load();
      } catch (_) {
        // Keep the default order when local preferences cannot load.
      }

      _catalogMap = {for (final object in catalogObjects) object.id: object};
      for (final record in records) {
        if (record.backendRecordId != null &&
            !_catalogMap.containsKey(record.celestialObjectId)) {
          _catalogMap[record.celestialObjectId] = _remoteCatalogObject(record);
        }
      }
      final previousById = {for (final record in _allRecords) record.id: record};
      _allRecords = [
        for (final record in records)
          record.withGalleryListPlateSolveFrom(previousById[record.id]),
      ];
      // An incremental-only cache can be incomplete before its first full
      // snapshot. Do not let it replace the catalog's registered totals.
      if (!afterPull) onCanonicalRecordsLoaded?.call(records);
      _invalidatePipelineCache();
      _hasLoaded = true;
      if (silent) _errorMessage = null;
    } catch (error) {
      if (!silent) {
        _errorMessage = error.toString();
      }
    } finally {
      _loadInProgress = false;
      _isLoading = false;
      notifyListeners();
      if (_reloadAfterCurrent) {
        _reloadAfterCurrent = false;
        final queued = _reloadCompleter;
        _reloadCompleter = null;
        final fromPull = _reloadFromPull;
        _reloadFromPull = false;
        await load(silent: true, afterPull: fromPull);
        queued?.complete();
      }
    }
  }

  Future<ShootingRecord> loadDetailRecord(ShootingRecord record) async {
    try {
      final detailed = await _shootingRecordRepository.getById(record.id);
      if (detailed == null || detailed.id != record.id) return record;
      final resolved = await _resolveEquipmentName(detailed);
      _replaceRecord(resolved, fromDetail: true);
      return resolved;
    } catch (_) {
      return record;
    }
  }

  Future<ShootingRecord> refreshDetailRecord(ShootingRecord record) async {
    try {
      final repository = _shootingRecordRepository;
      final ShootingRecord? detailed;
      if (repository is ShootingRecordDetailRefresher) {
        detailed = await (repository as ShootingRecordDetailRefresher)
            .refreshById(record.id);
      } else {
        detailed = await repository.getById(record.id);
      }
      if (detailed == null || detailed.id != record.id) return record;
      final resolved = await _resolveEquipmentName(detailed);
      _replaceRecord(resolved, fromDetail: true);
      return resolved;
    } catch (_) {
      return record;
    }
  }

  CatalogObject _remoteCatalogObject(ShootingRecord record) {
    final id = record.celestialObjectId;
    final upper = id.toUpperCase();
    final type = upper.startsWith('M') && !upper.startsWith('MW')
        ? CatalogType.messier
        : upper.startsWith('IC')
        ? CatalogType.ic
        : upper.startsWith('SH2')
        ? CatalogType.sh2
        : CatalogType.ngc;
    final number = int.tryParse(RegExp(r'\d+').firstMatch(id)?.group(0) ?? '') ??
        0;
    return CatalogObject(
      id: id,
      number: number,
      catalog: type,
      name: record.remoteTargetName ?? record.originalFilename ?? id,
      type: 'Remote',
      constellation: '-',
      ra: '-',
      dec: '-',
      magnitude: '-',
    );
  }

  void setSortOrder(GallerySortOrder order) {
    if (_sortOrder == order) return;
    _sortOrder = order;
    notifyListeners();
  }

  void toggleViewMode() {
    setViewMode(
      _viewMode == GalleryViewMode.byDate
          ? GalleryViewMode.byObject
          : GalleryViewMode.byDate,
    );
  }

  void setViewMode(GalleryViewMode mode) {
    if (_viewMode == mode) return;
    _viewMode = mode;
    notifyListeners();
  }

  void setCategoryFilter(GalleryObjectCategory category) {
    if (_categoryFilter == category) return;
    _categoryFilter = category;
    _invalidatePipelineCache();
    notifyListeners();
  }

  void setSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    _invalidatePipelineCache();
    notifyListeners();
  }

  void toggleFavoritesOnly() {
    _favoritesOnly = !_favoritesOnly;
    _invalidatePipelineCache();
    notifyListeners();
  }

  void setLocationFilter(String? location) {
    _filterLocation = location;
    _invalidatePipelineCache();
    notifyListeners();
  }

  void clearFilters() {
    _categoryFilter = GalleryObjectCategory.all;
    _filterLocation = null;
    _invalidatePipelineCache();
    notifyListeners();
  }

  Future<void> toggleFavorite(ShootingRecord record) async {
    try {
      final updated = record.copyWith(isFavorite: !record.isFavorite);
      await _shootingRecordRepository.update(updated);
      _replaceRecord(updated);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<void> setRepresentativePhoto(ShootingRecord record) async {
    try {
      await _shootingRecordRepository.setRepresentative(record.id);
      _allRecords = _allRecords
          .map(
            (r) => r.celestialObjectId == record.celestialObjectId
                ? r.copyWith(isRepresentative: r.id == record.id)
                : r,
          )
          .toList();
      _invalidatePipelineCache();
      notifyListeners();
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<void> deleteRecord(ShootingRecord record) async {
    try {
      if (record.photoUri != null) {
        final file = File(record.photoUri!);
        if (file.existsSync()) {
          file.deleteSync();
        }
      }
      await _shootingRecordRepository.delete(record.id);
      _allRecords = _allRecords.where((r) => r.id != record.id).toList();
      _invalidatePipelineCache();
      notifyListeners();
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<void> updateMemo(ShootingRecord record, String newMemo) async {
    try {
      final updated = record.copyWith(memo: newMemo);
      await _shootingRecordRepository.update(updated);
      _replaceRecord(updated);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<void> updateLocation(ShootingRecord record, String? newLocation) async {
    try {
      final updated = newLocation == null || newLocation.isEmpty
          ? record.copyWith(clearLocation: true)
          : record.copyWith(location: newLocation);
      await _shootingRecordRepository.update(updated);
      _replaceRecord(updated);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<void> updateTarget(
    ShootingRecord record,
    String newCelestialObjectId,
  ) async {
    try {
      final updated = record.copyWith(celestialObjectId: newCelestialObjectId);
      await _shootingRecordRepository.update(updated);
      _replaceRecord(updated);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<bool> updateRecord(ShootingRecord updatedRecord) async {
    try {
      await _shootingRecordRepository.update(updatedRecord);
      _errorMessage = null;
      _replaceRecord(updatedRecord);
      return true;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      return false;
    }
  }

  Future<void> refreshEquipmentDisplayNames() async {
    try {
      final source = _allRecords;
      final resolved = await _resolveEquipmentNames(source);
      if (!identical(source, _allRecords) ||
          _sameEquipmentDisplay(source, resolved)) {
        return;
      }
      _allRecords = resolved;
      _invalidatePipelineCache();
      notifyListeners();
    } catch (_) {
      // Equipment sync is already durable. A later refresh can update labels.
    }
  }

  Future<ShootingRecord> _resolveEquipmentName(ShootingRecord record) async {
    final repository = _equipmentRepository;
    final equipmentId = record.equipmentId;
    if (repository == null || equipmentId == null) return record;
    final equipment = await repository.getById(equipmentId);
    return resolveGalleryEquipmentName(
      record,
      equipment == null ? const {} : {equipment.id: equipment},
    );
  }

  Future<List<ShootingRecord>> _resolveEquipmentNames(
    List<ShootingRecord> records,
  ) async {
    final repository = _equipmentRepository;
    if (repository == null || records.isEmpty) return records;
    final equipment = await repository.getAll();
    final equipmentById = <String, Equipment>{
      for (final item in equipment) item.id: item,
    };
    return [
      for (final record in records)
        resolveGalleryEquipmentName(record, equipmentById),
    ];
  }

  bool _sameEquipmentDisplay(
    List<ShootingRecord> before,
    List<ShootingRecord> after,
  ) {
    if (before.length != after.length) return false;
    for (var index = 0; index < before.length; index++) {
      final previousExif = before[index].exif;
      final nextExif = after[index].exif;
      if (before[index].id != after[index].id ||
          previousExif?.equipment != nextExif?.equipment ||
          previousExif?.equipmentIsActive != nextExif?.equipmentIsActive ||
          previousExif?.equipmentDeleted != nextExif?.equipmentDeleted) {
        return false;
      }
    }
    return true;
  }

  void _replaceRecord(ShootingRecord updated, {bool fromDetail = false}) {
    _allRecords = [
      for (final record in _allRecords)
        if (record.id == updated.id)
          updated.withGalleryListPlateSolveFrom(fromDetail ? null : record)
        else
          record,
    ];
    _invalidatePipelineCache();
    notifyListeners();
  }

  String? _locationLabel(ShootingRecord record) {
    final exifName = record.exif?.locationName?.trim();
    if (exifName != null && exifName.isNotEmpty) return exifName;

    final location = record.location?.trim();
    if (location != null && location.isNotEmpty) return location;

    // Address-only registrations no longer copy the address into the name.
    final address = record.exif?.address?.trim();
    return address == null || address.isEmpty ? null : address;
  }
}
