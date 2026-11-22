import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:uuid/uuid.dart';

import '../../../core/constants/detect_method.dart';
import '../../../data/models/catalog_exposure_guidance.dart';
import '../../../data/models/catalog_object.dart';
import '../../../data/models/equipment.dart';

import '../../../data/models/equipment_recommendation.dart';
import '../../../data/models/imaging_suitability_assessment.dart';

import '../../../data/models/plate_solve_result.dart';

import '../../../data/models/shooting_record.dart';

import '../../../data/repositories/catalog_repository.dart';

import '../../../data/repositories/equipment_repository.dart';

import '../../../data/repositories/shooting_record_repository.dart';
import '../../../data/repositories/observation_site_repository.dart';
import '../../../data/models/observation_site.dart';
import '../../../data/models/target_imaging_availability.dart';

import '../../../services/app_logger.dart';

import '../../../services/base_exposure_settings_service.dart';
import '../../../services/catalog_exposure_guidance_builder.dart';
import '../../../services/catalog_capture_projection_service.dart';

import '../../../services/exposure_policy.dart';

import '../../../services/equipment/equipment_recommendation_service.dart';

import '../../../services/metadata_service.dart';

import '../../../services/object_imaging_profile_provider.dart';
import '../../../services/observation_condition_service.dart';
import '../../../services/observation_score_service.dart';

import '../../../services/photo_registration_service.dart';
import '../../../services/target_imaging_availability_service.dart';
import '../../../services/target_photo_order_service.dart';

class CatalogDetailViewModel extends ChangeNotifier {
  factory CatalogDetailViewModel(
    CatalogObject object,

    ShootingRecordRepository shootingRecordRepository,

    CatalogRepository catalogRepository,

    PhotoRegistrationService registrationService,

    MetadataService metadataService,

    EquipmentRepository equipmentRepository,

    EquipmentRecommendationService equipmentRecommendationService,

    BaseExposureSettingsService baseExposureSettingsService,

    ObjectImagingProfileProvider profileProvider,

    ExposurePolicy exposurePolicy, {
    CatalogExposureGuidanceBuilder? exposureGuidanceBuilder,
    List<CatalogObject>? navigationObjects,
    CatalogCaptureProjectionService? captureProjection,
    TargetPhotoOrderService? photoOrder,
    ObservationSiteRepository? observationSiteRepository,
    TargetImagingAvailabilityService? availabilityService,
    ObservationConditionService? observationConditionService,
  }) => CatalogDetailViewModel._(
    shootingRecordRepository,
    catalogRepository,
    registrationService,
    metadataService,
    equipmentRepository,
    equipmentRecommendationService,
    baseExposureSettingsService,
    profileProvider,
    exposurePolicy,
    exposureGuidanceBuilder ?? const CatalogExposureGuidanceBuilder(),
    captureProjection,
    photoOrder,
    observationSiteRepository,
    availabilityService,
    observationConditionService,
    List<CatalogObject>.from(navigationObjects ?? [object]),
    _resolveInitialIndex(object, navigationObjects),
  );

  CatalogDetailViewModel._(
    this._shootingRecordRepository,
    this._catalogRepository,
    this._registrationService,
    this._metadataService,
    this._equipmentRepository,
    this._equipmentRecommendationService,
    this._baseExposureSettingsService,
    this._profileProvider,
    this._exposurePolicy,
    this._exposureGuidanceBuilder,
    this._captureProjection,
    this._photoOrder,
    this._observationSiteRepository,
    this._availabilityService,
    this._observationConditionService,
    this._objects,
    this._currentIndex,
  );

  final ShootingRecordRepository _shootingRecordRepository;

  final CatalogRepository _catalogRepository;

  final PhotoRegistrationService _registrationService;

  final MetadataService _metadataService;

  final EquipmentRepository _equipmentRepository;

  final EquipmentRecommendationService _equipmentRecommendationService;

  final BaseExposureSettingsService _baseExposureSettingsService;

  final ObjectImagingProfileProvider _profileProvider;

  final ExposurePolicy _exposurePolicy;

  final CatalogExposureGuidanceBuilder _exposureGuidanceBuilder;

