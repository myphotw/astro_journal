import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import '../../data/repositories/bortle_repository.dart';
import '../../data/repositories/bortle_repository_impl.dart';
import '../../data/repositories/astronomy_event_repository.dart';
import '../../data/repositories/tc_backend_astronomy_event_repository.dart';
import '../../data/repositories/equipment_repository.dart';
import '../../data/repositories/equipment_repository_impl.dart';
import '../../data/datasources/gallery_cache_local_datasource.dart';
import '../../data/datasources/catalog_favorite_cache_data_source.dart';
import '../../data/datasources/astro_filter_local_datasource.dart';
import '../../data/repositories/astro_filter_repository.dart';
import '../../data/datasources/common_file_link_datasource.dart';
import '../../data/datasources/gallery_record_link_datasource.dart';
import '../../data/datasources/sync_checkpoint_datasource.dart';
import '../../data/datasources/observation_site_local_datasource.dart';
import '../../data/datasources/equipment_local_datasource.dart';
import '../../data/datasources/multi_night_framing_local_datasource.dart';
import '../../data/repositories/gallery_repository.dart';
import '../../data/repositories/gallery_shooting_record_repository_adapter.dart';
import '../../data/repositories/hybrid_gallery_repository.dart';
import '../../data/repositories/catalog_repository.dart';
import '../../data/repositories/catalog_repository_impl.dart';
import '../../data/repositories/observation_site_repository.dart';
import '../../data/repositories/observation_site_repository_impl.dart';
import '../../data/repositories/multi_night_framing_reference_repository_impl.dart';
import '../../data/repositories/photo_object_repository.dart';
import '../../data/repositories/photo_object_repository_impl.dart';
import '../../data/repositories/photo_repository.dart';
import '../../data/repositories/photo_repository_impl.dart';
import '../../data/repositories/shooting_record_repository.dart';
import '../../data/repositories/shooting_record_repository_impl.dart';
import '../../data/repositories/sync_outbox_repository.dart';
import '../../data/repositories/sync_outbox_repository_impl.dart';
import '../../features/catalog/viewmodel/catalog_view_model.dart';
import '../../features/gallery/viewmodel/gallery_view_model.dart';
import '../../features/gallery/viewmodel/plate_solve_view_model.dart';
import '../../features/photo_first/viewmodel/photo_first_registration_view_model.dart';
import '../../features/home/viewmodel/home_view_model.dart';
import '../../features/home/viewmodel/astronomy_events_view_model.dart';
import '../../features/light_pollution_map/viewmodel/light_pollution_map_view_model.dart';
import '../../features/main/viewmodel/main_back_navigation_view_model.dart';
import '../../features/horizon_scan/services/device_orientation_service.dart';
import '../../features/observation_site/viewmodel/active_observation_site_view_model.dart';
import '../../features/settings/viewmodel/equipment_view_model.dart';
import '../../services/target_imaging_availability_service.dart';
import '../../features/settings/viewmodel/settings_view_model.dart';
import '../../features/settings/viewmodel/tc_backend_view_model.dart';
import '../../services/stats_analytics_service.dart';
import '../../features/sky_map/viewmodel/sky_map_view_model.dart';
import '../../features/stats/viewmodel/stats_view_model.dart';
import '../../services/api_key_service.dart';
import '../../services/backup_service.dart';
import '../../services/celestial_object_search_service.dart';
import '../../services/celestial_position_service.dart';
import '../../services/exif_service.dart';
import '../../services/geocoding_service.dart';
import '../../services/location_service.dart';
import '../../services/metadata_service.dart';
import '../../services/mobile_display_scope_preferences.dart';
import '../../services/catalog_search_service.dart';
import '../../services/catalog_favorite_controller.dart';
import '../../services/catalog_capture_projection_service.dart';
import '../../services/photo_metadata_pipeline.dart';
import '../../services/photo_overlay_service.dart';
import '../../services/photo_registration_service.dart';
import '../../services/photo_service.dart';
import '../../services/exposure_policy.dart';
import '../../services/observation_condition_service.dart';
import '../../services/observation_engine.dart';
import '../../services/object_imaging_profile_provider.dart';
import '../../services/light_pollution_tile_preload_service.dart';
import '../../services/plate_solve/backend_only_plate_solve_provider.dart';
import '../../services/plate_solve/plate_solve_provider.dart';
import '../../services/plate_solve_service.dart';
import '../../services/plate_solve_settings_service.dart';
import '../../services/equipment/equipment_recommendation_service.dart';
import '../../services/recommendation_engine.dart';
import '../../services/scheduler_engine.dart';
import '../../services/recommendation_settings_service.dart';
import '../../services/base_exposure_settings_service.dart';
import '../../services/season_planner_filter_service.dart';
import '../../services/target_photo_order_service.dart';
import '../../services/tonight_shooting_plan_service.dart';
import '../../services/splash_image_service.dart';
import '../../services/weather_cache_service.dart';
import '../../services/weather_service.dart';
import '../../services/tc_backend_settings_service.dart';
import '../../services/tc_backend_catalog_favorite_service.dart';
import '../../services/tc_backend_upload_service.dart';
import '../../services/tc_backend_record_service.dart';
import '../../services/tc_backend_sync_coordinator.dart';
import '../../services/gallery_incremental_refresh_service.dart';
import '../../services/tc_backend_startup_resume_service.dart';
import '../../services/tc_backend_changes_service.dart';
import '../../services/tc_backend_external_api_client.dart';
import '../../services/tc_backend_plate_solve_service.dart';
import '../../services/tc_backend_pull_sync_coordinator.dart';
import '../../services/tc_backend_sync_gate.dart';
import '../../services/tc_backend_observation_site_service.dart';
import '../../services/observation_site_sync_coordinator.dart';
import '../../services/tc_backend_equipment_service.dart';
import '../../services/tc_backend_filter_service.dart';
import '../../services/astro_filter_sync_handler.dart';
import '../../services/equipment_sync_coordinator.dart';
import '../../services/tc_backend_multi_night_framing_service.dart';
import '../../services/multi_night_framing_sync_coordinator.dart';
import '../../services/multi_night_framing_match_service.dart';
import '../../services/tc_backend_auth_service.dart';
import '../../services/tc_backend_connection_manager.dart';
import '../../services/tc_backend_network_monitor.dart';
import '../../services/tc_backend_astrojournal_reset_service.dart';
import '../../services/astrojournal_capture_reset_coordinator.dart';
import '../../services/astrojournal_local_capture_reset_service.dart';
import '../navigation/app_navigation_notifier.dart';
import '../services/observation_context_invalidator.dart';

