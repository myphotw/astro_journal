import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../data/models/shooting_record.dart';
import '../../../data/models/plate_solve_queue.dart';
import '../../../services/photo_overlay_service.dart';

class GalleryDetailRefreshResult {
  const GalleryDetailRefreshResult({
    required this.record,
    required this.hasPendingNasSync,
  });

  final ShootingRecord record;
  final bool hasPendingNasSync;
}

typedef GalleryDetailRecordRefresher =
    Future<GalleryDetailRefreshResult> Function(ShootingRecord record);

/// 사진 상세 화면의 페이지 탐색 상태 및 천체 Overlay 상태를 관리한다.
class GalleryDetailViewModel extends ChangeNotifier {
  GalleryDetailViewModel({
    required List<ShootingRecord> records,
    required int initialIndex,
    this.overlayService,
    this.recordRefresher,
    this.beforeLiveRefresh,
    bool initialHasPendingNasSync = false,
    this.liveRefreshInterval = const Duration(seconds: 4),
  })  : _records = List<ShootingRecord>.from(records),
        _hasPendingNasSync = initialHasPendingNasSync,
        _currentIndex = records.isEmpty
            ? 0
            : initialIndex.clamp(0, records.length - 1);

  final List<ShootingRecord> _records;
  int _currentIndex;
  final PhotoOverlayService? overlayService;
  final GalleryDetailRecordRefresher? recordRefresher;
  final Future<void> Function(ShootingRecord)? beforeLiveRefresh;
  final Duration liveRefreshInterval;
  bool _hasPendingNasSync;
  int _refreshRevision = 0;

  /// 사진 ID → Overlay 계산 결과 캐시 (같은 세션 내 재계산 방지).
  final Map<String, PhotoOverlayResult> _overlayCache = {};
  final Map<String, Object> _loadingOverlayFor = {};
  final Map<String, Future<GalleryDetailRefreshResult>> _detailRequests = {};
  Future<void>? _overlayDetailRequest;
  int _selectionGeneration = 0;
  bool _disposed = false;

  /// 기본 OFF — ON일 때만 Plate Solve 오버레이를 계산한다 (스와이프 랙 방지).
  bool _overlayEnabled = false;
  bool _showTarget = true;
  bool _showNearby = true;

  List<ShootingRecord> get records => List.unmodifiable(_records);
  int get currentIndex => _currentIndex;
  int get totalCount => _records.length;
  bool get canSwipe => _records.length > 1;
  String? get positionLabel =>
      canSwipe ? '${_currentIndex + 1} / ${_records.length}' : null;

  ShootingRecord get currentRecord => _records[_currentIndex];
  int get refreshRevision => _refreshRevision;
  bool get needsLiveRefresh {
    if (_records.isEmpty) return false;
    final status = currentRecord.plateSolveQueueStatus;
    return _hasPendingNasSync ||
        status == PlateSolveQueueStatus.waiting ||
        status == PlateSolveQueueStatus.processing;
  }

  Future<void> refreshCurrentRecord() async {
    if (_disposed || recordRefresher == null || _records.isEmpty) return;
    final record = currentRecord;
    final selection = _selectionGeneration;
    final prepare = beforeLiveRefresh;
    if (prepare != null) await prepare(record);
    if (!_isSelected(record.id, selection)) return;
    final result = await _loadDetail(currentRecord);
    if (!_isSelected(record.id, selection) || result.record.id != record.id) {
      return;
    }
    _hasPendingNasSync = result.hasPendingNasSync;
    _refreshRevision++;
    updateRecord(result.record, fromDetail: true);
  }

  Future<GalleryDetailRefreshResult> _loadDetail(ShootingRecord record) {
    return _detailRequests.putIfAbsent(
      record.id,
      () => Future.sync(() => recordRefresher!(record)).whenComplete(() {
        _detailRequests.remove(record.id);
      }),
    );
  }

  bool _isSelected(String recordId, int selection) =>
      !_disposed &&
      _selectionGeneration == selection &&
      _records.isNotEmpty &&
      currentRecord.id == recordId;

  // ── Overlay 상태 ─────────────────────────────────────────────────────────

