import 'dart:ui';

import 'package:astro_journal/core/constants/catalog_type.dart';
import 'package:astro_journal/core/constants/object_type.dart';
import 'package:astro_journal/data/models/sky_map_render_object.dart';
import 'package:astro_journal/features/sky_map/widgets/painters/catalog_object_painter.dart';
import 'package:astro_journal/features/sky_map/widgets/painters/sky_map_background_painter.dart';
import 'package:astro_journal/features/sky_map/widgets/painters/sky_map_composite_painter.dart';
import 'package:astro_journal/features/sky_map/widgets/sky_map_visual_style.dart';
import 'package:astro_journal/features/sky_map/widgets/sky_map_object_symbol.dart';
import 'package:astro_journal/services/sky_map_horizontal_projection_service.dart';
import 'package:flutter/material.dart' hide Image;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Sky Map V2 visual design', () {
    test('grid density follows the visible angular range', () {
      expect(SkyMapBackgroundPainter.gridIntervalFor(180), 30);
      expect(SkyMapBackgroundPainter.gridIntervalFor(90), 15);
      expect(SkyMapBackgroundPainter.gridIntervalFor(45), 10);
      expect(SkyMapBackgroundPainter.gridIntervalFor(20), 5);
    });

    test('cardinal direction labels are localized without moving azimuths', () {
      expect(SkyMapBackgroundPainter.cardinalLabels, const [
        (azimuth: 0.0, label: '북'),
        (azimuth: 90.0, label: '동'),
        (azimuth: 180.0, label: '남'),
        (azimuth: 270.0, label: '서'),
      ]);
      expect(SkyMapBackgroundPainter.cardinalFontSize, 17);
      expect(
        SkyMapBackgroundPainter.cardinalLabelColor,
        const Color(0xFFFFF8E7),
      );
      expect(SkyMapBackgroundPainter.cardinalBackgroundColor, isNull);
      expect(SkyMapBackgroundPainter.cardinalShadows, isEmpty);
    });

    test('object types retain distinct palette colors', () {
      final colors = SkyMapShapeKind.values
          .map(SkyMapVisualStyle.objectColor)
          .toSet();

      expect(colors, hasLength(SkyMapShapeKind.values.length));
      expect(
        SkyMapVisualStyle.objectColor(SkyMapShapeKind.galaxy),
        SkyMapVisualStyle.galaxy,
      );
      expect(
        SkyMapVisualStyle.objectColor(SkyMapShapeKind.nebula),
        SkyMapVisualStyle.nebula,
      );
      final background = SkyMapVisualStyle.background.computeLuminance();
      for (final color in colors) {
        expect(
          (color.computeLuminance() + .05) / (background + .05),
          greaterThan(5),
        );
      }
    });

    testWidgets('five deep-sky symbols remain different at a 9px render size', (
      tester,
    ) async {
      final kinds = [
        SkyMapObjectSymbolKind.galaxy,
        SkyMapObjectSymbolKind.nebula,
        SkyMapObjectSymbolKind.openCluster,
        SkyMapObjectSymbolKind.globularCluster,
        SkyMapObjectSymbolKind.planetaryNebula,
      ];
      final signatures = await tester.runAsync(() async {
        final shapes = <String>{};
        for (final kind in kinds) {
          final recorder = PictureRecorder();
          SkyMapObjectSymbolPainter.paint(
            Canvas(recorder),
            center: const Offset(8, 8),
            kind: kind,
            color: Colors.white,
            size: 9,
          );
          final picture = recorder.endRecording();
          final image = await picture.toImage(16, 16);
          final pixels = (await image.toByteData())!;
          final mask = List.generate(
            16 * 16,
            (i) => pixels.getUint8(i * 4 + 3) >= 128 ? '1' : '0',
          ).join();
          expect('1'.allMatches(mask).length, greaterThan(6));
          shapes.add(mask);
          image.dispose();
          picture.dispose();
        }
        return shapes;
      });
      expect(signatures, hasLength(5));
    });

    testWidgets('wide maps label bright codes and keep dense labels clear', (
      tester,
    ) async {
      const viewport = Size(400, 600);
      SkyMapRenderObject object(
        String id,
        CatalogType catalog,
        double mag,
        Offset pos,
      ) => SkyMapRenderObject(
        catalogId: id,
        name: id,
        objectType: ObjectType.galaxy,
        catalog: catalog,
        magnitude: mag,
        raDeg: 0,
        decDeg: 0,
        altitudeDeg: 45,
        screenX: pos.dx,
        screenY: pos.dy,
        renderWidth: 10,
        renderHeight: 8,
      );
      final bright = object(
        'M31',
        CatalogType.messier,
        3.4,
        const Offset(140, 200),
      );
      final faint = object(
        'NGC 4321',
        CatalogType.ngc,
        11,
        const Offset(300, 360),
      );
      final wide = CatalogObjectPainter(
        objects: [bright, faint],
        selectedId: null,
        showLabels: true,
        viewHeightDeg: 150,
      );
      expect(wide.debugLabelBounds(viewport).keys, ['M31']);

      final crowded = [
        for (var i = 0; i < 144; i++)
          object(
            'M$i',
            CatalogType.messier,
            5,
            Offset(130 + (i % 12) * 9.0, 110 + (i ~/ 12) * 9.0),
          ),
        faint,
      ];
      final map = CatalogObjectPainter(
        objects: crowded,
        selectedId: faint.catalogId,
        showLabels: true,
        viewHeightDeg: 120,
      );
      final labels = map.debugLabelBounds(viewport);
      expect(labels.keys.first, faint.catalogId);
      expect(labels.length, lessThanOrEqualTo(map.labelBudgetFor(viewport)));
      expect(
        map.labelBudgetFor(const Size(350, 520)),
        lessThan(map.labelBudgetFor(viewport)),
      );
      for (final label in labels.entries) {
        expect(
          crowded
              .map(CatalogObjectPainter.markerBounds)
              .any(label.value.overlaps),
          isFalse,
        );
        expect(
          labels.entries
              .where((other) => other.key != label.key)
              .any((other) => label.value.overlaps(other.value)),
          isFalse,
        );
      }
    });

    test('sun altitude selects the standard daylight and twilight phases', () {
      expect(SkyMapVisualStyle.lightPhaseFor(5), SkyMapLightPhase.day);
      expect(
        SkyMapVisualStyle.lightPhaseFor(-3),
        SkyMapLightPhase.civilTwilight,
      );
      expect(
        SkyMapVisualStyle.lightPhaseFor(-9),
        SkyMapLightPhase.nauticalTwilight,
      );
      expect(
        SkyMapVisualStyle.lightPhaseFor(-15),
        SkyMapLightPhase.astronomicalTwilight,
      );
      expect(SkyMapVisualStyle.lightPhaseFor(-19), SkyMapLightPhase.night);
    });

    test('sky colors interpolate continuously through twilight boundaries', () {
      for (final boundary in const [-18.0, -12.0, -6.0, 0.0]) {
        final before = SkyMapVisualStyle.skyColorFor(boundary - 0.001);
        final after = SkyMapVisualStyle.skyColorFor(boundary + 0.001);

        expect(_colorDistance(before, after), lessThan(0.002));
      }
      expect(SkyMapVisualStyle.skyColorFor(-18), SkyMapVisualStyle.background);
    });

    test('ground stays darker than the sky at night, twilight, and day', () {
      for (final altitude in const [-24.0, -15.0, -8.0, -2.0, 20.0]) {
        final sky = SkyMapVisualStyle.skyColorFor(altitude);
        final ground = SkyMapVisualStyle.groundColorFor(altitude);

        expect(ground.computeLuminance(), lessThan(sky.computeLuminance()));
      }
    });

    test('below-horizon objects fade without a discontinuity at zero', () {
      expect(SkyMapVisualStyle.visibilityForAltitude(-10), 0.30);
      expect(SkyMapVisualStyle.visibilityForAltitude(-3), 0.30);
      expect(SkyMapVisualStyle.visibilityForAltitude(2), 1);
      expect(
        SkyMapVisualStyle.visibilityForAltitude(-0.001),
        closeTo(SkyMapVisualStyle.visibilityForAltitude(0.001), 0.001),
      );
    });

    test('background painter handles mixed sky and ground views', () {
      for (final centerAltitude in const [90.0, 15.0, -20.0]) {
        final recorder = PictureRecorder();
        final canvas = Canvas(recorder);
        final painter = SkyMapBackgroundPainter(
          centerAltitudeDeg: centerAltitude,
          centerAzimuthDeg: 180,
          viewHeightDeg: centerAltitude == 90 ? 180 : 60,
          sunAltitudeDeg: -8,
          sunAzimuthDeg: 250,
        );

        expect(
          () => painter.paint(canvas, const Size(800, 600)),
          returnsNormally,
        );
        recorder.endRecording().dispose();
      }
    });

    test('day sky brightens from zenith toward the horizon', () {
      final zenith = SkyMapVisualStyle.atmosphericColorFor(
        altitudeDeg: 90,
        azimuthDeg: 180,
        sunAltitudeDeg: 30,
        sunAzimuthDeg: 180,
      );
      final horizon = SkyMapVisualStyle.atmosphericColorFor(
        altitudeDeg: 0,
        azimuthDeg: 180,
        sunAltitudeDeg: 30,
        sunAzimuthDeg: 180,
      );

      expect(
        horizon.computeLuminance(),
        greaterThan(zenith.computeLuminance()),
      );
    });

    test('twilight warmth is localized toward the sun', () {
      final towardSun = SkyMapVisualStyle.atmosphericColorFor(
        altitudeDeg: 2,
        azimuthDeg: 260,
        sunAltitudeDeg: -5,
        sunAzimuthDeg: 260,
      );
      final opposite = SkyMapVisualStyle.atmosphericColorFor(
        altitudeDeg: 2,
        azimuthDeg: 80,
        sunAltitudeDeg: -5,
        sunAzimuthDeg: 260,
      );

      expect(towardSun.r, greaterThan(opposite.r));
      expect(towardSun.b, lessThan(opposite.b));
    });

    test('ground darkens continuously below the horizon', () {
      Color ground(double altitude) =>
          SkyMapVisualStyle.atmosphericGroundColorFor(
            altitudeDeg: altitude,
            azimuthDeg: 220,
            sunAltitudeDeg: -8,
            sunAzimuthDeg: 220,
          );

      expect(
        ground(-60).computeLuminance(),
        lessThan(ground(-1).computeLuminance()),
      );
    });

    test('azimuth labels stay near a visible horizon intersection', () {
      const size = Size(800, 600);
      const painter = SkyMapBackgroundPainter(
        centerAltitudeDeg: 15,
        centerAzimuthDeg: 180,
        viewHeightDeg: 60,
        sunAltitudeDeg: -20,
        sunAzimuthDeg: 270,
      );
      final placement = painter.debugAzimuthLabelPlacement(180, size)!;
      final horizon = SkyMapHorizontalProjectionService.project(
        altitudeDeg: 0,
        azimuthDeg: 180,
        centerAltitudeDeg: 15,
        centerAzimuthDeg: 180,
        canvasSize: size,
        viewHeightDeg: 60,
      ).pixel;

      expect(placement.auxiliary, isFalse);
      expect((placement.position - horizon).distance, lessThan(25));
      expect(placement.altitudeDeg.abs(), lessThanOrEqualTo(2));
    });

    test('azimuth labels use the viewport edge when horizon is outside', () {
      const size = Size(800, 600);
      const painter = SkyMapBackgroundPainter(
        centerAltitudeDeg: 60,
        centerAzimuthDeg: 180,
        viewHeightDeg: 30,
        sunAltitudeDeg: -20,
        sunAzimuthDeg: 270,
      );
      final placement = painter.debugAzimuthLabelPlacement(180, size)!;

      expect(placement.auxiliary, isTrue);
      expect(placement.position.dx, inInclusiveRange(0, size.width));
      expect(placement.position.dy, inInclusiveRange(0, size.height));
      expect(
        [
          placement.position.dx,
          size.width - placement.position.dx,
          placement.position.dy,
          size.height - placement.position.dy,
        ].reduce((a, b) => a < b ? a : b),
        lessThanOrEqualTo(14),
      );
    });

    test('directional view hides cardinals when horizon is outside', () {
      const size = Size(800, 600);
      const painter = SkyMapBackgroundPainter(
        centerAltitudeDeg: 60,
        centerAzimuthDeg: 180,
        viewHeightDeg: 30,
        sunAltitudeDeg: -20,
        sunAzimuthDeg: 270,
      );

      expect(painter.debugCardinalLabelPlacements(size), isEmpty);
    });

    test('cardinal visibility remains stable across the azimuth wrap', () {
      const size = Size(800, 600);
      const beforeWrap = SkyMapBackgroundPainter(
        centerAltitudeDeg: 15,
        centerAzimuthDeg: 359,
        viewHeightDeg: 60,
        sunAltitudeDeg: -20,
        sunAzimuthDeg: 270,
      );
      const afterWrap = SkyMapBackgroundPainter(
        centerAltitudeDeg: 15,
        centerAzimuthDeg: 1,
        viewHeightDeg: 60,
        sunAltitudeDeg: -20,
        sunAzimuthDeg: 270,
      );

      final beforeLabels = beforeWrap.debugCardinalLabelPlacements(size);
      final afterLabels = afterWrap.debugCardinalLabelPlacements(size);

      expect(beforeLabels.where((item) => item.label == '북'), hasLength(1));
      expect(afterLabels.where((item) => item.label == '북'), hasLength(1));
      expect(beforeLabels.where((item) => item.label == '남'), isEmpty);
      expect(afterLabels.where((item) => item.label == '남'), isEmpty);
    });

    test('all-sky view keeps four distinct cardinal placements', () {
      const size = Size(800, 600);
      const painter = SkyMapBackgroundPainter(
        centerAltitudeDeg: 90,
        centerAzimuthDeg: 0,
        viewHeightDeg: 180,
        sunAltitudeDeg: -20,
        sunAzimuthDeg: 270,
      );
      final placements = painter.debugCardinalLabelPlacements(size);

      expect(placements, hasLength(4));
      for (var first = 0; first < placements.length; first++) {
        for (var second = first + 1; second < placements.length; second++) {
          expect(
            (placements[first].position - placements[second].position).distance,
            greaterThan(40),
          );
        }
      }
    });

    test('every frame contains at most one label for each cardinal', () {
      const size = Size(800, 600);
      for (final viewHeight in const [30.0, 60.0, 120.0, 180.0]) {
        for (var azimuth = 0.0; azimuth < 360; azimuth += 15) {
          final painter = SkyMapBackgroundPainter(
            centerAltitudeDeg: viewHeight == 180 ? 90 : 15,
            centerAzimuthDeg: azimuth,
            viewHeightDeg: viewHeight,
            sunAltitudeDeg: -20,
            sunAzimuthDeg: 270,
          );
          final labels = painter.debugCardinalLabelPlacements(size);

          expect(
            labels.map((item) => item.label).toSet(),
            hasLength(labels.length),
          );
          expect(labels.length, lessThanOrEqualTo(4));
        }
      }
    });

    test('each cardinal-centered horizon view shows its direction once', () {
      const size = Size(800, 600);
      for (final cardinal in SkyMapBackgroundPainter.cardinalLabels) {
        final painter = SkyMapBackgroundPainter(
          centerAltitudeDeg: 15,
          centerAzimuthDeg: cardinal.azimuth,
          viewHeightDeg: 60,
          sunAltitudeDeg: -20,
          sunAzimuthDeg: 270,
        );
        final labels = painter.debugCardinalLabelPlacements(size);

        expect(
          labels.where((item) => item.label == cardinal.label),
          hasLength(1),
        );
      }
    });

    test('composite painter invalidates old direction positions after pan', () {
      final oldPainter = _compositePainter(centerAzimuthDeg: 179);
      final movedPainter = _compositePainter(centerAzimuthDeg: 181);
      final zoomedPainter = _compositePainter(
        centerAzimuthDeg: 179,
        viewHeightDeg: 45,
      );

      expect(movedPainter.shouldRepaint(oldPainter), isTrue);
      expect(zoomedPainter.shouldRepaint(oldPainter), isTrue);
    });

    testWidgets(
      'reused CustomPaint frame matches a fresh frame after direction pan',
      (tester) async {
        const size = Size(320, 240);
        final reusedBoundary = GlobalKey();

        await tester.pumpWidget(
          _paintHost(
            boundaryKey: reusedBoundary,
            size: size,
            painter: _compositePainter(centerAzimuthDeg: 90),
          ),
        );
        await tester.pump();

        await tester.pumpWidget(
          _paintHost(
            boundaryKey: reusedBoundary,
            size: size,
            painter: _compositePainter(centerAzimuthDeg: 180),
          ),
        );
        await tester.pump();
        final reusedPixels = await tester.runAsync(
          () => _rawPixels(reusedBoundary),
        );

        final freshBoundary = GlobalKey();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          _paintHost(
            boundaryKey: freshBoundary,
            size: size,
            painter: _compositePainter(centerAzimuthDeg: 180),
          ),
        );
        await tester.pump();
        final freshPixels = await tester.runAsync(
          () => _rawPixels(freshBoundary),
        );

        expect(reusedPixels, isNotNull);
        expect(freshPixels, isNotNull);
        expect(reusedPixels!, orderedEquals(freshPixels!));
      },
    );

    test('altitude labels share the exact projected altitude-grid point', () {
      const size = Size(800, 600);
      const painter = SkyMapBackgroundPainter(
        centerAltitudeDeg: 35,
        centerAzimuthDeg: 172,
        viewHeightDeg: 60,
        sunAltitudeDeg: -20,
        sunAzimuthDeg: 270,
      );
      final label = painter.debugAltitudeLabelPosition(30, 15, size);
      final gridPoint = SkyMapHorizontalProjectionService.project(
        altitudeDeg: 30,
        azimuthDeg: 165,
        centerAltitudeDeg: 35,
        centerAzimuthDeg: 172,
        canvasSize: size,
        viewHeightDeg: 60,
      ).pixel;

      expect((label - gridPoint).distance, closeTo(0, 1e-9));
    });
  });
}

