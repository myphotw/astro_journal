import 'package:astro_journal/data/models/catalog_object.dart';
import 'package:astro_journal/data/models/exif_info.dart';
import 'package:astro_journal/data/models/observation_site.dart';
import 'package:astro_journal/data/models/shooting_record.dart';
import 'package:astro_journal/data/repositories/catalog_repository.dart';
import 'package:astro_journal/data/repositories/observation_site_repository.dart';
import 'package:astro_journal/data/repositories/shooting_record_repository.dart';
import 'package:astro_journal/features/gallery/view/gallery_detail_screen.dart';
import 'package:astro_journal/features/gallery/viewmodel/gallery_detail_view_model.dart';
import 'package:astro_journal/features/gallery/viewmodel/gallery_view_model.dart';
import 'package:astro_journal/services/catalog_search_service.dart';
import 'package:astro_journal/shared/widgets/photo_capture_location_text.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets(
    'saving an existing record retains incomplete coordinates and original address',
    (tester) async {
      final records = _records(1);
      records[0] = records[0].copyWith(
        location: '기존 기록 위치명',
        exif: const ExifInfo(
          filename: 'old.jpg',
          size: '',
          date: '',
          equipment: '',
          focal: '',
          fstop: '',
          exposure: '',
          iso: '',
          resolution: '',
          lat: 37.000000123,
          locationName: '기존 촬영지',
          address: '전라남도 구례군 산동면',
        ),
      );
      await _pumpGalleryDetail(
        tester,
        records,
        platform: TargetPlatform.android,
      );
      await tester.tap(
        find.byWidgetPredicate((widget) => widget is PopupMenuButton),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('기록 수정'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byType(PhotoCaptureLocationFields),
        240,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down &&
              widget.physics is AlwaysScrollableScrollPhysics,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('주소: 전라남도 구례군 산동면'), findsOneWidget);
      expect(find.textContaining('주소 검색'), findsNothing);
      await tester.tap(find.text('저장'));
      await tester.pumpAndSettle();
      expect(find.text('저장되었습니다.'), findsOneWidget);
      expect(records.single.exif?.address, '전라남도 구례군 산동면');
      expect(records.single.exif?.lat, 37.000000123);
      expect(records.single.exif?.lng, isNull);
      expect(records.single.exif?.locationName, '기존 촬영지');
      expect(records.single.location, '기존 기록 위치명');
    },
  );

  testWidgets(
    'switches a photo to a saved site without carrying its old address',
    (tester) async {
      final records = _records(1);
      final original = records.single.copyWith(
        location: '관측지 A',
        exif: const ExifInfo(
          filename: 'original.jpg',
          size: '',
          date: '',
          equipment: '',
          focal: '',
          fstop: '',
          exposure: '',
          iso: '',
          resolution: '',
          locationName: '관측지 A',
          address: '관측지 A 주소',
          lat: 35,
          lng: 127,
        ),
      );
      records[0] = original;
      final site = ObservationSite(
        id: 'B',
        name: '관측지 B',
        latitude: 36.125,
        longitude: 128.75,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      await _pumpGalleryDetail(
        tester,
        records,
        platform: TargetPlatform.android,
        sites: _SavedSites(site),
      );

      await tester.tap(
        find.byWidgetPredicate((widget) => widget is PopupMenuButton),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('기록 수정'));
      await tester.pumpAndSettle();
      final siteMenu = find.byKey(const Key('capture-site-menu'));
      await tester.scrollUntilVisible(
        siteMenu,
        240,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down &&
              widget.physics is AlwaysScrollableScrollPhysics,
        ),
      );
      await tester.tap(siteMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('capture-site-B')));
      await tester.pumpAndSettle();
      expect(find.text('주소: 관측지 A 주소'), findsNothing);

      await tester.enterText(
        find.widgetWithText(TextField, '관측지명'),
        '직접 지정한 이름',
      );
      await tester.tap(find.text('저장'));
      await tester.pumpAndSettle();
      expect(find.text('저장되었습니다.'), findsOneWidget);

      final saved = ShootingRecord.fromMap(records.single.toMap());
      expect(saved.location, '직접 지정한 이름');
      expect(saved.exif?.locationName, '직접 지정한 이름');
      expect(saved.exif?.address, isNull);
      expect(saved.exif?.addressIsCanonical, isTrue);
      expect(saved.exif?.lat, 36.125);
      expect(saved.exif?.lng, 128.75);
      expect(saved.exif?.filename, 'original.jpg');
      expect(original.exif?.address, '관측지 A 주소');
      expect(site.name, '관측지 B');
    },
  );

  testWidgets('one photo hides desktop navigation and the filmstrip', (
    tester,
  ) async {
    final records = _records(1);

    await _pumpGalleryDetail(tester, records, platform: TargetPlatform.windows);

    expect(find.byKey(const Key('gallery-filmstrip')), findsNothing);
    expect(find.byKey(const Key('gallery-previous-photo')), findsNothing);
    expect(find.byKey(const Key('gallery-next-photo')), findsNothing);
    expect(find.text('1 / 1'), findsNothing);
  });

  testWidgets('desktop arrows and keyboard share the selected photo state', (
    tester,
  ) async {
    final records = _records(3);
    final detail = await _pumpGalleryDetail(
      tester,
      records,
      platform: TargetPlatform.windows,
    );

    expect(find.text('1 / 3'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('gallery-thumbnail-selected-0')),
      findsOneWidget,
    );
    expect(find.byTooltip('이전 사진'), findsOneWidget);
    expect(find.byTooltip('다음 사진'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.descendant(
              of: find.byKey(const Key('gallery-previous-photo')),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(detail.currentIndex, 1);
    expect(find.text('2 / 3'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('gallery-thumbnail-selected-1')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('다음 사진'));
    await tester.pumpAndSettle();
    expect(detail.currentIndex, 2);
    expect(find.text('3 / 3'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.descendant(
              of: find.byKey(const Key('gallery-next-photo')),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(detail.currentIndex, 2);

    await tester.tap(find.byTooltip('이전 사진'));
    await tester.pumpAndSettle();
    expect(detail.currentIndex, 1);
  });

  testWidgets('desktop hover stays visible over thumbnails and hides on exit', (
    tester,
  ) async {
    final records = _records(3);
    final detail = await _pumpGalleryDetail(
      tester,
      records,
      platform: TargetPlatform.windows,
    );

    expect(_filmstripIgnoring(tester), isTrue);
    final mouse = await _hoverFilmstrip(tester);
    expect(_filmstripIgnoring(tester), isFalse);

    await mouse.moveTo(
      tester.getCenter(
        find.byKey(const ValueKey('gallery-thumbnail-selected-0')),
      ),
    );
    await tester.pumpAndSettle();
    expect(_filmstripIgnoring(tester), isFalse);

    await tester.tap(find.byKey(const ValueKey('gallery-thumbnail-2')));
    await tester.pumpAndSettle();

    expect(detail.currentIndex, 2);
    expect(find.text('M3'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('gallery-thumbnail-selected-2')),
      findsOneWidget,
    );

    await mouse.moveTo(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(_filmstripIgnoring(tester), isTrue);
    await mouse.removePointer();
  });

  testWidgets('mobile photo tap toggles the filmstrip without changing index', (
    tester,
  ) async {
    final records = _records(2);
    final detail = await _pumpGalleryDetail(
      tester,
      records,
      platform: TargetPlatform.android,
    );
    final photo = find.byKey(
      const ValueKey<String>('gallery-photo-interactive-/missing-photo-1.jpg'),
    );

    expect(_filmstripIgnoring(tester), isTrue);
    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(_filmstripIgnoring(tester), isFalse);
    expect(detail.currentIndex, 0);

    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(_filmstripIgnoring(tester), isTrue);
    expect(detail.currentIndex, 0);

    final controller = tester
        .widget<InteractiveViewer>(photo)
        .transformationController!;
    controller.value = controller.value.clone()
      ..setIdentity()
      ..setEntry(0, 0, 2)
      ..setEntry(1, 1, 2);
    await tester.pump();
    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(_filmstripIgnoring(tester), isTrue);
  });

  testWidgets('filmstrip scrolls horizontally on a narrow mobile layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final records = _records(10);

    await _pumpGalleryDetail(tester, records, platform: TargetPlatform.android);
    final photo = find.byKey(
      const ValueKey<String>('gallery-photo-interactive-/missing-photo-1.jpg'),
    );
    await tester.tap(photo);
    await tester.pumpAndSettle();

    final list = find.byKey(const Key('gallery-filmstrip-list'));
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);

    await tester.drag(list, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      greaterThan(0),
    );
  });

  testWidgets('selected thumbnail automatically stays visible', (tester) async {
    tester.view.physicalSize = const Size(520, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final records = _records(10);

    await _pumpGalleryDetail(tester, records, platform: TargetPlatform.windows);
    final mouse = await _hoverFilmstrip(tester);

    for (var index = 1; index < records.length; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }

    final selected = find.byKey(const ValueKey('gallery-thumbnail-selected-9'));
    final list = find.byKey(const Key('gallery-filmstrip-list'));
    expect(selected, findsOneWidget);
    final listRect = tester.getRect(list);
    final selectedRect = tester.getRect(selected);
    expect(selectedRect.left, greaterThanOrEqualTo(listRect.left));
    expect(selectedRect.right, lessThanOrEqualTo(listRect.right));
    await mouse.removePointer();
  });

  testWidgets(
    'mobile swipe remains active and updates photo-specific details',
    (tester) async {
      final records = _records(2);
      final detail = await _pumpGalleryDetail(
        tester,
        records,
        platform: TargetPlatform.android,
      );

      expect(find.byKey(const Key('gallery-next-photo')), findsNothing);
      await tester.drag(
        find.byKey(const Key('gallery-detail-page-view')),
        const Offset(-500, 0),
      );
      await tester.pumpAndSettle();

      expect(detail.currentIndex, 1);
      expect(find.text('M2'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.byIcon(Icons.star), findsOneWidget);

      await tester.tap(find.text('상세정보'));
      await tester.pumpAndSettle();
      expect(find.text('memo-2'), findsOneWidget);
    },
  );

  testWidgets('swipe continues across target boundaries in both directions', (
    tester,
  ) async {
    final source = _records(4);
    final records = [
      source[0],
      source[1].copyWith(celestialObjectId: 'M1'),
      source[2].copyWith(celestialObjectId: 'M2'),
      source[3].copyWith(celestialObjectId: 'M3'),
    ];
    final detail = await _pumpGalleryDetail(
      tester,
      records,
      platform: TargetPlatform.android,
    );
    final pageView = find.byKey(const Key('gallery-detail-page-view'));

    await tester.drag(pageView, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(detail.currentRecord.id, 'record-2');
    expect(find.text('M1'), findsOneWidget);
    expect(find.text('2 / 4'), findsOneWidget);

    await tester.drag(pageView, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(detail.currentRecord.id, 'record-3');
    expect(find.text('M2'), findsOneWidget);
    expect(find.text('3 / 4'), findsOneWidget);

    await tester.drag(pageView, const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(detail.currentRecord.id, 'record-2');
    expect(find.text('M1'), findsOneWidget);

    await tester.drag(pageView, const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.drag(pageView, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(detail.currentRecord.id, 'record-4');
    expect(find.text('M3'), findsOneWidget);
    expect(find.text('4 / 4'), findsOneWidget);

    await tester.drag(pageView, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(detail.currentRecord.id, 'record-4');
  });

  test('removing the selected photo keeps a valid neighboring index', () {
    final records = _records(3);
    final detail = GalleryDetailViewModel(records: records, initialIndex: 2);

    expect(detail.removeRecord(records[2].id), 2);
    expect(detail.currentIndex, 1);
    expect(detail.currentRecord.id, records[1].id);

    expect(detail.removeRecord(records[1].id), 1);
    expect(detail.currentIndex, 0);
    expect(detail.currentRecord.id, records[0].id);
  });
}

bool _filmstripIgnoring(WidgetTester tester) => tester
    .widget<IgnorePointer>(
      find.byKey(const Key('gallery-filmstrip-visibility')),
    )
    .ignoring;

Future<TestGesture> _hoverFilmstrip(WidgetTester tester) async {
  final region = find.byKey(const Key('gallery-filmstrip-hover-region'));
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(10, 10));
  await mouse.moveTo(tester.getCenter(region));
  await tester.pumpAndSettle();
  return mouse;
}

Future<GalleryDetailViewModel> _pumpGalleryDetail(
  WidgetTester tester,
  List<ShootingRecord> records, {
  required TargetPlatform platform,
  ObservationSiteRepository? sites,
}) async {
  final detail = GalleryDetailViewModel(records: records, initialIndex: 0);
  final gallery = GalleryViewModel(
    _RecordRepository(records),
    _CatalogRepository(),
    CatalogSearchService(),
  );
  await gallery.load();

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<GalleryViewModel>.value(value: gallery),
        ChangeNotifierProvider<GalleryDetailViewModel>.value(value: detail),
        if (sites != null)
          Provider<ObservationSiteRepository>.value(value: sites),
      ],
      child: MaterialApp(
        theme: ThemeData(platform: platform),
        home: const GalleryDetailScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return detail;
}

List<ShootingRecord> _records(int count) => List.generate(
  count,
  (index) => ShootingRecord(
    id: 'record-${index + 1}',
    celestialObjectId: 'M${index + 1}',
    capturedAt: DateTime.utc(2026, 10, index + 1),
    createdAt: DateTime.utc(2026, 10, index + 1),
    photoUri: '/missing-photo-${index + 1}.jpg',
    thumbnailUrl: '/missing-thumbnail-${index + 1}.jpg',
    memo: 'memo-${index + 1}',
    isFavorite: index.isOdd,
  ),
);

class _RecordRepository extends Fake implements ShootingRecordRepository {
  _RecordRepository(this.records);

  final List<ShootingRecord> records;

  @override
  Future<List<ShootingRecord>> getAll() async => records;

  @override
  Future<void> update(ShootingRecord record) async {
    final index = records.indexWhere((item) => item.id == record.id);
    records[index] = record;
  }

  @override
  Future<ShootingRecord?> getById(String id) async {
    for (final record in records) {
      if (record.id == id) return record;
    }
    return null;
  }
}

class _CatalogRepository extends Fake implements CatalogRepository {
  @override
  Future<List<CatalogObject>> getAll({bool listOnly = false}) async => const [];
}

class _SavedSites extends Fake implements ObservationSiteRepository {
  _SavedSites(this.site);

  final ObservationSite site;

  @override
  Future<List<ObservationSite>> list({bool includeDeleted = false}) async => [
    site,
  ];
}