  final CatalogCaptureProjectionService? _captureProjection;

  final ObservationSiteRepository? _observationSiteRepository;
  final TargetImagingAvailabilityService? _availabilityService;
  final ObservationConditionService? _observationConditionService;

  final List<CatalogObject> _objects;

  int _currentIndex;

  bool _isLoading = false;

  bool _isPicking = false;

  String? _errorMessage;

  int _captureCount = 0;

  DateTime? _lastCapturedAt;

  bool _dataChanged = false;

  List<ShootingRecord> _records = [];

  bool? _capturedState;

  ObjectEquipmentRecommendation _equipmentRecommendation =
      ObjectEquipmentRecommendation.empty;

  List<Equipment> _activeEquipment = const [];

  Duration? _minimumExposure;

  Duration? _recommendedExposure;

  CatalogExposureGuidance? _exposureGuidance;

  List<ObservationSite> _observationSites = const [];
  ObservationSite? _selectedRegisteredObservationSite;
  TargetImagingAvailability? _registeredImagingAvailability;
  bool _isRegisteredAvailabilityLoading = false;
  ObservationSite? _currentLocationSite;
  TargetImagingAvailability? _currentLocationAvailability;
  bool _isCurrentLocationAvailabilityLoading = false;
  String? _currentLocationAvailabilityError;

  List<CatalogObject> get objects => List.unmodifiable(_objects);

  int get currentIndex => _currentIndex;

  int get objectCount => _objects.length;

  bool get canDelete => object.canDelete;

  bool get canSwipe => _objects.length > 1;

  String? get positionLabel =>
      canSwipe ? '${_currentIndex + 1} / ${_objects.length}' : null;

  CatalogObject get object => _objects[_currentIndex];

  CatalogObject objectAt(int index) => _objects[index];

  bool get isLoading => _isLoading;

  bool get isPicking => _isPicking;

  String? get errorMessage => _errorMessage;

  int get captureCount => _captureCount;

  DateTime? get lastCapturedAt => _lastCapturedAt;

  bool get dataChanged => _dataChanged;

  /// Shared registration screens save through PhotoFirstRegistrationViewModel.
  /// Keep the detail caller's refresh signal when that path adds a photo.
  Future<void> refreshAfterPhotoRegistration() async {
    _dataChanged = true;
    await load();
  }

  final TargetPhotoOrderService? _photoOrder;

  List<ShootingRecord> get records =>
      _photoOrder?.apply(object.id, _records) ?? _records;
  bool get canReorderPhotos => _photoOrder != null;

  Future<void> savePhotoOrder(List<ShootingRecord> orderedPhotos) async {
    final photoOrder = _photoOrder;
    if (photoOrder == null) return;
    final currentIds = _records
        .where(TargetPhotoOrderService.hasPhoto)
        .map((record) => record.id)
        .toSet();
    final orderedIds = orderedPhotos.map((record) => record.id).toSet();
    if (!setEquals(currentIds, orderedIds) ||
        orderedIds.length != orderedPhotos.length) {
      throw StateError('The photo list has changed.');
    }
    await photoOrder.save(object.id, orderedPhotos);
    notifyListeners();
  }

  bool get isCaptured => _capturedState ?? object.captured;

  ObjectEquipmentRecommendation get equipmentRecommendation =>
      _equipmentRecommendation;

  Duration? get minimumExposure => _minimumExposure;

  Duration? get recommendedExposure => _recommendedExposure;

  CatalogExposureGuidance? get exposureGuidance => _exposureGuidance;
  List<ObservationSite> get observationSites =>
      List.unmodifiable(_observationSites);
  ObservationSite? get selectedRegisteredObservationSite =>
      _selectedRegisteredObservationSite;
  TargetImagingAvailability? get registeredImagingAvailability =>
      _registeredImagingAvailability;
  bool get isRegisteredAvailabilityLoading => _isRegisteredAvailabilityLoading;
  ObservationSite? get currentLocationSite => _currentLocationSite;
  TargetImagingAvailability? get currentLocationAvailability =>
      _currentLocationAvailability;
  bool get isCurrentLocationAvailabilityLoading =>
      _isCurrentLocationAvailabilityLoading;
  String? get currentLocationAvailabilityError =>
      _currentLocationAvailabilityError;

