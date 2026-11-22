import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/constants/catalog_type.dart';
import '../../../../data/models/sky_map_render_object.dart';
import '../sky_map_object_symbol.dart';
import '../sky_map_visual_style.dart';

/// Layer 4: Catalog 천체 — 각크기 범위(원/타원) + 종류별 심볼.
class CatalogObjectPainter extends CustomPainter {
  CatalogObjectPainter({
    required this.objects,
    required this.selectedId,
    required this.showLabels,
    required this.viewHeightDeg,
    this.occupiedLabels,
  });

  final List<SkyMapRenderObject> objects;
  final String? selectedId;
  final bool showLabels;
  final double viewHeightDeg;
  final List<Rect>? occupiedLabels;

  @visibleForTesting
  static Color labelColorFor(SkyMapRenderObject object, bool selected) {
    final color = SkyMapVisualStyle.objectColor(object.shapeKind);
    return selected ? color : color.withValues(alpha: 0.92);
  }

  static double _symbolSize(SkyMapRenderObject object) =>
      (math.max(object.renderWidth, object.renderHeight) * 0.45).clamp(
        9.0,
        13.0,
      );

  static Rect markerBounds(SkyMapRenderObject object) => Rect.fromCircle(
    center: Offset(object.screenX, object.screenY),
    radius: _symbolSize(object) * (object.captured ? 0.78 : 0.65) + 1,
  );