class AppProviders {
  AppProviders._();

  static List<SingleChildWidget> build(BuildContext context) {
    final observationContextInvalidator = ObservationContextInvalidator();
    final bortleRepository = BortleRepositoryImpl();
    final catalogRepository = CatalogRepositoryImpl();
    late EquipmentViewModel equipmentViewModel;
    late GalleryViewModel galleryViewModel;
    late Future<void> Function() refreshEquipmentCollection;
    late Future<void> Function() scheduleEquipmentSync;
    final equipmentLocalDataSource = EquipmentLocalDataSource(
      syncMutationsEnabled: true,
    );
    final equipmentRepository = EquipmentRepositoryImpl(
      dataSource: equipmentLocalDataSource,
      contextInvalidator: observationContextInvalidator,
      onCollectionChanged: () => refreshEquipmentCollection(),
      scheduleSync: () => scheduleEquipmentSync(),
    );
    final shootingRecordRepository = ShootingRecordRepositoryImpl();
    final photoRepository = PhotoRepositoryImpl();
    late Future<void> Function() refreshObservationSiteCollection;
    late Future<void> Function() scheduleObservationSiteSync;
    final observationSiteLocalDataSource = ObservationSiteLocalDataSource(
      syncMutationsEnabled: true,
    );
    final observationSiteRepository = ObservationSiteRepositoryImpl(
      dataSource: observationSiteLocalDataSource,
      contextInvalidator: observationContextInvalidator,
      onCollectionChanged: () => refreshObservationSiteCollection(),
      scheduleSync: () => scheduleObservationSiteSync(),
    );
    final photoObjectRepository = PhotoObjectRepositoryImpl();
    final exifService = ExifService();
    final photoService = PhotoService(photoRepository, exifService);
    final apiKeyService = ApiKeyService();
    final tcBackendSettingsService = TcBackendSettingsService.autoConfigured();
    const tcBackendTokenStore = BuildConfiguredTcBackendTokenStore();
    final tcBackendAuthHeaders = TcBackendAuthHeaders(tcBackendTokenStore);
    final tcBackendNetworkMonitor = TcBackendNetworkMonitor();
    final tcBackendConnectionManager = TcBackendConnectionManager(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
      networkChanges: tcBackendNetworkMonitor.changes,
    );
    final tcBackendMediaAuthService = TcBackendMediaAuthService(
      tcBackendSettingsService,
      tcBackendAuthHeaders,
    );
    final externalApiClient = TcBackendExternalApiClient(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
    );
    final astronomyEventRepository = TcBackendAstronomyEventRepository(
      externalApiClient,
    );
    final astronomyEventsViewModel = AstronomyEventsViewModel(
      astronomyEventRepository,
    );
    final geocodingService = GeocodingService(backendClient: externalApiClient);
    final galleryCache = GalleryCacheLocalDataSource();
    final galleryRecordLinks = SyncOutboxGalleryRecordLinkDataSource();
    final commonFileLinks = SyncOutboxCommonFileLinkDataSource();
    final galleryRepository = HybridGalleryRepository(
      settingsService: tcBackendSettingsService,
      cache: galleryCache,
      authHeaders: tcBackendAuthHeaders,
    );
    final catalogCaptureProjection = CatalogCaptureProjectionService(
      catalogRepository: catalogRepository,
      localRecords: shootingRecordRepository,
      galleryRepository: galleryRepository,
      recordLinks: galleryRecordLinks,
    );
    final tcBackendUploadService = TcBackendUploadService(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
    );
    final tcBackendRecordService = TcBackendRecordService(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
    );
    final syncOutboxRepository = SyncOutboxRepositoryImpl();
    final syncGate = TcBackendSyncGate();
    final activeObservationSiteViewModel = ActiveObservationSiteViewModel(
      observationSiteRepository,
      contextInvalidator: observationContextInvalidator,
    );
    refreshObservationSiteCollection = () =>
        activeObservationSiteViewModel.load(force: true);
    final observationSiteRemoteApi = TcBackendObservationSiteService(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
      canReferenceDefaultEquipment: equipmentLocalDataSource.isServerBacked,
    );
    final observationSiteSyncCoordinator = ObservationSiteSyncCoordinator(
      remoteApi: observationSiteRemoteApi,
      localDataSource: observationSiteLocalDataSource,
      settingsService: tcBackendSettingsService,
      syncGate: syncGate,
      scheduleDrain: scheduleTcBackendDrainWithTimer,
      onCollectionChanged: () => refreshObservationSiteCollection(),
      onObservingConditionsChanged: () => observationContextInvalidator
          .invalidate(ObservationContextChange.observationSite),
      canReferenceDefaultEquipment: equipmentLocalDataSource.isServerBacked,
      hasLocalDefaultEquipment: (equipmentId) async =>
          await equipmentLocalDataSource.getById(equipmentId) != null,
    );
    scheduleObservationSiteSync = observationSiteSyncCoordinator.drain;
    final equipmentRemoteApi = TcBackendEquipmentService(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
    );
    void Function()? resumeFilterPush;
    final equipmentSyncCoordinator = EquipmentSyncCoordinator(
      remoteApi: equipmentRemoteApi,
      localDataSource: equipmentLocalDataSource,
      settingsService: tcBackendSettingsService,
      syncGate: syncGate,
      scheduleDrain: scheduleTcBackendDrainWithTimer,
      onCollectionChanged: () async {
        await refreshEquipmentCollection();
        resumeFilterPush?.call();
      },
      onEquipmentConditionsChanged: () => observationContextInvalidator
          .invalidate(ObservationContextChange.equipment),
    );
    scheduleEquipmentSync = () async {
      await equipmentSyncCoordinator.drain();
      await observationSiteSyncCoordinator.drain();
    };
    late Future<void> Function() scheduleMultiNightFramingSync;
    final multiNightFramingLocalDataSource = MultiNightFramingLocalDataSource(
      syncMutationsEnabled: true,
    );
    final multiNightFramingRepository =
        MultiNightFramingReferenceRepositoryImpl(
          multiNightFramingLocalDataSource,
          scheduleSync: () => scheduleMultiNightFramingSync(),
        );
    final multiNightFramingRemoteApi = TcBackendMultiNightFramingService(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
    );
    final multiNightFramingSyncCoordinator = MultiNightFramingSyncCoordinator(
      remoteApi: multiNightFramingRemoteApi,
      localDataSource: multiNightFramingLocalDataSource,
      settingsService: tcBackendSettingsService,
      syncGate: syncGate,
      scheduleDrain: scheduleTcBackendDrainWithTimer,
      onCollectionChanged: multiNightFramingRepository.notifyCanonicalChanged,
    );
    scheduleMultiNightFramingSync = () async {
      await equipmentSyncCoordinator.drain();
      await observationSiteSyncCoordinator.drain();
      await multiNightFramingSyncCoordinator.drain();
    };
    const multiNightFramingMatchService = MultiNightFramingMatchService();
    late Future<void> Function() refreshAfterCaptureReset;
    late PhotoFirstRegistrationViewModel photoFirstViewModel;
    final localCaptureReset = AstroJournalLocalCaptureResetService(
      onDataChanged: () => refreshAfterCaptureReset(),
    );
    final resetApi = TcBackendAstroJournalResetService(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
    );
    final captureResetCoordinator = AstroJournalCaptureResetCoordinator(
      resetApi,
      localCaptureReset,
      syncGate,
    );
    final filterLocal = AstroFilterLocalDataSource();
    final filterApi = TcBackendFilterService(
      settings: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
    );
    final filterSync = AstroFilterSyncHandler(
      remote: filterApi, local: filterLocal, equipment: equipmentLocalDataSource,
      equipmentRemote: equipmentRemoteApi, outbox: syncOutboxRepository,
      syncGate: syncGate,
    );
    final syncCoordinator = TcBackendSyncCoordinator(
      syncOutboxRepository,
      shootingRecordRepository,
      tcBackendSettingsService,
      tcBackendUploadService,
      recordService: tcBackendRecordService,
      galleryRepository: galleryRepository,
      catalogCaptureReconciler: (catalogObjectId) => catalogCaptureProjection
          .reconcileObject(catalogObjectId, includeRemote: false),
      syncGate: syncGate,
      scheduleDrain: scheduleTcBackendDrainWithTimer,
      filterSync: filterSync,
    );
    resumeFilterPush = () => unawaited(filterLocal.hasQueuedOperations().then((queued) {
      if (queued) syncCoordinator.requestFilterDrain();
    }).catchError((Object _) {}));
    final filterRepository = AstroFilterRepository(
      filterLocal, syncOutboxRepository, remote: filterApi,
      schedulePush: syncCoordinator.requestFilterDrain,
    );
    final syncCheckpoints = GalleryCacheSyncCheckpointDataSource(galleryCache);
    late Future<void> Function() refreshAfterPull;
    final changesService = TcBackendChangesService(
      settingsService: tcBackendSettingsService,
      authHeaders: tcBackendAuthHeaders,
    );
    final pullSyncCoordinator = TcBackendPullSyncCoordinator(
      changesApi: changesService,
      checkpoints: syncCheckpoints,
      galleryRepository: galleryRepository,
      shootingRecordRepository: shootingRecordRepository,
      recordLinks: galleryRecordLinks,
      settingsService: tcBackendSettingsService,
      syncGate: syncGate,
      catalogCaptureProjection: catalogCaptureProjection,
      localCaptureReset: localCaptureReset,
      onObservationRecordsChanged: () => refreshAfterPull(),
      observationSiteChangeApplier: observationSiteSyncCoordinator.applyChange,
      equipmentChangeApplier: equipmentSyncCoordinator.applyChange,
      multiNightFramingChangeApplier:
          multiNightFramingSyncCoordinator.applyChange,
      filterSync: filterSync,
    );
    final galleryIncrementalRefresh = GalleryIncrementalRefreshService(
      pull: pullSyncCoordinator,
      connection: tcBackendConnectionManager,
    );
    final startupResumeService = TcBackendStartupResumeService(
      tcBackendSettingsService,
      TcBackendCompositeSyncRunner([
        equipmentSyncCoordinator,
        observationSiteSyncCoordinator,
        multiNightFramingSyncCoordinator,
        syncCoordinator,
        galleryIncrementalRefresh,
      ]),
      reconcileCatalog: () async {
        await catalogCaptureProjection.reconcileAll(cacheOnly: true);
      },
    );
    final metadataService = MetadataService();
    final catalogSearchService = CatalogSearchService();
    late void Function() invalidateStatsRecords;
    late Future<void> Function() refreshCatalogPhotoCounts;
    final galleryShootingRecordRepository =
        GalleryShootingRecordRepositoryAdapter(
          galleryRepository: galleryRepository,
          localRepository: shootingRecordRepository,
          catalogRepository: catalogRepository,
          projectionMapper: GalleryObservationProjectionMapper(
            catalogSearchService,
          ),
          linkDataSource: galleryRecordLinks,
          syncOutboxRepository: syncOutboxRepository,
          syncCoordinator: syncCoordinator,
          catalogCaptureProjection: catalogCaptureProjection,
          onRecordsChanged: () {
            invalidateStatsRecords();
            unawaited(refreshCatalogPhotoCounts());
          },
        );
    final metadataPipeline = PhotoMetadataPipeline(
      metadataService: metadataService,
      exifService: exifService,
    );
    final registrationService = PhotoRegistrationService(
      photoService: photoService,
      apiKeyService: apiKeyService,
      exifService: exifService,
      shootingRecordRepository: shootingRecordRepository,
      catalogRepository: catalogRepository,
      metadataPipeline: metadataPipeline,
      tcBackendUploadService: tcBackendUploadService,
      syncOutboxRepository: syncOutboxRepository,
      syncCoordinator: syncCoordinator,
      catalogCaptureProjection: catalogCaptureProjection,
    );
    final backupService = BackupService();
    final weatherService = WeatherService(
      apiKeyService,
      backendClient: externalApiClient,
    );
    final plateSolveSettingsService = PlateSolveSettingsService();
    const backendOnlyPlateSolveProvider = BackendOnlyPlateSolveProvider();
    final backendPlateSolveService = TcBackendPlateSolveService(
      client: externalApiClient,
    );
    final plateSolveService = PlateSolveService(
      <PlateSolveProvider>[backendOnlyPlateSolveProvider],
      plateSolveSettingsService,
      backendService: backendPlateSolveService,
    );
    final celestialObjectSearchService = CelestialObjectSearchService(
      catalogRepository,
      photoObjectRepository,
    );
    final photoOverlayService = PhotoOverlayService(catalogRepository);
    final weatherCacheService = WeatherCacheService();
    final locationService = LocationService();
    final deviceOrientationService = NativeDeviceOrientationService();
    final recommendationSettingsService = RecommendationSettingsService();
    final baseExposureSettingsService = BaseExposureSettingsService();
    final tonightShootingPlanService = TonightShootingPlanService();
    final seasonPlannerFilterService = SeasonPlannerFilterService();
    final splashImageService = SplashImageService();
    final celestialPositionService = CelestialPositionService();
    final observationConditionService = ObservationConditionService(
      locationService,
      bortleRepository,
    );
    final exposurePolicy = ExposurePolicy();
    const profileProvider = ObjectImagingProfileProvider();
    const equipmentRecommendationService = EquipmentRecommendationService();
    final observationEngine = ObservationEngine(
      observationConditionService,
      celestialPositionService,
    );
    const schedulerEngine = SchedulerEngine();
    final recommendationEngine = RecommendationEngine(
      celestialPositionService,
      exposurePolicy,
      profileProvider,
      schedulerEngine,
    );
    final targetImagingAvailabilityService = TargetImagingAvailabilityService(
      observationEngine,
      recommendationEngine,
      weatherService: weatherService,
      multiNightRepository: multiNightFramingRepository,
      multiNightMatchService: multiNightFramingMatchService,
    );
    final tilePreloadService = LightPollutionTilePreloadService(
      shootingRecordRepository,
      observationConditionService,
    );

    photoFirstViewModel = PhotoFirstRegistrationViewModel(
      catalogRepository,
      registrationService,
      catalogSearchService,
    );

    final homeViewModel = HomeViewModel(
      catalogRepository,
      weatherService,
      locationService,
      recommendationSettingsService,
      observationEngine,
      recommendationEngine,
      celestialPositionService,
      weatherCacheService,
      tonightShootingPlanService,
      equipmentRepository,
      equipmentRecommendationService,
      schedulerEngine,
      activeObservationSiteViewModel,
      observationContextInvalidator,
      multiNightFramingRepository,
      multiNightFramingMatchService,
      galleryShootingRecordRepository,
    );

    final catalogFavorites = CatalogFavoriteController(
      remoteApi: TcBackendCatalogFavoriteService(
        settingsService: tcBackendSettingsService,
        authHeaders: tcBackendAuthHeaders,
      ),
      cache: CatalogFavoriteCacheLocalDataSource(galleryCache),
      catalogRepository: catalogRepository,
    );

    // Home/Catalog/Gallery/Stats 등은 AppStartupViewModel이 순차 preload한다.
    // 탭 첫 진입 시 MainShell._ensureTabLoaded는 hasLoaded면 재로드하지 않는다.
    // Same Windows shell condition as AstroJournalApp.
    final mobileDisplayPreferences =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
        ? null
        : const MobileDisplayScopePreferences();
    final catalogViewModel = CatalogViewModel(
      catalogRepository,
      galleryShootingRecordRepository,
      equipmentRepository,
      equipmentRecommendationService,
      captureProjection: catalogCaptureProjection,
      catalogFavorites: catalogFavorites,
      displayPreferences: mobileDisplayPreferences,
    );

    final targetPhotoOrder = TargetPhotoOrderService();
    refreshCatalogPhotoCounts = catalogViewModel.refreshRegisteredPhotoCounts;
    galleryViewModel = GalleryViewModel(
      galleryShootingRecordRepository,
      catalogRepository,
      catalogSearchService,
      equipmentRepository: equipmentRepository,
      photoOrder: targetPhotoOrder,
      onCanonicalRecordsLoaded: catalogViewModel.acceptRegisteredPhotoRecords,
    );

    final plateSolveViewModel = PlateSolveViewModel(
      plateSolveService,
      plateSolveSettingsService,
      galleryViewModel,
      celestialObjectSearchService,
      catalogRepository,
      equipmentRepository,
      commonFileLinks: commonFileLinks,
      backendPlateSolveService: backendPlateSolveService,
    );

    final statsAnalyticsService = StatsAnalyticsService();

    final statsViewModel = StatsViewModel(
      galleryShootingRecordRepository,
      catalogRepository,
      statsAnalyticsService,
    );
    invalidateStatsRecords = statsViewModel.invalidateRecords;

    final lightPollutionMapViewModel = LightPollutionMapViewModel(
      observationConditionService,
      geocodingService,
      tilePreloadService,
      weatherService,
      observationSiteRepository,
      observationEngine,
    );

    refreshAfterCaptureReset = () async {
      photoFirstViewModel.reset();
      await Future.wait([
        galleryViewModel.load(),
        statsViewModel.load(),
        homeViewModel.load(),
        catalogViewModel.load(),
      ]);
    };

    final settingsViewModel = SettingsViewModel(
      captureResetCoordinator,
      backupService,
    );

    final tcBackendViewModel = TcBackendViewModel(
      tcBackendSettingsService,
      syncOutboxRepository: syncOutboxRepository,
      retryFailed: syncCoordinator.retryFailed,
      plateSolveSummaryLoader: backendPlateSolveService.getSummary,
      tokenStore: tcBackendTokenStore,
      authHeaders: tcBackendAuthHeaders,
      connectionManager: tcBackendConnectionManager,
    );
    refreshAfterPull = () async {
      await galleryViewModel.load(silent: true, afterPull: true);
      await Future.wait([
        // A pull-only Gallery load can contain an incomplete initial cache.
        // Use the normal full-snapshot contract for registered photo counts.
        catalogViewModel.refreshRegisteredPhotoCounts(),
        tcBackendViewModel.refreshPlateSolveSummary(),
      ]);
    };

    equipmentViewModel = EquipmentViewModel(equipmentRepository);
    refreshEquipmentCollection = () async {
      await equipmentViewModel.load();
      await galleryViewModel.refreshEquipmentDisplayNames();
    };

    final skyMapViewModel = SkyMapViewModel(
      catalogRepository,
      equipmentRepository,
      activeObservationSiteViewModel,
      null,
      catalogFavorites,
      mobileDisplayPreferences,
    );

    final appNavigationNotifier = AppNavigationNotifier();
    final mainBackNavigationViewModel = MainBackNavigationViewModel(
      appNavigationNotifier,
    );

    return [
      ChangeNotifierProvider.value(value: appNavigationNotifier),
      ChangeNotifierProvider.value(value: mainBackNavigationViewModel),
      Provider<BortleRepository>.value(value: bortleRepository),
      Provider<AstronomyEventRepository>.value(value: astronomyEventRepository),
      Provider<CatalogRepository>.value(value: catalogRepository),
      ChangeNotifierProvider<CatalogFavoriteController>(
        create: (_) => catalogFavorites,
      ),
      Provider<EquipmentRepository>.value(value: equipmentRepository),
      Provider<ShootingRecordRepository>.value(value: shootingRecordRepository),
      Provider<PhotoRepository>.value(value: photoRepository),
      Provider<ObservationSiteRepository>.value(
        value: observationSiteRepository,
      ),
      ChangeNotifierProvider<ObservationContextInvalidator>.value(
        value: observationContextInvalidator,
      ),
      Provider<PhotoObjectRepository>.value(value: photoObjectRepository),
      Provider<PhotoService>.value(value: photoService),
      Provider<ExifService>.value(value: exifService),
      Provider<GeocodingService>.value(value: geocodingService),
      Provider<ApiKeyService>.value(value: apiKeyService),
      Provider<TcBackendSettingsService>.value(value: tcBackendSettingsService),
      Provider<TcBackendTokenStore>.value(value: tcBackendTokenStore),
      Provider<TcBackendAuthHeaders>.value(value: tcBackendAuthHeaders),
      ChangeNotifierProvider<TcBackendConnectionManager>.value(
        value: tcBackendConnectionManager,
      ),
      Provider<TcBackendMediaAuthService>.value(
        value: tcBackendMediaAuthService,
      ),
      Provider<GalleryRepository>.value(value: galleryRepository),
      Provider<GalleryShootingRecordRepositoryAdapter>.value(
        value: galleryShootingRecordRepository,
      ),
      Provider<TcBackendUploadService>.value(value: tcBackendUploadService),
      Provider<TcBackendRecordService>.value(value: tcBackendRecordService),
      Provider<TcBackendChangesService>.value(value: changesService),
      Provider<ObservationSiteRemoteApi>.value(value: observationSiteRemoteApi),
      Provider<EquipmentRemoteApi>.value(value: equipmentRemoteApi),
      Provider<MultiNightFramingRemoteApi>.value(
        value: multiNightFramingRemoteApi,
      ),
      Provider<ObservationSiteSyncCoordinator>.value(
        value: observationSiteSyncCoordinator,
      ),
      Provider<EquipmentSyncCoordinator>.value(value: equipmentSyncCoordinator),
      ChangeNotifierProvider<MultiNightFramingReferenceRepositoryImpl>.value(
        value: multiNightFramingRepository,
      ),
      Provider<MultiNightFramingSyncCoordinator>.value(
        value: multiNightFramingSyncCoordinator,
      ),
      Provider<MultiNightFramingMatchService>.value(
        value: multiNightFramingMatchService,
      ),
      Provider<SyncOutboxRepository>.value(value: syncOutboxRepository),
      Provider<SyncCheckpointDataSource>.value(value: syncCheckpoints),
      Provider<TcBackendSyncGate>.value(value: syncGate),
      Provider<TcBackendFilterService>.value(value: filterApi),
      Provider<AstroFilterRepository>.value(value: filterRepository),
      Provider<AstroJournalResetApi>.value(value: resetApi),
      Provider<AstroJournalLocalCaptureReset>.value(value: localCaptureReset),
      Provider<AstroJournalCaptureResetCoordinator>.value(
        value: captureResetCoordinator,
      ),
      Provider<TcBackendSyncCoordinator>.value(value: syncCoordinator),
      Provider<TcBackendPullSyncCoordinator>.value(value: pullSyncCoordinator),
      Provider<GalleryIncrementalRefreshService>.value(
        value: galleryIncrementalRefresh,
      ),
      Provider<TcBackendStartupResumeService>.value(
        value: startupResumeService,
      ),
      Provider<MetadataService>.value(value: metadataService),
      Provider<CatalogSearchService>.value(value: catalogSearchService),
      Provider<TargetPhotoOrderService>.value(value: targetPhotoOrder),
      ChangeNotifierProvider<CatalogCaptureProjectionService>.value(
        value: catalogCaptureProjection,
      ),
      Provider<PhotoMetadataPipeline>.value(value: metadataPipeline),
      Provider<PhotoRegistrationService>.value(value: registrationService),
      Provider<PhotoOverlayService>.value(value: photoOverlayService),
      Provider<BackupService>.value(value: backupService),
      Provider<WeatherService>.value(value: weatherService),
      Provider<PlateSolveSettingsService>.value(
        value: plateSolveSettingsService,
      ),
      Provider<PlateSolveService>.value(value: plateSolveService),
      Provider<TcBackendPlateSolveService>.value(
        value: backendPlateSolveService,
      ),
      Provider<WeatherCacheService>.value(value: weatherCacheService),
      Provider<LocationService>.value(value: locationService),
      Provider<DeviceOrientationService>.value(value: deviceOrientationService),
      ChangeNotifierProvider.value(value: activeObservationSiteViewModel),
      Provider<RecommendationSettingsService>.value(
        value: recommendationSettingsService,
      ),
      Provider<BaseExposureSettingsService>.value(
        value: baseExposureSettingsService,
      ),
      Provider<TonightShootingPlanService>.value(
        value: tonightShootingPlanService,
      ),
      Provider<SeasonPlannerFilterService>.value(
        value: seasonPlannerFilterService,
      ),
      Provider<CelestialPositionService>.value(value: celestialPositionService),
      Provider<ObservationConditionService>.value(
        value: observationConditionService,
      ),
      Provider<ExposurePolicy>.value(value: exposurePolicy),
      Provider<ObjectImagingProfileProvider>.value(value: profileProvider),
      Provider<EquipmentRecommendationService>.value(
        value: equipmentRecommendationService,
      ),
      Provider<ObservationEngine>.value(value: observationEngine),
      Provider<RecommendationEngine>.value(value: recommendationEngine),
      Provider<TargetImagingAvailabilityService>.value(
        value: targetImagingAvailabilityService,
      ),
      Provider<SchedulerEngine>.value(value: schedulerEngine),
      Provider<StatsAnalyticsService>.value(value: statsAnalyticsService),
      Provider<SplashImageService>.value(value: splashImageService),
      ChangeNotifierProvider.value(value: photoFirstViewModel),
      ChangeNotifierProvider.value(value: homeViewModel),
      ChangeNotifierProvider.value(value: astronomyEventsViewModel),
      ChangeNotifierProvider.value(value: catalogViewModel),
      ChangeNotifierProvider.value(value: galleryViewModel),
      ChangeNotifierProvider.value(value: plateSolveViewModel),
      ChangeNotifierProvider.value(value: lightPollutionMapViewModel),
      ChangeNotifierProvider.value(value: statsViewModel),
      ChangeNotifierProvider.value(value: settingsViewModel),
      ChangeNotifierProvider.value(value: tcBackendViewModel),
      ChangeNotifierProvider.value(value: equipmentViewModel),
      ChangeNotifierProvider.value(value: skyMapViewModel),
    ];
  }
}