  String? get exposureTimeLineLabel {
    final min = _minimumExposure;

    final rec = _recommendedExposure;

    if (min == null || rec == null) return null;

    return '${min.inMinutes}분 / ${rec.inMinutes}분';
  }

  static int indexOfObject(List<CatalogObject> objects, CatalogObject target) {
    return objects.indexWhere((o) => o.id == target.id);
  }

  static int _resolveInitialIndex(
    CatalogObject object,

    List<CatalogObject>? navigationObjects,
  ) {
    if (navigationObjects == null || navigationObjects.isEmpty) {
      return 0;
    }

    final index = indexOfObject(navigationObjects, object);

    return index >= 0 ? index : 0;
  }

  Future<void> onPageChanged(int index) async {
    if (index < 0 || index >= _objects.length || index == _currentIndex) {
      return;
    }

    _currentIndex = index;

    _resetRecordState();

    notifyListeners();

    await load();
  }

  void _resetRecordState() {
    _capturedState = null;

    _records = [];

    _captureCount = 0;

    _lastCapturedAt = null;

    _errorMessage = null;

    _equipmentRecommendation = ObjectEquipmentRecommendation.empty;

    _activeEquipment = const [];

    _minimumExposure = null;

    _recommendedExposure = null;

    _exposureGuidance = null;
    _registeredImagingAvailability = null;
    _currentLocationSite = null;
    _currentLocationAvailability = null;
    _currentLocationAvailabilityError = null;
  }

  Future<void> load() async {
    _isLoading = true;

    _errorMessage = null;

    notifyListeners();

    try {
      final full = await _catalogRepository.getById(object.id);
      if (full != null) {
        _objects[_currentIndex] = full;
      }

      final fetched = await _shootingRecordRepository.getByCelestialObjectId(
        object.id,
      );

      fetched.sort((a, b) => b.capturedAt.compareTo(a.capturedAt));

      try {
        await _photoOrder?.load();
      } catch (_) {
        // Keep the default order when local preferences cannot load.
      }
      _records = fetched;

      final projection = await _tryReconcileCapture();
      _captureCount = projection?.photoCount ?? fetched.length;
      _lastCapturedAt =
          projection?.latestCapturedAt ??
          (fetched.isNotEmpty ? fetched.first.capturedAt : null);
      if (projection != null) {
        _capturedState = projection.captured;
      } else if (_captureCount == 0 && isCaptured) {
        // Compatibility behavior for callers that do not inject projection.
        await _catalogRepository.updateCaptured(object.id, captured: false);
        _capturedState = false;
        _dataChanged = true;
      }

      await _loadEquipmentRecommendation();

      await _loadBaseExposureInfo();
      unawaited(refreshAvailability());
    } catch (error) {
      _errorMessage = error.toString();
    } finally {
      _isLoading = false;

      notifyListeners();
    }
  }

  Future<void> selectObservationSite(String siteId) async {
    final selected = _observationSites.where((site) => site.id == siteId);
    if (selected.isEmpty ||
        selected.first.id == _selectedRegisteredObservationSite?.id) {
      return;
    }
    _selectedRegisteredObservationSite = selected.first;
    await _loadRegisteredImagingAvailability(refreshSites: false);
  }

  Future<void> refreshAvailability() async {
    await Future.wait([
      _loadCurrentLocationAvailability(),
      _loadRegisteredImagingAvailability(),
    ]);
  }