  bool get overlayEnabled => _overlayEnabled;
  bool get showTarget => _showTarget;
  bool get showNearby => _showNearby;
  /// [recordId] 사진이 현재 Overlay를 로딩 중인지 여부.
  bool isOverlayLoadingFor(String recordId) =>
      _loadingOverlayFor.containsKey(recordId) ||
      (_overlayDetailRequest != null &&
          _records.isNotEmpty &&
          currentRecord.id == recordId);

  /// [recordId] 사진의 Overlay 계산 결과 (아직 로딩 전이면 null).
  PhotoOverlayResult? overlayFor(String recordId) => _overlayCache[recordId];

  void toggleOverlayEnabled() {
    _overlayEnabled = !_overlayEnabled;
    notifyListeners();
    if (_overlayEnabled && _records.isNotEmpty) {
      // 사용자가 켠 뒤에만 현재 사진 오버레이 계산
      unawaited(requestOverlayForCurrent());
    }
  }

  void toggleShowTarget() {
    _showTarget = !_showTarget;
    notifyListeners();
  }

  void toggleShowNearby() {
    _showNearby = !_showNearby;
    notifyListeners();
  }

  /// Loads the current photo's overlay, filling missing solve detail if needed.
  Future<void> requestOverlayForCurrent() {
    if (_disposed || _records.isEmpty || overlayService == null) {
      return Future<void>.value();
    }
    final pending = _overlayDetailRequest;
    if (pending != null) return pending;
    final record = currentRecord;
    final selection = _selectionGeneration;
    if (record.galleryOverlayPlateSolve?.hasOverlayCoordinates == true ||
        recordRefresher == null) {
      return ensureOverlayLoaded(record.id);
    }

    _invalidateOverlay(record.id);
    late final Future<void> request;
    request = Future<void>.microtask(() async {
      if (!_isSelected(record.id, selection)) return;
      notifyListeners();
      try {
        final result = await _loadDetail(record);
        if (_isSelected(record.id, selection) && result.record.id == record.id) {
          updateRecord(result.record, fromDetail: true);
        }
      } catch (_) {
        // Keep the snapshot and let the service report noPlateSolve if needed.
      } finally {
        if (identical(_overlayDetailRequest, request)) {
          _overlayDetailRequest = null;
        }
      }
      if (_isSelected(record.id, selection)) {
        await ensureOverlayLoaded(record.id);
      }
    });
    return _overlayDetailRequest = request;
  }

  /// [recordId] Overlay가 없으면 계산한다.
  ///
  /// 페이지 빌드나 인접 페이지 프리로드에서는 호출하지 않는다.
  /// Overlay가 켜진 현재 사진 또는 사용자가 옵션을 연 사진만 계산한다.
  Future<void> ensureOverlayLoaded(String recordId) async {
    final service = overlayService;
    final selection = _selectionGeneration;
    if (service == null ||
        !_isSelected(recordId, selection) ||
        _overlayDetailRequest != null) {
      return;
    }
    if (_overlayCache.containsKey(recordId) ||
        _loadingOverlayFor.containsKey(recordId)) {
      return;
    }
    final record = currentRecord;
    final request = Object();
    _loadingOverlayFor[recordId] = request;
    bool isCurrent() =>
        _isSelected(recordId, selection) &&
        identical(_loadingOverlayFor[recordId], request);
    // 로딩 스피너는 다음 프레임에만 반영 (스와이프 제스처와 경합 완화)
    scheduleMicrotask(() {
      if (isCurrent()) notifyListeners();
    });

    // UI 스레드에 한 프레임 양보한 뒤 무거운 계산
    await Future<void>.delayed(Duration.zero);
    if (!isCurrent()) return;

    PhotoOverlayResult result;
    try {
      result = await service.buildOverlay(record);
    } catch (_) {
      result = const PhotoOverlayResult.unavailable(
        PhotoOverlayUnavailableReason.error,
      );
    }
    if (!isCurrent()) return;
    _loadingOverlayFor.remove(recordId);
    _overlayCache[recordId] = result;
    notifyListeners();
  }

  void onPageChanged(int index) {
    if (_disposed) return;
    if (index < 0 || index >= _records.length) return;
    if (index == _currentIndex) return;
    _invalidateSelection();
    _currentIndex = index;
    notifyListeners();
    // Overlay가 켜진 경우에만 현재 사진의 누락된 솔빙 상세를 보완한다.
    if (_overlayEnabled) {
      unawaited(requestOverlayForCurrent());
    }
  }