  @override
  void paint(Canvas canvas, Size size) {
    for (final object in objects) {
      final selected = object.catalogId == selectedId;
      final color = SkyMapVisualStyle.objectColor(object.shapeKind);
      final center = Offset(object.screenX, object.screenY);
      final visibility = SkyMapVisualStyle.visibilityForAltitude(
        object.altitudeDeg,
      );
      if (selected) {
        canvas.drawCircle(
          center,
          math.max(object.renderWidth, object.renderHeight) / 2 + 10,
          Paint()
            ..color = SkyMapVisualStyle.coordinateLabel.withValues(
              alpha: 0.15 * visibility,
            ),
        );
      }
      _drawExtent(canvas, object, color, selected, visibility);
      final symbolSize = _symbolSize(object);
      SkyMapObjectSymbolPainter.paint(
        canvas,
        center: center,
        kind: SkyMapObjectSymbolPainter.kindFor(object.shapeKind),
        color: color,
        size: symbolSize,
        selected: selected,
        opacity: visibility,
      );
      if (object.captured) {
        _drawCapturedMarker(canvas, center, symbolSize, visibility);
      }
    }

    for (final label in _layoutLabels(size)) {
      if (label.selected) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(label.bounds, const Radius.circular(4)),
          Paint()..color = const Color(0xB3050912),
        );
      }
      label.painter.paint(canvas, label.anchor);
      occupiedLabels?.add(label.bounds);
      label.painter.dispose();
    }
  }

  @visibleForTesting
  Map<String, Rect> debugLabelBounds(Size size) {
    final bounds = <String, Rect>{};
    for (final label in _layoutLabels(size)) {
      bounds[label.id] = label.bounds;
      label.painter.dispose();
    }
    return bounds;
  }

  @visibleForTesting
  int labelBudgetFor(Size size) {
    final areaPerLabel = viewHeightDeg > 100
        ? 11700
        : viewHeightDeg > 50
        ? 7900
        : 4000;
    return (size.width * size.height / areaPerLabel).floor().clamp(4, 80);
  }

  Iterable<
    ({
      String id,
      bool selected,
      Rect bounds,
      Offset anchor,
      TextPainter painter,
    })
  >
  _layoutLabels(Size size) sync* {
    final candidates =
        [
          for (final object in objects)
            if (object.catalogId == selectedId ||
                (showLabels && _eligible(object)))
              (object: object, score: _labelPriority(object)),
        ]..sort((a, b) {
          final cmp = b.score.compareTo(a.score);
          return cmp != 0
              ? cmp
              : a.object.catalogId.compareTo(b.object.catalogId);
        });
    if (candidates.isEmpty) return;

    // A small grid bounds the marker overlap work in crowded, wide views.
    const cellSize = 32;
    final cells = <(int, int), List<Rect>>{};
    Iterable<(int, int)> cellsFor(Rect bounds) sync* {
      for (
        var x = (bounds.left / cellSize).floor();
        x <= (bounds.right / cellSize).floor();
        x++
      ) {
        for (
          var y = (bounds.top / cellSize).floor();
          y <= (bounds.bottom / cellSize).floor();
          y++
        ) {
          yield (x, y);
        }
      }
    }

    for (final object in objects) {
      final marker = markerBounds(object);
      for (final cell in cellsFor(marker)) {
        (cells[cell] ??= []).add(marker);
      }
    }
    final viewport = Offset.zero & size;
    final used = <Rect>[...?occupiedLabels];
    final budget = labelBudgetFor(size);
    var count = 0;
    for (final candidate in candidates.take(budget * 4)) {
      if (count >= budget) break;
      final object = candidate.object;
      final selected = object.catalogId == selectedId;
      final center = Offset(object.screenX, object.screenY);
      final visibility = SkyMapVisualStyle.visibilityForAltitude(
        object.altitudeDeg,
      );
      final painter = TextPainter(
        text: TextSpan(
          text: object.displayName,
          style: TextStyle(
            color: labelColorFor(
              object,
              selected,
            ).withValues(alpha: visibility),
            fontSize: selected ? 12 : 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            shadows: const [Shadow(color: Color(0xE6000000), blurRadius: 3)],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final markerRadius = markerBounds(object).width / 2;
      final dx =
          math.max(markerRadius, math.min(24, object.renderWidth / 2)) + 4;
      final dy =
          math.max(markerRadius, math.min(24, object.renderHeight / 2)) + 4;
      final anchors = [
        Offset(center.dx - painter.width / 2, center.dy - dy - painter.height),
        Offset(center.dx + dx, center.dy - painter.height / 2),
        Offset(center.dx - painter.width / 2, center.dy + dy),
        Offset(center.dx - dx - painter.width, center.dy - painter.height / 2),
      ];
      var placed = false;
      for (final anchor in anchors) {
        final bounds = (anchor & painter.size).inflate(2);
        if (!viewport.contains(bounds.topLeft) ||
            !viewport.contains(bounds.bottomRight)) {
          continue;
        }
        if (used.any(bounds.overlaps)) continue;
        if (cellsFor(
          bounds,
        ).any((cell) => cells[cell]?.any(bounds.overlaps) ?? false)) {
          continue;
        }
        used.add(bounds);
        count++;
        placed = true;
        yield (
          id: object.catalogId,
          selected: selected,
          bounds: bounds,
          anchor: anchor,
          painter: painter,
        );
        break;
      }
      if (!placed) painter.dispose();
    }
  }

  bool _eligible(SkyMapRenderObject object) {
    if (object.catalog == CatalogType.solar) return true;
    final magnitude = object.magnitude ?? 99;
    final messier = object.catalog == CatalogType.messier;
    final extent = math.max(object.renderWidth, object.renderHeight);
    if (viewHeightDeg <= 32) return messier || extent >= 15 || magnitude <= 11;
    if (viewHeightDeg <= 72) return messier || extent >= 19 || magnitude <= 9;
    if (viewHeightDeg <= 115) {
      return (messier && magnitude <= 9.5) || extent >= 24 || magnitude <= 6;
    }
    return (messier && magnitude <= 8) || extent >= 30 || magnitude <= 5;
  }

  double _labelPriority(SkyMapRenderObject object) {
    if (object.catalogId == selectedId) return double.infinity;
    final brightness = (13 - (object.magnitude ?? 13)).clamp(0.0, 13.0);
    return brightness * 2 +
        (object.catalog == CatalogType.solar ? 25 : 0) +
        (object.catalog == CatalogType.messier ? 12 : 0) +
        (object.altitudeDeg >= 0 ? 9 : 0) +
        math.min(12, object.renderWidth / 3);
  }

  void _drawCapturedMarker(
    Canvas canvas,
    Offset center,
    double symbolSize,
    double visibility,
  ) {
    final radius = symbolSize * 0.72;
    final paint = Paint()
      ..color = SkyMapVisualStyle.coordinateLabel.withValues(
        alpha: 0.78 * visibility,
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi * 0.9,
      math.pi * 1.55,
      false,
      paint,
    );
  }

  void _drawExtent(
    Canvas canvas,
    SkyMapRenderObject obj,
    Color color,
    bool selected,
    double visibility,
  ) {
    final center = Offset(obj.screenX, obj.screenY);
    final stroke = Paint()
      ..color = color.withValues(alpha: (selected ? 0.85 : 0.62) * visibility)
      ..style = PaintingStyle.stroke
      ..strokeWidth = selected ? 1.6 : 1.25;
    final fill = Paint()
      ..color = color.withValues(alpha: (selected ? 0.18 : 0.10) * visibility);

    if (obj.shapeKind == SkyMapShapeKind.galaxy) {
      final rect = Rect.fromCenter(
        center: center,
        width: obj.renderWidth,
        height: obj.renderHeight,
      );
      canvas.save();
      canvas.translate(center.dx, center.dy);
      final pa = (obj.positionAngleDeg ?? 0) * math.pi / 180;
      canvas.rotate(pa);
      canvas.translate(-center.dx, -center.dy);
      canvas.drawOval(rect, fill);
      canvas.drawOval(rect, stroke);
      canvas.restore();
      return;
    }

    final radius = math.max(obj.renderWidth, obj.renderHeight) / 2;
    canvas.drawCircle(center, radius, fill);
    canvas.drawCircle(center, radius, stroke);
  }

  @override
  bool shouldRepaint(covariant CatalogObjectPainter oldDelegate) {
    return oldDelegate.objects != objects ||
        oldDelegate.selectedId != selectedId ||
        oldDelegate.showLabels != showLabels ||
        oldDelegate.viewHeightDeg != viewHeightDeg;
  }
}
