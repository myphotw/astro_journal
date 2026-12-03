import 'dart:async';

import 'package:astro_journal/core/constants/catalog_type.dart';
import 'package:astro_journal/core/constants/equipment_kind.dart';
import 'package:astro_journal/core/constants/equipment_purpose.dart';
import 'package:astro_journal/data/models/astro_filter.dart';
import 'package:astro_journal/data/models/capture_filter_snapshot.dart';
import 'package:astro_journal/data/models/catalog_object.dart';
import 'package:astro_journal/data/models/equipment.dart';
import 'package:astro_journal/data/models/equipment_capture_capability.dart';
import 'package:astro_journal/data/models/exif_info.dart';
import 'package:astro_journal/data/models/observation_site.dart';
import 'package:astro_journal/data/models/photo_metadata.dart';
import 'package:astro_journal/data/repositories/astro_filter_repository.dart';
import 'package:astro_journal/data/repositories/equipment_repository.dart';
import 'package:astro_journal/data/repositories/observation_site_repository.dart';
import 'package:astro_journal/features/desktop/view/pc_photo_registration_screen.dart';
import 'package:astro_journal/features/photo_first/models/registration_session.dart';
import 'package:astro_journal/features/photo_first/viewmodel/photo_first_registration_view_model.dart';
import 'package:astro_journal/services/photo_registration_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _object = CatalogObject(
  id: 'M42',
  number: 42,
  catalog: CatalogType.messier,
  name: '오리온 대성운',
  type: '성운',
  constellation: '오리온',
  ra: '-',
  dec: '-',
  magnitude: '-',
);

class _Equipment extends Fake implements EquipmentRepository {
  _Equipment([this.items = const []]);

  final List<Equipment> items;

  @override
  Future<List<Equipment>> getAll({bool activeOnly = false}) async => items;
}

const _builtIn = AvailableEquipmentFilter(
  source: AvailableFilterSource.builtIn,
  filterId: '00000000-0000-4000-8000-000000000011',
  type: AstroFilterType.infraredCut,
  productName: '내장 제품',
);
const _external = AvailableEquipmentFilter(
  source: AvailableFilterSource.external,
  filterId: '00000000-0000-4000-8000-000000000012',
  type: AstroFilterType.hydrogenAlphaOxygenIII,
  productName: '외부 제품',
  linkId: '00000000-0000-4000-8000-000000000013',
);

class _Filters extends Fake implements AstroFilterRepository {
  _Filters(this.read, {this.bootstrapped = true});

  final Future<List<AvailableEquipmentFilter>> Function(String) read;
  bool bootstrapped;

  @override
  Future<List<AvailableEquipmentFilter>> listAvailable(String equipmentId) => read(equipmentId);

  @override
  Future<bool> isBootstrapped() async => bootstrapped;
}

class _Sites extends Fake implements ObservationSiteRepository {
  _Sites([this.items = const []]);
  final List<ObservationSite> items;

  @override
  Future<List<ObservationSite>> list({bool includeDeleted = false}) async =>
      items;
}

