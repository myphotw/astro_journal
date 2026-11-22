import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../data/models/observation_site.dart';
import '../../data/models/target_imaging_availability.dart';

/// Site-aware availability presentation backed by the shared recommendation
/// pipeline. It owns no astronomical policy and is safe to reuse on desktop.
class CatalogImagingAvailabilitySection extends StatelessWidget {
  const CatalogImagingAvailabilitySection({
    super.key,
    required this.sites,
    required this.selectedSite,
    required this.availability,
    required this.isLoading,
    required this.onSelectSite,
  });

  final List<ObservationSite> sites;
  final ObservationSite? selectedSite;
  final TargetImagingAvailability? availability;
  final bool isLoading;
  final ValueChanged<String> onSelectSite;

  @override
  Widget build(BuildContext context) {
    if (sites.isEmpty) {
      return _Card(
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '등록 관측지 촬영 가능성',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: 8),
            Text(
              '등록된 관측지가 없습니다.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ],
        ),
      );
    }
    final value = availability;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '등록 관측지 촬영 가능성',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            '등록 관측지',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          DropdownButton<String>(
            key: const Key('catalog-imaging-availability-site-selector'),
            value: selectedSite?.id,
            isExpanded: true,
            dropdownColor: AppColors.surface,
            items: sites
                .map(
                  (site) => DropdownMenuItem(
                    value: site.id,
                    child: Text(
                      site.bortle == null
                          ? site.name
                          : '${site.name} (Bortle ${site.bortle})',
                    ),
                  ),
                )
                .toList(),
            onChanged: (siteId) {
              if (siteId != null) onSelectSite(siteId);
            },
          ),
          if (isLoading) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
          ] else if (value != null) ...[
            const SizedBox(height: 10),
            _AvailabilityDetails(availability: value),
          ],
        ],
      ),
    );
  }
}

class _AvailabilityDetails extends StatelessWidget {
  const _AvailabilityDetails({required this.availability});

  final TargetImagingAvailability availability;

  @override
  Widget build(BuildContext context) {
    final today = _AvailabilityDay(
      dayLabel: '오늘',
      keyPrefix: 'availability-today',
      availability: availability,
      observableSeasonLabel: availability.observableSeasonLabel,
      optimalSeasonLabel: availability.optimalSeasonLabel,
    );
    final tomorrowData = availability.tomorrow;
    final tomorrow = tomorrowData == null
        ? null
        : _AvailabilityDay(
            dayLabel: '내일',
            keyPrefix: 'availability-tomorrow',
            availability: tomorrowData,
            observableSeasonLabel: availability.observableSeasonLabel,
            optimalSeasonLabel: availability.optimalSeasonLabel,
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
        if (tomorrow == null || constraints.maxWidth < 600 * scale) {
          return Column(
            key: const Key('catalog-availability-days-column'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              today.asColumn(),
              if (tomorrow != null) ...[
                const Divider(height: 20, color: AppColors.textSecondary),
                tomorrow.asColumn(),
              ],
            ],
          );
        }
        final todayRows = today.rows;
        final tomorrowRows = tomorrow.rows;
        return Table(
          key: const Key('catalog-availability-days-row'),
          columnWidths: const {
            0: FlexColumnWidth(),
            1: FixedColumnWidth(24),
            2: FlexColumnWidth(),
          },
          defaultVerticalAlignment: TableCellVerticalAlignment.top,
          children: [
            TableRow(
              children: [
                KeyedSubtree(key: today.cardKey, child: today.title),
                const SizedBox.shrink(),
                KeyedSubtree(key: tomorrow.cardKey, child: tomorrow.title),
              ],
            ),
            for (final field in _AvailabilityDay.fieldOrder)
              if (todayRows.containsKey(field) ||
                  tomorrowRows.containsKey(field))
                TableRow(
                  children: [
                    todayRows[field] ?? const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    tomorrowRows[field] ?? const SizedBox.shrink(),
                  ],
                ),
          ],
        );
      },
    );
  }
}

class _AvailabilityDay {
  const _AvailabilityDay({
    required this.dayLabel,
    required this.keyPrefix,
    required this.availability,
    this.observableSeasonLabel,
    this.optimalSeasonLabel,
  });

  final String dayLabel;
  final String keyPrefix;
  final TargetImagingAvailability availability;
  final String? observableSeasonLabel;
  final String? optimalSeasonLabel;

  static const fieldOrder = [
    'status',
    'usable',
    'minimum',
    'recommended',
    'framing',
    'equipment',
    'weather',
    'window',
    'optimal',
    'reason',
    'season',
    'optimal-season',
  ];

  Key get cardKey => ValueKey('$keyPrefix-card');