  void updateRecord(ShootingRecord updated, {bool fromDetail = false}) {
    if (_disposed) return;
    final idx = _records.indexWhere((r) => r.id == updated.id);
    if (idx < 0) return;
    final previous = _records[idx];
    updated = updated.withGalleryListPlateSolveFrom(
      fromDetail ? null : previous,
    );
    _records[idx] = updated;
    final overlayChanged =
        previous.plateSolve != updated.plateSolve ||
        previous.plateSolveJobId != updated.plateSolveJobId ||
        previous.plateSolveQueueStatus != updated.plateSolveQueueStatus ||
        previous.celestialObjectId != updated.celestialObjectId ||
        previous.photoUri != updated.photoUri ||
        previous.galleryPreviewUri != updated.galleryPreviewUri ||
        previous.backendRecordId != updated.backendRecordId ||
        previous.backendFileId != updated.backendFileId ||
        previous.commonFileId != updated.commonFileId;
    if (overlayChanged) _invalidateOverlay(updated.id);
    notifyListeners();
    if (_overlayEnabled && overlayChanged) {
      ensureOverlayLoaded(updated.id);
    }
  }

  void _invalidateOverlay(String recordId) {
    _overlayCache.remove(recordId);
    _loadingOverlayFor.remove(recordId);
  }

  void _invalidateSelection() {
    _selectionGeneration++;
    _overlayDetailRequest = null;
    if (_records.isNotEmpty) _loadingOverlayFor.remove(currentRecord.id);
  }

  @override
  void dispose() {
    _disposed = true;
    _invalidateSelection();
    _loadingOverlayFor.clear();
    super.dispose();
  }

  /// 현재 기록을 삭제한 뒤 남은 기록 수를 반환한다.
  int removeRecord(String recordId) {
    final idx = _records.indexWhere((r) => r.id == recordId);
    if (idx < 0) return _records.length;

    if (idx == _currentIndex) _invalidateSelection();
    _records.removeAt(idx);
    _invalidateOverlay(recordId);
    if (_records.isEmpty) {
      _currentIndex = 0;
    } else if (idx < _currentIndex) {
      _currentIndex--;
    } else if (_currentIndex >= _records.length) {
      _currentIndex = _records.length - 1;
    }
    notifyListeners();
    if (_overlayEnabled && _records.isNotEmpty) {
      ensureOverlayLoaded(currentRecord.id);
    }
    return _records.length;
  }

  /// 사진이 있는 기록만 추출하고, 원본 순서를 유지한다.
  static List<ShootingRecord> photoRecordsFrom(List<ShootingRecord> records) {
    return records
        .where((r) => r.photoUri != null && r.photoUri!.isNotEmpty)
        .toList();
  }

  static int indexOfRecord(List<ShootingRecord> records, ShootingRecord record) {
    return records.indexWhere((r) => r.id == record.id);
  }
}

/// One-shot, non-blocking refresh scheduler for the currently visible detail.
/// It reschedules only while NAS or Plate Solve work remains non-terminal.
class GalleryDetailLiveRefreshController {
  GalleryDetailLiveRefreshController({
    required this.interval,
    required this.shouldRefresh,
    required this.refresh,
  });

  final Duration interval;
  final bool Function() shouldRefresh;
  final Future<void> Function() refresh;
  Timer? _timer;
  bool _active = true;
  bool _refreshing = false;
  bool _disposed = false;

  bool get hasScheduledRefresh => _timer?.isActive == true;

  void start() => synchronize();

  void synchronize() {
    if (_disposed || !_active || !shouldRefresh()) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_refreshing || _timer?.isActive == true) return;
    _timer = Timer(interval, () => unawaited(refreshNow()));
  }

  Future<void> refreshNow({bool force = false}) async {
    if (_disposed || !_active || _refreshing || (!force && !shouldRefresh())) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    _refreshing = true;
    try {
      await refresh();
    } catch (_) {
      // The next one-shot refresh remains available. The concrete refresher
      // owns diagnostic logging and user-visible error policy.
    } finally {
      _refreshing = false;
      synchronize();
    }
  }

  void pause() {
    _active = false;
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    if (_disposed) return;
    _active = true;
    if (shouldRefresh()) unawaited(refreshNow());
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }
}