  Future<void> _loadRegisteredImagingAvailability({
    bool refreshSites = true,
  }) async {
    final repository = _observationSiteRepository;
    final service = _availabilityService;
    if (repository == null || service == null) return;
    _isRegisteredAvailabilityLoading = true;
    notifyListeners();
    try {
      if (refreshSites) {
        _observationSites = await repository.list();
      }
      final currentId = _selectedRegisteredObservationSite?.id;
      ObservationSite? matchingSite;
      for (final candidate in _observationSites) {
        if (candidate.id == currentId) {
          matchingSite = candidate;
          break;
        }
      }
      _selectedRegisteredObservationSite = matchingSite;
      _selectedRegisteredObservationSite ??= _observationSites.isEmpty
          ? null
          : _observationSites.first;
      final site = _selectedRegisteredObservationSite;
      _registeredImagingAvailability = site == null
          ? null
          : await service.evaluate(object: object, site: site);
    } catch (error, stackTrace) {
      AppLogger.error(
        'CatalogDetail.RegisteredAvailability',
        error,
        stackTrace,
      );
      _registeredImagingAvailability = null;
    } finally {
      _isRegisteredAvailabilityLoading = false;
      _rebuildEquipmentRecommendation();
      notifyListeners();
    }
  }

  Future<void> _loadCurrentLocationAvailability() async {
    final conditionService = _observationConditionService;
    final service = _availabilityService;
    if (conditionService == null || service == null) return;
    _isCurrentLocationAvailabilityLoading = true;
    _currentLocationAvailabilityError = null;
    notifyListeners();
    try {
      final condition = await conditionService.getCurrentCondition();
      final now = DateTime.now();
      final site = ObservationSite(
        id: 'catalog-current-location',
        name: '현재 위치',
        latitude: condition.latitude,
        longitude: condition.longitude,
        bortle: condition.bortle,
        sqm: condition.sqm,
        trackingMode: TrackingMode.altAz,
        defaultMinAltitude: 0,
        defaultMaxAltitude: 90,
        createdAt: condition.createdAt,
        updatedAt: condition.createdAt,
      );
      final availability = await service.evaluate(
        object: object,
        site: site,
        referenceDate: now,
      );
      _currentLocationSite = site;
      _currentLocationAvailability = availability;
      await _loadBaseExposureInfo(referenceBortle: site.bortle);
    } catch (error, stackTrace) {
      AppLogger.error(
        'CatalogDetail.CurrentLocationAvailability',
        error,
        stackTrace,
      );
      _currentLocationSite = null;
      _currentLocationAvailability = null;
      _currentLocationAvailabilityError = '현재 위치를 확인할 수 없습니다.';
    } finally {
      _isCurrentLocationAvailabilityLoading = false;
      _rebuildEquipmentRecommendation();
      notifyListeners();
    }
  }

  Future<void> _loadEquipmentRecommendation() async {
    _activeEquipment = await _equipmentRepository.getAll(activeOnly: true);

    _rebuildEquipmentRecommendation();
  }

  void _rebuildEquipmentRecommendation() {
    final context = _captureRecommendationContext();

    _equipmentRecommendation = _equipmentRecommendationService
        .recommendForObject(
          object: object,
          equipment: _activeEquipment,
          captureContext: context,
        );
  }

  CaptureRecommendationContext? _captureRecommendationContext() {
    final registeredSite = _selectedRegisteredObservationSite;
    final registeredAvailability = _registeredImagingAvailability;
    if (registeredSite != null && registeredAvailability != null) {
      return _captureContextFor(
        site: registeredSite,
        availability: registeredAvailability,
      );
    }

    final currentSite = _currentLocationSite;
    final currentAvailability = _currentLocationAvailability;
    if (currentSite != null && currentAvailability != null) {
      return _captureContextFor(
        site: currentSite,
        availability: currentAvailability,
      );
    }
    return null;
  }

  CaptureRecommendationContext _captureContextFor({
    required ObservationSite site,
    required TargetImagingAvailability availability,
  }) {
    final recommendation = availability.recommendation;
    final window = recommendation?.observationWindow;
    final referenceTime = window?.optimalTime ?? availability.referenceDate;
    return CaptureRecommendationContext(
      siteName: site.name,
      bortle: site.bortle,
      sqm: site.sqm,
      targetAltitude:
          window?.optimalAltitude ??
          window?.peakAltitude ??
          window?.currentAltitude,
      moonIllumination: ObservationScoreService.computeMoonInfo(
        referenceTime,
      ).illumination,
      moonSeparation: recommendation?.moonSeparation,
      observableMinutes:
          availability.usableMinutes ?? window?.totalObservableMinutes,
      referenceTime: referenceTime,
    );
  }