SkyMapCompositePainter _compositePainter({
  required double centerAzimuthDeg,
  double viewHeightDeg = 60,
}) => SkyMapCompositePainter(
  constellations: const [],
  stars: const [],
  objects: const [],
  selectedId: null,
  fovCorners: const [],
  showConstellations: true,
  showStars: true,
  showLabels: true,
  centerAltitudeDeg: 30,
  centerAzimuthDeg: centerAzimuthDeg,
  viewHeightDeg: viewHeightDeg,
  sunAltitudeDeg: -20,
  sunAzimuthDeg: 270,
);

Widget _paintHost({
  required GlobalKey boundaryKey,
  required Size size,
  required CustomPainter painter,
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(
    child: RepaintBoundary(
      key: boundaryKey,
      child: SizedBox.fromSize(
        size: size,
        child: CustomPaint(painter: painter),
      ),
    ),
  ),
);

Future<List<int>> _rawPixels(GlobalKey boundaryKey) async {
  final boundary =
      boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1);
  final bytes = await image.toByteData(format: ImageByteFormat.rawRgba);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

double _colorDistance(Color a, Color b) {
  final red = (a.r - b.r).abs();
  final green = (a.g - b.g).abs();
  final blue = (a.b - b.b).abs();
  return red + green + blue;
}
