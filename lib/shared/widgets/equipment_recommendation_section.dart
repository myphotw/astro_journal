import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../data/models/equipment_recommendation.dart';
import '../../data/models/fov_box.dart';

/// 천체 상세·추천 상세 공용 장비 추천 섹션.
class EquipmentRecommendationSection extends StatelessWidget {
  const EquipmentRecommendationSection({
    super.key,
    required this.recommendation,
    this.isToday = false,
    this.onManageTap,
  });

  final ObjectEquipmentRecommendation recommendation;
  final bool isToday;
  final VoidCallback? onManageTap;

  @override
  Widget build(BuildContext context) {
    if (!recommendation.hasRegisteredEquipment &&
        !recommendation.showImaging &&
        !recommendation.showVisual) {
      return _EmptyCard(onManageTap: onManageTap);
    }

    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isToday ? '오늘 추천 장비' : '추천 장비',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            if (recommendation.showImaging) ...[
              _SectionHeader(icon: '📷', label: isToday ? '오늘 추천' : '촬영'),
              const SizedBox(height: 6),
              if (recommendation.imaging.isNotEmpty)
                ...recommendation.imaging.map(
                  (item) => _buildImagingRow(context, item),
                )
              else
                Text(
                  _availabilityMessage(
                    recommendation.imagingAvailability,
                    visual: false,
                  ),
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
            ],
            if (recommendation.showImaging && recommendation.showVisual)
              const SizedBox(height: 12),
            if (recommendation.showVisual) ...[
              const _SectionHeader(icon: '👁', label: '안시'),
              const SizedBox(height: 6),
              if (recommendation.visual.isNotEmpty)
                _buildVisualSection(recommendation.visual)
              else
                Text(
                  _availabilityMessage(
                    recommendation.visualAvailability,
                    visual: true,
                  ),
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  String _availabilityMessage(
    EquipmentRecommendationAvailability availability, {
    required bool visual,
  }) {
    return switch (availability) {
      EquipmentRecommendationAvailability.notRegistered =>
        visual ? '등록된 안시 장비가 없습니다.' : '등록된 촬영 장비가 없습니다.',
      EquipmentRecommendationAvailability.insufficientData =>
        visual ? '등록된 안시 장비의 광학 정보가 부족합니다.' : '등록된 촬영 장비의 촬영 정보가 부족합니다.',
      EquipmentRecommendationAvailability.noSuitableMatch ||
      EquipmentRecommendationAvailability.available =>
        visual ? '이 대상에 적합한 안시 장비를 찾지 못했습니다.' : '이 대상에 적합한 촬영 장비를 찾지 못했습니다.',
    };
  }

  Widget _buildImagingRow(
    BuildContext context,
    ImagingEquipmentRecommendation item,
  ) {
    final medal = switch (item.rank) {
      1 => '🥇 ',
      2 => '🥈 ',
      3 => '🥉 ',
      _ => '',
    };
    final description = item.screenFillNote;
    final statusColor =
        item.framingRecommendation == FramingRecommendation.good ||
            item.framingRecommendation == FramingRecommendation.optimal
        ? Colors.lightGreenAccent
        : Colors.orangeAccent;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        key: ValueKey('equipment-imaging-summary-${item.equipment.id}'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          border: Border.all(
            color: AppColors.textSecondary.withValues(alpha: 0.18),
          ),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 110),
                  child: Text(
                    '$medal${item.equipment.name}',
                    key: ValueKey(
                      'equipment-imaging-name-${item.equipment.id}',
                    ),
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              key: ValueKey('equipment-imaging-details-${item.equipment.id}'),
              spacing: 18,
              runSpacing: 5,
              children: [
                _ImagingMetric(
                  key: ValueKey('equipment-imaging-fill-${item.equipment.id}'),
                  label: '화면 점유율',
                  value: '${item.screenFillPercent}%',
                  valueColor: AppColors.messier,
                ),
                _ImagingMetric(
                  key: ValueKey(
                    'equipment-imaging-framing-${item.equipment.id}',
                  ),
                  label: '프레이밍',
                  value: item.framingRecommendation.labelKo,
                  valueColor: AppColors.messier,
                ),
                _ImagingMetric(
                  key: ValueKey(
                    'equipment-imaging-status-${item.equipment.id}',
                  ),
                  label: '촬영 상태',
                  value: item.reason,
                  valueColor: statusColor,
                ),
              ],
            ),
            if (description != null && description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                description,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  height: 1.3,
                ),
              ),
            ],
            const SizedBox(height: 10),
            const Divider(height: 1, color: Color(0x26FFFFFF)),
            const SizedBox(height: 8),
            const Text(
              '촬영 설정',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            if (item.captureSettings.isEmpty)
              Text(
                '장비 등록 화면에서 촬영 설정을 추가하면 모드별 지원 범위를 확인할 수 있습니다.',
                key: ValueKey(
                  'equipment-capture-settings-empty-${item.equipment.id}',
                ),
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  height: 1.35,
                ),
              )
            else
              _CaptureSettingsGrid(
                equipmentId: item.equipment.id,
                items: item.captureSettings,
                alignFields: !isToday,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildVisualSection(List<VisualEquipmentRecommendation> items) {
    final displayItems = isToday
        ? items.where((item) => item.isFeasibleToday).toList()
        : items;

    if (isToday && displayItems.isEmpty) {
      final reason = items.isNotEmpty
          ? items.first.reason
          : '오늘은 안시 관측이 어렵습니다.';
      return Text(
        '안시 비추천 · $reason',
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 13,
          height: 1.4,
        ),
      );
    }

    if (displayItems.length == 1 &&
        !displayItems.first.isRecommended &&
        displayItems.first.eyepiece == null) {
      return Text(
        '비추천 · ${displayItems.first.reason}',
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 13,
          height: 1.4,
        ),
      );
    }

    final byEquipment = <String, List<VisualEquipmentRecommendation>>{};
    for (final item in displayItems) {
      byEquipment.putIfAbsent(item.equipment.id, () => []).add(item);
    }

    final blocks = <Widget>[];
    for (final entry in byEquipment.entries) {
      final combos = entry.value.where((item) => item.eyepiece != null).toList()
        ..sort(
          (a, b) =>
              b.eyepiece!.focalLengthMm.compareTo(a.eyepiece!.focalLengthMm),
        );

      if (combos.isEmpty) {
        final fallback = entry.value.first;
        blocks.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fallback.equipment.name,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (fallback.recommendedEyepieceFocalLabel.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '권장 아이피스 ${fallback.recommendedEyepieceFocalLabel}',
                    key: ValueKey(
                      'equipment-visual-ideal-eyepiece-${fallback.equipment.id}',
                    ),
                    style: const TextStyle(
                      color: AppColors.messier,
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  fallback.reason,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      blocks.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _VisualEyepieceTable(
            telescopeName: combos.first.equipment.name,
            items: combos,
            isToday: isToday,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: blocks,
    );
  }
}

class _ImagingMetric extends StatelessWidget {
  const _ImagingMetric({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
  });

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 88),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            color: valueColor ?? AppColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class _CaptureSettingsGrid extends StatelessWidget {
  const _CaptureSettingsGrid({
    required this.equipmentId,
    required this.items,
    required this.alignFields,
  });

  final String equipmentId;
  final List<CaptureModeRecommendation> items;
  final bool alignFields;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 8.0;
        final scale = alignFields
            ? MediaQuery.textScalerOf(context).scale(11) / 11
            : 1.0;
        final paired = constraints.maxWidth >= 560 * scale && items.length > 1;
        final itemWidth = paired
            ? (constraints.maxWidth - spacing) / 2
            : constraints.maxWidth;
        final labelWidth = alignFields
            ? ((itemWidth - 18) * 0.36).clamp(0.0, 88.0)
            : 88.0;
        final panels = [
          for (final item in items)
            _CaptureModeCard(
              key: ValueKey(
                'equipment-capture-mode-$equipmentId-${item.modeId}',
              ),
              item: item,
              labelWidth: labelWidth,
              alignFields: alignFields,
            ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '노출값은 장비 지원 범위 안의 시험 시작값이며 제조사 최적값이 아닙니다.',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 10,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 7),
            Wrap(
              key: ValueKey('equipment-capture-settings-$equipmentId'),
              spacing: spacing,
              runSpacing: spacing,
              children: [
                if (alignFields && paired)
                  for (var i = 0; i < panels.length; i += 2)
                    if (i + 1 < panels.length)
                      _CaptureModePair(
                        left: panels[i],
                        right: panels[i + 1],
                        spacing: spacing,
                      )
                    else
                      SizedBox(width: itemWidth, child: panels[i])
                else
                  for (final panel in panels)
                    SizedBox(width: itemWidth, child: panel),
              ],
            ),
          ],
        );
      },
    );
  }
}

BoxDecoration _modeDecoration() => BoxDecoration(
  color: AppColors.background.withValues(alpha: 0.45),
  border: Border.all(color: AppColors.textSecondary.withValues(alpha: 0.16)),
  borderRadius: BorderRadius.circular(8),
);

enum _CaptureField {
  standard,
  highlights,
  faint,
  environment,
  gain,
  filter,
  combination,
  caution,
}

typedef _CaptureSlot = ({_CaptureField field, int index});

/// One table row per matching field, so wrapping either mode grows both cells.
class _CaptureModePair extends StatelessWidget {
  const _CaptureModePair({
    required this.left,
    required this.right,
    required this.spacing,
  });
  final _CaptureModeCard left;
  final _CaptureModeCard right;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final leftRows = left.rows;
    final rightRows = right.rows;
    final fields = {...leftRows.keys, ...rightRows.keys}.toList()
      ..sort(
        (a, b) => a.field.index == b.field.index
            ? a.index.compareTo(b.index)
            : a.field.index.compareTo(b.field.index),
      );
    Widget padded(Widget? child) => child == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: child,
          );
    return Stack(
      children: [
        Positioned.fill(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: DecoratedBox(decoration: _modeDecoration())),
              SizedBox(width: spacing),
              Expanded(child: DecoratedBox(decoration: _modeDecoration())),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Table(
            columnWidths: {
              0: const FlexColumnWidth(),
              1: FixedColumnWidth(spacing),
              2: const FlexColumnWidth(),
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.top,
            children: [
              TableRow(
                children: [
                  KeyedSubtree(key: left.key, child: padded(left.header)),
                  const SizedBox.shrink(),
                  KeyedSubtree(key: right.key, child: padded(right.header)),
                ],
              ),
              for (final field in fields)
                TableRow(
                  children: [
                    padded(leftRows[field]),
                    const SizedBox.shrink(),
                    padded(rightRows[field]),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CaptureModeCard extends StatelessWidget {
  const _CaptureModeCard({
    super.key,
    required this.item,
    required this.labelWidth,
    required this.alignFields,
  });

  final CaptureModeRecommendation item;
  final double labelWidth;
  final bool alignFields;

  Widget get header => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Row(
      children: [
        Text(
          item.label,
          style: const TextStyle(
            color: AppColors.messier,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (item.usesSensorDerotation) ...[
          const SizedBox(width: 6),
          const Flexible(
            child: Text(
              '센서 회전 보정',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: AppColors.textSecondary, fontSize: 10),
            ),
          ),
        ],
      ],
    ),
  );

  Map<_CaptureSlot, Widget> get rows {
    final exposures = item.exposureRecommendations.isNotEmpty
        ? item.exposureRecommendations
        : [
            CaptureExposureRecommendation(
              purpose: CaptureExposurePurpose.standard,
              exposureSeconds: item.recommendedExposureSeconds,
              confidence: item.exposureConfidence,
              policyId: item.exposurePolicyId,
              reason: item.exposureReason,
              guidance: item.recommendedExposureSeconds == null
                  ? item.exposureSupportLabel
                  : null,
              inputs: item.exposureInputs,
            ),
          ];
    final gain = item.recommendedGain == null
        ? item.gainSupportLabel
        : _formatNumber(item.recommendedGain!);
    final filter = item.recommendedFilters.isNotEmpty
        ? item.recommendedFilters.join(', ')
        : item.supportedFilters.isNotEmpty
        ? '지원: ${item.supportedFilters.join(', ')}'
        : null;
    final rows = <_CaptureSlot, Widget>{};
    final occurrence = <_CaptureField, int>{};
    for (final exposure in exposures) {
      final field = switch (exposure.purpose) {
        CaptureExposurePurpose.standard => _CaptureField.standard,
        CaptureExposurePurpose.highlightProtection => _CaptureField.highlights,
        CaptureExposurePurpose.faintStructure => _CaptureField.faint,
      };
      final index = occurrence.update(field, (n) => n + 1, ifAbsent: () => 0);
      rows[(field: field, index: index)] = _CaptureSettingDetail(
        labelWidth: labelWidth,
        alignFields: alignFields,
        label: exposure.purpose.label,
        value: exposure.exposureSeconds == null
            ? exposure.guidance ?? item.exposureSupportLabel
            : '${_formatNumber(exposure.exposureSeconds!)}초',
        confidence: exposure.confidence,
        reason: exposure.reason,
        inputs: exposure.inputs,
      );
    }
    return {
      ...rows,
      for (final (index, advisory) in item.exposureAdvisories.indexed)
        (field: _CaptureField.environment, index: index): _note('환경', advisory),
      if (gain != null)
        (field: _CaptureField.gain, index: 0): _CaptureSettingDetail(
          labelWidth: labelWidth,
          alignFields: alignFields,
          label: 'Gain',
          value: gain,
          confidence: item.gainConfidence,
          reason: item.gainReason,
          inputs: item.gainInputs,
        ),
      if (filter != null)
        (field: _CaptureField.filter, index: 0): _CaptureSettingDetail(
          labelWidth: labelWidth,
          alignFields: alignFields,
          label: '필터',
          value: filter,
          confidence: item.filterConfidence,
          reason: item.filterReason,
          inputs: item.filterInputs,
        ),
      for (final (index, combination) in item.channelCombinations.indexed)
        (field: _CaptureField.combination, index: index): _CaptureSettingDetail(
          labelWidth: labelWidth,
          alignFields: alignFields,
          label: combination.name,
          value: combination.guidance,
          confidence: combination.confidence,
          reason: combination.reason,
          inputs: combination.inputs,
        ),
      for (final (index, caution) in item.cautions.indexed)
        (field: _CaptureField.caution, index: index): _note(
          '주의',
          caution,
          caution: true,
        ),
    };
  }

  Widget _note(String label, String value, {bool caution = false}) {
    final style = TextStyle(
      color: caution ? Colors.orangeAccent : AppColors.textSecondary,
      fontSize: 10,
      height: 1.3,
    );
    return Padding(
      padding: alignFields
          ? const EdgeInsets.only(bottom: 6)
          : (caution
                ? const EdgeInsets.only(top: 3)
                : const EdgeInsets.only(bottom: 3)),
      child: alignFields
          ? _SettingColumns(
              labelWidth: labelWidth,
              label: Text('$label ·', style: style),
              value: Text(value, style: style),
            )
          : Text('$label · $value', style: style),
    );
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: _modeDecoration(),
    child: Padding(
      padding: const EdgeInsets.all(9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [header, ...rows.values],
      ),
    ),
  );

  String _formatNumber(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
}

class _SettingColumns extends StatelessWidget {
  const _SettingColumns({
    required this.labelWidth,
    required this.label,
    required this.value,
  });
  final double labelWidth;
  final Widget label;
  final Widget value;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: labelWidth,
        child: Padding(padding: const EdgeInsets.only(right: 6), child: label),
      ),
      Expanded(child: value),
    ],
  );
}

class _CaptureSettingDetail extends StatelessWidget {
  const _CaptureSettingDetail({
    required this.labelWidth,
    required this.alignFields,
    required this.label,
    required this.value,
    required this.confidence,
    this.reason,
    this.inputs = const [],
  });

  final double labelWidth;
  final bool alignFields;
  final String label;
  final String value;
  final CaptureRecommendationConfidence confidence;
  final String? reason;
  final List<String> inputs;

  @override
  Widget build(BuildContext context) {
    final labelText = Text(
      label,
      style: TextStyle(
        color: AppColors.textSecondary,
        fontSize: 10,
        height: alignFields ? 1.3 : null,
      ),
    );
    final valueText = Text(
      value,
      style: TextStyle(
        color: AppColors.textPrimary,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        height: alignFields ? 1.3 : null,
      ),
    );
    final details = [
      _CaptureConfidenceBadge(confidence: confidence),
      if (reason != null) ...[
        const SizedBox(height: 3),
        Text(
          reason!,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 10,
            height: 1.3,
          ),
        ),
      ],
      if (inputs.isNotEmpty) ...[
        const SizedBox(height: 2),
        Text(
          '입력 · ${inputs.join(' · ')}',
          style: TextStyle(
            color: AppColors.textSecondary.withValues(alpha: 0.78),
            fontSize: 9,
            height: 1.25,
          ),
        ),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: alignFields
          ? _SettingColumns(
              labelWidth: labelWidth,
              label: labelText,
              value: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [valueText, const SizedBox(height: 4), ...details],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: labelWidth, child: labelText),
                    Expanded(child: valueText),
                  ],
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: EdgeInsets.only(left: labelWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: details,
                  ),
                ),
              ],
            ),
    );
  }
}

class _CaptureConfidenceBadge extends StatelessWidget {
  const _CaptureConfidenceBadge({required this.confidence});

  final CaptureRecommendationConfidence confidence;

  @override
  Widget build(BuildContext context) {
    final color = switch (confidence) {
      CaptureRecommendationConfidence.recommended => const Color(0xFF6EE7B7),
      CaptureRecommendationConfidence.experimental => const Color(0xFFFBBF24),
      CaptureRecommendationConfidence.unavailable => AppColors.textSecondary,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          confidence.label,
          style: TextStyle(
            color: color,
            fontSize: 9,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// 아이피스별 안시 추천을 가로 비교 표로 표시한다.
class _VisualEyepieceTable extends StatelessWidget {
  const _VisualEyepieceTable({
    required this.telescopeName,
    required this.items,
    required this.isToday,
  });

  final String telescopeName;
  final List<VisualEquipmentRecommendation> items;
  final bool isToday;

  static const _borderColor = Color(0x33FFFFFF);
  static const _headerColor = Color(0x1AFFFFFF);

  @override
  Widget build(BuildContext context) {
    final bestScore = items
        .map((item) => item.score)
        .fold<double>(0, (a, b) => a > b ? a : b);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          telescopeName,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
            final labelWidth = isToday ? 44.0 : math.max(52.0, 46 * textScale);
            final available =
                (constraints.maxWidth - labelWidth) / items.length;
            final columnWidth = isToday
                ? (items.length <= 3 ? available : 72.0)
                : math.max(82.0 * textScale, available);

            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: Table(
                  columnWidths: {
                    0: FixedColumnWidth(labelWidth),
                    for (var i = 0; i < items.length; i++)
                      i + 1: FixedColumnWidth(columnWidth),
                  },
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  border: TableBorder.all(color: _borderColor, width: 0.5),
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(color: _headerColor),
                      children: [
                        _TableLabelCell('', aligned: !isToday),
                        for (final item in items)
                          _TableHeaderCell(
                            item.eyepieceFocalLabel,
                            highlight: item.score >= bestScore,
                            feasibleToday: !isToday || item.isFeasibleToday,
                            aligned: !isToday,
                          ),
                      ],
                    ),
                    TableRow(
                      children: [
                        _TableLabelCell('화면', aligned: !isToday),
                        for (final item in items)
                          _TableValueCell(
                            item.screenFillPercent > 0
                                ? '${item.screenFillPercent}%'
                                : '-',
                            muted: !item.isRecommended,
                            feasibleToday: !isToday || item.isFeasibleToday,
                            aligned: !isToday,
                          ),
                      ],
                    ),
                    TableRow(
                      children: [
                        _TableLabelCell('배율', aligned: !isToday),
                        for (final item in items)
                          _TableValueCell(
                            item.magnification == null
                                ? '-'
                                : '약 ${item.magnification}배',
                            muted: !item.isRecommended,
                            feasibleToday: !isToday || item.isFeasibleToday,
                            aligned: !isToday,
                          ),
                      ],
                    ),
                    TableRow(
                      children: [
                        _TableLabelCell('비고', aligned: !isToday),
                        for (final item in items)
                          _TableValueCell(
                            _noteFor(item),
                            muted: !item.isRecommended,
                            feasibleToday: !isToday || item.isFeasibleToday,
                            small: true,
                            aligned: !isToday,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        if (items.first.recommendedEyepieceFocalLabel.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            '권장 아이피스 ${items.first.recommendedEyepieceFocalLabel}',
            key: ValueKey(
              'equipment-visual-ideal-eyepiece-${items.first.equipment.id}',
            ),
            style: const TextStyle(color: AppColors.messier, fontSize: 12),
          ),
        ],
      ],
    );
  }

  String _noteFor(VisualEquipmentRecommendation item) {
    if (isToday && item.isFeasibleToday) return '가능 · ${item.reason}';
    if (item.screenFillNote != null && item.screenFillNote!.isNotEmpty) {
      return item.screenFillNote!;
    }
    return item.reason;
  }
}

class _TableLabelCell extends StatelessWidget {
  const _TableLabelCell(this.text, {required this.aligned});

  final String text;
  final bool aligned;

  @override
  Widget build(BuildContext context) {
    return _EyepieceCell(
      aligned: aligned,
      isLabel: true,
      child: Text(
        text,
        style: const TextStyle(
          color: AppColors.textSecondary,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _TableHeaderCell extends StatelessWidget {
  const _TableHeaderCell(
    this.text, {
    required this.highlight,
    required this.feasibleToday,
    required this.aligned,
  });

  final String text;
  final bool highlight;
  final bool feasibleToday;
  final bool aligned;

  @override
  Widget build(BuildContext context) {
    return _EyepieceCell(
      aligned: aligned,
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: feasibleToday
              ? (highlight ? AppColors.solar : AppColors.textPrimary)
              : AppColors.textSecondary,
          fontSize: 12,
          fontWeight: highlight ? FontWeight.w700 : FontWeight.w600,
        ),
      ),
    );
  }
}

class _TableValueCell extends StatelessWidget {
  const _TableValueCell(
    this.text, {
    required this.muted,
    required this.feasibleToday,
    required this.aligned,
    this.small = false,
  });

  final String text;
  final bool muted;
  final bool feasibleToday;
  final bool small;
  final bool aligned;

  @override
  Widget build(BuildContext context) {
    final color = !feasibleToday
        ? AppColors.textSecondary.withValues(alpha: 0.55)
        : muted
        ? AppColors.textSecondary
        : AppColors.textPrimary;

    return _EyepieceCell(
      aligned: aligned,
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: aligned ? null : (small ? 3 : 1),
        overflow: aligned ? null : TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: small ? 10 : 12, height: 1.25),
      ),
    );
  }
}

class _EyepieceCell extends StatelessWidget {
  const _EyepieceCell({
    required this.aligned,
    required this.child,
    this.isLabel = false,
  });

  final bool aligned;
  final Widget child;
  final bool isLabel;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: aligned || isLabel ? 6 : 4,
        vertical: 6,
      ),
      child: child,
    );
    if (!aligned) return content;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Align(
        alignment: isLabel ? Alignment.centerLeft : Alignment.center,
        heightFactor: 1,
        child: content,
      ),
    );
  }
}

/// 오늘 추천 전용 래퍼.
class TodayEquipmentRecommendationSection extends StatelessWidget {
  const TodayEquipmentRecommendationSection({
    super.key,
    required this.recommendation,
    this.onManageTap,
  });

  final TodayEquipmentRecommendation recommendation;
  final VoidCallback? onManageTap;

  @override
  Widget build(BuildContext context) {
    final objectRec = ObjectEquipmentRecommendation(
      imaging: recommendation.imaging != null
          ? [recommendation.imaging!]
          : const [],
      visual: recommendation.visual,
      hasRegisteredEquipment: recommendation.hasRegisteredEquipment,
      showImaging: recommendation.showImaging,
      showVisual: recommendation.showVisual,
      imagingAvailability: recommendation.imagingAvailability,
      visualAvailability: recommendation.visualAvailability,
    );

    return EquipmentRecommendationSection(
      recommendation: objectRec,
      isToday: true,
      onManageTap: onManageTap,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.icon, required this.label});

  final String icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      '$icon $label',
      style: const TextStyle(
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
        fontSize: 14,
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({this.onManageTap});

  final VoidCallback? onManageTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '추천 장비',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '등록된 장비가 없습니다',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
            if (onManageTap != null) ...[
              const SizedBox(height: 8),
              TextButton(onPressed: onManageTap, child: const Text('장비 등록하기')),
            ],
          ],
        ),
      ),
    );
  }
}