  Future<void> _loadBaseExposureInfo({int? referenceBortle}) async {
    _minimumExposure = null;

    _recommendedExposure = null;

    _exposureGuidance = null;

    try {
      final settings = await _baseExposureSettingsService.load();

      final profile = _profileProvider.profileFor(object);

      final bortle = referenceBortle ?? settings.referenceBortle;

      _minimumExposure = _exposurePolicy.calculateMinimumExposure(
        bortle: bortle,

        profile: profile,
      );

      _recommendedExposure = _exposurePolicy.calculateRecommendedExposure(
        bortle: bortle,

        profile: profile,
      );

      _exposureGuidance = _exposureGuidanceBuilder.build(
        profile: profile,

        referenceBortle: bortle,

        equipmentFit: _catalogEquipmentFit(),
      );
    } catch (_) {
      // Keep UI stable when settings cannot be loaded.
    }
  }

  ImagingEquipmentFit? _catalogEquipmentFit() {
    if (_equipmentRecommendation.imaging.isEmpty) return null;
    final best = _equipmentRecommendation.imaging.first;
    return ImagingEquipmentFit(
      score: best.score,
      screenFillPercent: best.screenFillPercent,
      equipmentId: best.equipment.id,
      equipmentName: best.equipment.name,
      framingRecommendation: best.framingRecommendation,
      supportsMosaic: best.equipment.supportsMosaic,
    );
  }

  /// 갤러리에서 사진을 선택하고 파일만 복사한다 (EXIF는 위저드에서 enrich).
  Future<PhotoRegistrationPayload?> pickPhotoAndPrepare() async {
    _isPicking = true;
    _errorMessage = null;
    notifyListeners();

    try {
      return await _registrationService.pickAndCopyOnly();
    } catch (error) {
      _errorMessage = error.toString();
      return null;
    } finally {
      _isPicking = false;
      notifyListeners();
    }
  }

  Future<PhotoRegistrationPayload> enrichPayload(
    PhotoRegistrationPayload stub,
  ) {
    return _registrationService.enrichPayload(stub);
  }

  /// 메타데이터 확인 후 ShootingRecord를 DB에 저장한다.
  ///
  /// 저장에 성공하면 저장된 [ShootingRecord]를 반환한다 (실패 시 null).
  Future<ShootingRecord?> savePhotoRecord(
    PhotoRegistrationPayload payload,
    ConfirmedMetadata confirmed, {
    PlateSolveResult? plateSolve,
  }) async {
    _errorMessage = null;

    try {
      await _registrationService.savePhotoFile(payload);

      final confirmedWithTarget = ConfirmedMetadata(
        targetName: confirmed.targetName ?? object.displayId,
        memo: confirmed.memo,
        capturedAt: confirmed.capturedAt,
        equipment: confirmed.equipment,
        equipmentId: confirmed.equipmentId,
        integrationSeconds: confirmed.integrationSeconds,
        address: confirmed.address,
        locationName: confirmed.locationName,
        lat: confirmed.lat,
        lng: confirmed.lng,
        stackNum: confirmed.stackNum,
        singleExpSec: confirmed.singleExpSec,
        totalExpSec: confirmed.totalExpSec,
        filter: confirmed.filter,
        iso: confirmed.iso,
        fstop: confirmed.fstop,
        focal: confirmed.focal,
      );

      final record = await _registrationService.registerPhotoRecord(
        payload: payload,
        confirmed: confirmedWithTarget,
        celestialObjectId: object.id,
        catalogObject: object,
        detectMethod: DetectMethod.manual,
        plateSolve: plateSolve,
      );

      AppLogger.metadata('CatalogDetail', 'UI Success');

      if (record.isRepresentative) {
        _records = _records
            .map((r) => r.copyWith(isRepresentative: false))
            .toList();
      }

      final capturedAt = record.capturedAt;

      _capturedState = true;

      if (_lastCapturedAt == null || capturedAt.isAfter(_lastCapturedAt!)) {
        _lastCapturedAt = capturedAt;
      }

      final insertIndex = _records.indexWhere(
        (r) => r.capturedAt.isBefore(capturedAt),
      );

      if (insertIndex == -1) {
        _records.add(record);
      } else {
        _records.insert(insertIndex, record);
      }

      _dataChanged = true;

      return record;
    } catch (error) {
      _errorMessage = error.toString();

      return null;
    } finally {
      notifyListeners();
    }
  }