class _Photos extends ChangeNotifier
    implements PhotoFirstRegistrationViewModel {
  @override
  List<CatalogObject> get allObjects => const [_object];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('equipment changes clear only unavailable choices and require explicit review', () {
    final session = RegistrationSession(payload: PhotoRegistrationPayload(
      photoId: 'review', localPath: 'review.jpg', originalFilename: 'review.jpg',
      exifInfo: ExifInfo.placeholder(filename: 'review.jpg'),
      metadata: const PhotoMetadata(),
    ));
    addTearDown(session.disposeNotifiers);
    session.selectEquipment('a', '장비 A');
    session.setCaptureFilters([for (final item in [_builtIn, _external])
      CaptureFilterSnapshot.fromAvailable(item),
    ]);
    session.selectEquipment('b', '장비 B');
    session.reconcileCaptureFilters(const [_external], complete: false);
    expect(session.captureFilters, hasLength(2));
    expect(session.captureFiltersNeedReview, isTrue);

    session.reconcileCaptureFilters(const [_external], complete: true);
    expect(session.captureFilters!.single.filterId, _external.filterId);
    expect(session.captureFiltersNeedReview, isTrue);
    session.setCaptureFilters(const []);
    final enriched = session.payload.copyWith(exifInfo:
        session.exifInfo.copyWith(filter: '가져온 필터'));
    session.applyEnrichedPayload(enriched);
    expect(session.captureFiltersNeedReview, isFalse);
    expect(session.toConfirmedMetadata().captureFilters, isEmpty);
    expect(session.filter, isNull);
  });

  testWidgets(
    'batch positions are independent and explicit site keeps its address',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final site = ObservationSite(
        id: 'gurye',
        name: '구례 관측지',
        address: '전라남도 구례군 산동면',
        latitude: 37,
        longitude: 127,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      RegistrationSession newPhoto(String filename, {double? lat}) =>
          RegistrationSession(
            payload: PhotoRegistrationPayload(
              photoId: filename,
              localPath: filename,
              originalFilename: filename,
              exifInfo: ExifInfo(
                filename: filename,
                size: '1',
                date: '',
                equipment: '',
                focal: '',
                fstop: '',
                exposure: '',
                iso: '',
                resolution: '',
                lat: lat,
                lng: lat == null ? null : 127,
                address: lat == null ? null : site.address,
              ),
              metadata: const PhotoMetadata(),
            ),
            selectedObject: _object,
          );
      final source = newPhoto('original.jpg', lat: 37.000000123);
      final noGps = newPhoto('no-gps.jpg');
      addTearDown(source.disposeNotifiers);
      addTearDown(noGps.disposeNotifiers);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<EquipmentRepository>.value(value: _Equipment()),
            Provider<ObservationSiteRepository>.value(value: _Sites([site])),
            ChangeNotifierProvider<PhotoFirstRegistrationViewModel>.value(
              value: _Photos(),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.windows),
            home: PcPhotoRegistrationScreen(initialSessions: [source, noGps]),
          ),
        ),
      );
      // These injected sessions have no decoded thumbnail; the placeholder
      // spinner stays animated. Advance the relevant transitions only.
      Future<void> pumpLocation() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();
      }

      await pumpLocation();
      expect(find.textContaining('주소:'), findsNothing);
      expect(source.toConfirmedMetadata().lat, isNull);
      expect(source.toConfirmedMetadata().address, isNull);
      expect(source.toConfirmedMetadata().locationName, isNull);

      final picker = find.byKey(const Key('capture-site-menu'));
      Future<void> selectSavedSite() async {
        await tester.ensureVisible(picker);
        await tester.tap(picker);
        await pumpLocation();
        await tester.tap(find.widgetWithText(MenuItemButton, '구례 관측지'));
        await pumpLocation();
      }

      await selectSavedSite();
      source.applyEnrichedPayload(
        source.payload.copyWith(
          exifInfo: source.exifInfo.copyWith(lat: 41, lng: 129),
        ),
      );
      await pumpLocation();
      expect(source.toConfirmedMetadata().lat, site.latitude);
      expect(source.toConfirmedMetadata().address, site.address);

      await tester.tap(find.text('no-gps.jpg'));
      await pumpLocation();
      expect(noGps.toConfirmedMetadata().address, isNull);
      expect(noGps.toConfirmedMetadata().lat, isNull);
      await selectSavedSite();
      expect(find.text('주소: ${site.address}'), findsOneWidget);
      expect(noGps.toConfirmedMetadata().locationName, site.name);
      expect(noGps.toConfirmedMetadata().address, site.address);
      expect(noGps.toConfirmedMetadata().lat, site.latitude);
      expect(source.toConfirmedMetadata().lat, site.latitude);
    },
  );

  testWidgets(
    'catalog entry retains the desktop queue, preview, and details columns',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 960));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final session = RegistrationSession(
        payload: PhotoRegistrationPayload(
          photoId: 'photo-1',
          localPath: 'missing-photo.jpg',
          originalFilename: 'missing-photo.jpg',
          exifInfo: ExifInfo(
            filename: 'missing-photo.jpg',
            size: '1',
            date: '',
            equipment: '',
            focal: '',
            fstop: '',
            exposure: '',
            iso: '',
            resolution: '',
          ),
          metadata: const PhotoMetadata(),
        ),
        selectedObject: _object,
      );
      addTearDown(session.disposeNotifiers);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<EquipmentRepository>.value(value: _Equipment()),
            Provider<ObservationSiteRepository>.value(value: _Sites()),
            ChangeNotifierProvider<PhotoFirstRegistrationViewModel>.value(
              value: _Photos(),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.windows),
            home: PcPhotoRegistrationScreen(
              initialSessions: [session],
              initialObject: _object,
            ),
          ),
        ),
      );
      await tester.pump();

      final queueX = tester.getTopLeft(find.text('등록할 사진')).dx;
      final previewX = tester
          .getTopLeft(find.text('missing-photo.jpg').last)
          .dx;
      final detailsX = tester.getTopLeft(find.text('등록 정보')).dx;
      expect(queueX, lessThan(previewX));
      expect(previewX, lessThan(detailsX));
      expect(find.textContaining('오리온 대성운'), findsWidgets);
      expect(find.text('대상 검색'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.binding.setSurfaceSize(const Size(800, 960));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('mobile keeps the same sections in a vertical workspace', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final session = RegistrationSession(
      payload: PhotoRegistrationPayload(
        photoId: 'mobile-photo',
        localPath: 'missing-photo.jpg',
        originalFilename: 'missing-photo.jpg',
        exifInfo: ExifInfo(
          filename: 'missing-photo.jpg',
          size: '1',
          date: '',
          equipment: '',
          focal: '',
          fstop: '',
          exposure: '',
          iso: '',
          resolution: '',
        ),
        metadata: const PhotoMetadata(),
      ),
      selectedObject: _object,
    );
    addTearDown(session.disposeNotifiers);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<EquipmentRepository>.value(value: _Equipment()),
          Provider<ObservationSiteRepository>.value(value: _Sites()),
          ChangeNotifierProvider<PhotoFirstRegistrationViewModel>.value(
            value: _Photos(),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: PcPhotoRegistrationScreen(
            initialSessions: [session],
            initialObject: _object,
          ),
        ),
      ),
    );
    await tester.pump();

    final queueY = tester.getTopLeft(find.text('등록할 사진')).dy;
    final previewY = tester.getTopLeft(find.text('missing-photo.jpg').last).dy;
    final detailsY = tester.getTopLeft(find.text('등록 정보')).dy;
    expect(queueY, lessThan(previewY));
    expect(previewY, lessThan(detailsY));
    expect(find.text('대상 검색'), findsOneWidget);
    expect(find.text('저장 관측지 선택'), findsOneWidget);
    expect(find.textContaining('주소 검색'), findsNothing);
    expect(find.text('등록 전 촬영 · 위치 · Plate Solve 요약'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('equipment menu floats; only confirmed filters can be selected together', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const equipment = Equipment(
      id: 'equip-1',
      name: 'Draco',
      kind: EquipmentKind.smartTelescope,
      purpose: EquipmentPurpose.imaging,
      captureCapability: EquipmentCaptureCapability(
        filters: [
          EquipmentFilterCapability(
            id: 'filter-1',
            type: EquipmentFilterType.dualBand,
            name: '듀얼밴드',
          ),
        ],
      ),
    );
    final filters = _Filters((id) async {
      expect(id, equipment.id);
      return const [_builtIn, _external];
    }, bootstrapped: false);
    final session = RegistrationSession(
      payload: PhotoRegistrationPayload(
        photoId: 'menu-photo',
        localPath: 'missing-photo.jpg',
        originalFilename: 'missing-photo.jpg',
        exifInfo: ExifInfo(
          filename: 'missing-photo.jpg',
          size: '1',
          date: '',
          equipment: '',
          focal: '',
          fstop: '',
          exposure: '',
          iso: '',
          resolution: '',
        ),
        metadata: const PhotoMetadata(),
      ),
      selectedObject: _object,
    );
    addTearDown(session.disposeNotifiers);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<EquipmentRepository>.value(
            value: _Equipment(const [equipment]),
          ),
          Provider<AstroFilterRepository>.value(value: filters),
          Provider<ObservationSiteRepository>.value(value: _Sites()),
          ChangeNotifierProvider<PhotoFirstRegistrationViewModel>.value(
            value: _Photos(),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: PcPhotoRegistrationScreen(initialSessions: [session]),
        ),
      ),
    );
    await tester.pump();

    final equipmentField = find.byKey(
      const ValueKey('equipment-menu-photo-null'),
    );
    final locationY = tester.getTopLeft(find.text('관측 위치')).dy;
    await tester.tap(equipmentField);
    await tester.pump();
    final equipmentItem = find.widgetWithText(MenuItemButton, 'Draco');
    expect(equipmentItem, findsOneWidget);
    expect(tester.getTopLeft(find.text('관측 위치')).dy, locationY);
    final equipmentBottom = tester.getBottomLeft(equipmentField).dy;
    final equipmentMenuTop = tester
        .getTopLeft(find.byType(MenuItemButton).first)
        .dy;
    expect(equipmentMenuTop, greaterThanOrEqualTo(equipmentBottom - 20));
    expect(equipmentMenuTop, lessThanOrEqualTo(equipmentBottom + 24));
    await tester.tap(equipmentItem);
    await tester.pump();
    expect(session.equipmentId, 'equip-1');
    expect(find.widgetWithText(MenuItemButton, 'Draco'), findsNothing);

    final filterField = find.byKey(const Key('capture-filter-open'));
    await tester.ensureVisible(filterField);
    await tester.pump();
    expect(filterField, findsOneWidget);
    expect(find.textContaining('초기 필터 동기화 전'), findsOneWidget);
    expect(find.text('이 장비에서 사용할 수 있는 필터가 없습니다.'), findsNothing);
    final focalY = tester.getTopLeft(find.text('초점거리')).dy;
    await tester.tap(filterField);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.widgetWithText(CheckboxListTile, '내장 제품'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, '외부 제품'), findsOneWidget);
    expect(find.text('IR-cut · 내장'), findsOneWidget);
    expect(find.text('Hα/OIII · 외부'), findsOneWidget);
    expect(find.text('듀얼밴드'), findsNothing);
    expect(tester.getTopLeft(find.text('초점거리')).dy, focalY);
    await tester.tap(find.text('내장 제품'));
    await tester.pump();
    await tester.tap(find.text('외부 제품'));
    await tester.pump();
    await tester.tap(find.text('적용'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(session.captureFilters!.map((filter) => filter.filterId), [_builtIn.filterId, _external.filterId]);
    expect(find.text('✓ 외부 제품 · Hα/OIII · 외부'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a late filter load cannot replace the active equipment or another photo', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const firstEquipment = Equipment(id: 'a', name: '장비 A',
        kind: EquipmentKind.smartTelescope, purpose: EquipmentPurpose.imaging);
    const secondEquipment = Equipment(id: 'b', name: '장비 B',
        kind: EquipmentKind.smartTelescope, purpose: EquipmentPurpose.imaging);
    RegistrationSession photo(String id, String equipmentId) => RegistrationSession(
      payload: PhotoRegistrationPayload(photoId: id, localPath: '$id.jpg', originalFilename: '$id.jpg',
        exifInfo: ExifInfo.placeholder(filename: '$id.jpg').copyWith(equipmentId: equipmentId),
        metadata: const PhotoMetadata(),
      ),
      selectedObject: _object,
    );
    final first = photo('first', 'a');
    final second = photo('second', 'a');
    addTearDown(first.disposeNotifiers);
    addTearDown(second.disposeNotifiers);
    final lateFirst = Completer<List<AvailableEquipmentFilter>>();
    var readsForA = 0;
    final filters = _Filters((id) async {
      if (id == 'b') return const [_external];
      if (readsForA++ == 0) return lateFirst.future;
      return const [_builtIn];
    });
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider<EquipmentRepository>.value(value: _Equipment(const [firstEquipment, secondEquipment])),
        Provider<ObservationSiteRepository>.value(value: _Sites()),
        Provider<AstroFilterRepository>.value(value: filters),
        ChangeNotifierProvider<PhotoFirstRegistrationViewModel>.value(value: _Photos()),
      ],
      child: MaterialApp(theme: ThemeData(platform: TargetPlatform.windows),
          home: PcPhotoRegistrationScreen(initialSessions: [first, second])),
    ));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('equipment-first-a')));
    await tester.pump();
    await tester.tap(find.widgetWithText(MenuItemButton, '장비 B'));
    await tester.pump();
    lateFirst.complete(const [_builtIn]);
    await tester.pump();

    Future<void> choose(String product) async {
      final open = find.byKey(const Key('capture-filter-open'));
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CheckboxListTile), findsOneWidget);
      await tester.tap(find.widgetWithText(CheckboxListTile, product));
      await tester.pump();
      await tester.tap(find.text('적용'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await choose('외부 제품');
    await tester.tap(find.text('second.jpg').first);
    await tester.pump();
    await choose('내장 제품');
    await tester.tap(find.text('first.jpg').first);
    await tester.pump();
    expect(find.text('✓ 외부 제품 · Hα/OIII · 외부'), findsOneWidget);
    expect(first.captureFilters!.single.filterId, _external.filterId);
    expect(second.captureFilters!.single.filterId, _builtIn.filterId);
  });
}