  Widget get title {
    final date = availability.referenceDate;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '$dayLabel ${date.month}/${date.day}',
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget asColumn() => Column(
    key: cardKey,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [title, ...rows.values],
  );

  Map<String, Widget> get rows {
    final window = availability.window;
    final statusReason = availability.statusReason;
    return {
      'status': _ValueRow(
        key: ValueKey('$keyPrefix-status'),
        label: '$dayLabel 촬영',
        value: availability.tonightStatusLabel,
        color: switch (availability.effectiveState) {
          TargetImagingAvailabilityState.sufficientWindow =>
            availability.isDifficultTonight
                ? Colors.orangeAccent
                : Colors.lightGreenAccent,
          TargetImagingAvailabilityState.multiNightAccumulation =>
            AppColors.messier,
          TargetImagingAvailabilityState.shortWindow => Colors.orangeAccent,
          TargetImagingAvailabilityState.noObservableWindow =>
            AppColors.textSecondary,
        },
      ),
      if (availability.usableMinutes != null)
        'usable': _ValueRow(
          key: ValueKey('$keyPrefix-usable-duration'),
          label: '권장 촬영 구간',
          value: _usableWindowLabel(),
        ),
      if (availability.minimumMinutes != null)
        'minimum': _ValueRow(
          key: ValueKey('$keyPrefix-minimum-duration'),
          label: '일반 최소 기준',
          value: '${availability.minimumMinutes}분',
          valueWeight: FontWeight.w500,
        ),
      if (availability.recommendedMinutes != null)
        'recommended': _ValueRow(
          key: ValueKey('$keyPrefix-recommended-duration'),
          label: '권장 촬영시간',
          value: '${availability.recommendedMinutes}분',
          valueWeight: FontWeight.w500,
        ),
      if (availability.hasFramingReference)
        'framing': _ValueRow(
          key: ValueKey('$keyPrefix-framing-status'),
          label: '기준 구도',
          value: availability.framingMatched
              ? '동일구도 ${availability.sameFramingMinutes ?? availability.usableMinutes ?? 0}분 누적 가능'
              : '오늘 동일구도 재현 구간 없음',
          color: availability.framingMatched
              ? AppColors.messier
              : AppColors.textSecondary,
        ),
      if (availability.recommendation?.imagingAssessment?.isExtremelyTiny ??
          false)
        'equipment': const _ValueRow(
          label: '장비',
          value: '선택 장비에서 대상이 매우 작게 표현됨',
          color: Colors.orangeAccent,
          valueWeight: FontWeight.w500,
        ),
      if (availability.displayWeatherAdvisory != null)
        'weather': _ValueRow(
          key: ValueKey('$keyPrefix-weather-advisory'),
          label: '기상 참고',
          value: availability.displayWeatherAdvisory!,
          color: AppColors.textSecondary,
          valueWeight: FontWeight.w500,
        ),
      'window': _ValueRow(
        key: ValueKey('$keyPrefix-shooting-window'),
        label: '관측 가능 시간\n(고도·시야 기준)',
        alignFirstBaseline: true,
        value: window == null
            ? '-'
            : _timeRange(
                window.recommendStartTime,
                window.observationEndTime,
                referenceDate: availability.referenceDate,
              ),
        color: window == null ? AppColors.textSecondary : AppColors.messier,
      ),
      'optimal': _ValueRow(
        key: ValueKey('$keyPrefix-optimal-window'),
        label: '최적 촬영 구간',
        value: window == null
            ? '-'
            : _timeRange(
                window.optimalStartTime,
                window.optimalEndTime,
                referenceDate: availability.referenceDate,
              ),
        color: window == null ? AppColors.textSecondary : AppColors.messier,
      ),
      if (statusReason != null)
        'reason': _ValueRow(
          key: ValueKey('$keyPrefix-reason'),
          label: '사유',
          value: statusReason,
        ),
      if (observableSeasonLabel != null)
        'season': _ValueRow(
          key: ValueKey(
            dayLabel == '오늘'
                ? 'availability-today-season'
                : 'availability-tomorrow-season',
          ),
          label: '촬영 가능 시즌',
          value: observableSeasonLabel!,
          valueWeight: FontWeight.w500,
        ),
      if (optimalSeasonLabel != null)
        'optimal-season': _ValueRow(
          label: '최적 촬영 시즌',
          value: optimalSeasonLabel!,
          valueWeight: FontWeight.w500,
        ),
    };
  }

  String _timeRange(
    DateTime? start,
    DateTime? end, {
    required DateTime referenceDate,
  }) {
    if (start == null || end == null) return '-';
    String format(DateTime value) =>
        '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

    int dayOffset(DateTime value) {
      final referenceDay = DateTime.utc(
        referenceDate.year,
        referenceDate.month,
        referenceDate.day,
      );
      final valueDay = DateTime.utc(value.year, value.month, value.day);
      return valueDay.difference(referenceDay).inDays;
    }

    String prefix(DateTime value) => switch (dayOffset(value)) {
      0 => '',
      1 => '다음 날 ',
      _ => '${value.month}/${value.day} ',
    };

    final startOffset = dayOffset(start);
    final endOffset = dayOffset(end);
    if (startOffset == endOffset) {
      return '${prefix(start)}${format(start)} ~ ${format(end)}';
    }
    return '${prefix(start)}${format(start)} ~ ${prefix(end)}${format(end)}';
  }

  String _usableWindowLabel() {
    final usableWindow = availability.usableWindow;
    final minutes = availability.usableMinutes;
    if (usableWindow == null) return '${minutes ?? 0}분';
    final range = _timeRange(
      usableWindow.start,
      usableWindow.end,
      referenceDate: availability.referenceDate,
    );
    return '$range · ${minutes ?? usableWindow.duration.inMinutes}분';
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
    ),
    child: child,
  );
}

class _ValueRow extends StatelessWidget {
  const _ValueRow({
    super.key,
    required this.label,
    required this.value,
    this.color,
    this.valueWeight = FontWeight.w600,
    this.alignFirstBaseline = false,
  });

  final String label;
  final String value;
  final Color? color;
  final FontWeight valueWeight;
  final bool alignFirstBaseline;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: alignFirstBaseline
            ? CrossAxisAlignment.baseline
            : CrossAxisAlignment.start,
        textBaseline: alignFirstBaseline ? TextBaseline.alphabetic : null,
        children: [
          SizedBox(
            width: (constraints.maxWidth * 0.4).clamp(0.0, 118.0),
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
                height: 1.3,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                color: color ?? AppColors.textPrimary,
                fontSize: 13,
                fontWeight: valueWeight,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