  /// OwnerName 또는 파일명에서 추출한 대상명이 이 카탈로그 항목과 일치하는지 확인한다.

  ///

  /// 공백 제거 + 대문자 정규화 후 displayId 및 name과 비교한다.

  bool isMetadataTargetMatch(String? metadataTarget) {
    return _metadataService.isTargetMatch(
      metadataTarget,

      object.displayId,

      object.name,
    );
  }

  /// 사진 없이 날짜와 메모만으로 촬영 기록을 수동 등록한다.

  Future<void> addManualRecord(DateTime capturedAt, String memo) async {
    _errorMessage = null;

    try {
      final now = DateTime.now();

      final record = ShootingRecord(
        id: const Uuid().v4(),

        celestialObjectId: object.id,

        capturedAt: capturedAt,

        memo: memo,

        createdAt: now,
      );

      await _shootingRecordRepository.save(record);

      final projection = await _tryReconcileCapture();
      if (projection == null && _captureProjection == null) {
        final dateStr =
            '${capturedAt.year}-${capturedAt.month.toString().padLeft(2, '0')}-${capturedAt.day.toString().padLeft(2, '0')}';
        await _catalogRepository.updateCaptured(
          object.id,
          captured: true,
          capturedDate: dateStr,
        );
      }

      _captureCount = projection?.photoCount ?? (_captureCount + 1);
      _capturedState = projection?.captured ?? true;
      _lastCapturedAt =
          projection?.latestCapturedAt ??
          ((_lastCapturedAt == null || capturedAt.isAfter(_lastCapturedAt!))
              ? capturedAt
              : _lastCapturedAt);

      final insertIndex = _records.indexWhere(
        (r) => r.capturedAt.isBefore(capturedAt),
      );

      if (insertIndex == -1) {
        _records.add(record);
      } else {
        _records.insert(insertIndex, record);
      }

      _dataChanged = true;
    } catch (error) {
      _errorMessage = error.toString();
    } finally {
      notifyListeners();
    }
  }

  Future<CatalogCaptureProjection?> _tryReconcileCapture() async {
    final projection = _captureProjection;
    if (projection == null) return null;
    try {
      return await projection.reconcileObject(object.id);
    } catch (error, stackTrace) {
      AppLogger.error('CatalogDetail.CaptureProjection', error, stackTrace);
      return null;
    }
  }

  Future<void> deleteObject() async {
    _errorMessage = null;

    if (!object.canDelete) {
      _errorMessage = '기본 카탈로그 대상은 삭제할 수 없습니다.';
      notifyListeners();
      return;
    }

    try {
      await _catalogRepository.delete(object.id);

      _dataChanged = true;

      _objects.removeAt(_currentIndex);

      if (_objects.isEmpty) {
        notifyListeners();

        return;
      }

      if (_currentIndex >= _objects.length) {
        _currentIndex = _objects.length - 1;
      }

      _resetRecordState();

      await load();
    } catch (error) {
      _errorMessage = error.toString();

      notifyListeners();
    }
  }

  Future<void> setRepresentativePhoto(String recordId) async {
    _errorMessage = null;

    try {
      await _shootingRecordRepository.setRepresentative(recordId);

      _records = _records
          .map((r) => r.copyWith(isRepresentative: r.id == recordId))
          .toList();

      _dataChanged = true;
    } catch (error) {
      _errorMessage = error.toString();
    } finally {
      notifyListeners();
    }
  }

  ShootingRecord? get representativeRecord {
    for (final record in _records) {
      if (record.isRepresentative &&
          record.photoUri != null &&
          record.photoUri!.isNotEmpty) {
        return record;
      }
    }

    for (final record in _records) {
      if (record.photoUri != null && record.photoUri!.isNotEmpty) {
        return record;
      }
    }

    return null;
  }
}
