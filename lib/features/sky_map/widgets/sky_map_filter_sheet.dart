import 'package:flutter/material.dart';

import '../../../core/constants/catalog_type.dart';
import '../../../core/theme/app_colors.dart';
import '../viewmodel/sky_map_view_model.dart';
import 'sky_map_object_symbol.dart';

Future<void> showSkyMapFilterSheet({
  required BuildContext context,
  required SkyMapViewModel viewModel,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) {
      return ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final filters = viewModel.filters;
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '필터',
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '필터 닫기',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<bool>(
                            key: const ValueKey('sky-map-famous-mode'),
                            segments: [
                              ButtonSegment<bool>(
                                value: false,
                                icon: const Icon(
                                  Icons.auto_awesome_mosaic_outlined,
                                ),
                                label: Text(
                                  viewModel.usesMobileDisplayScope
                                      ? '전체보기'
                                      : '일반',
                                ),
                              ),
                              const ButtonSegment<bool>(
                                value: true,
                                icon: Icon(Icons.star_rounded),
                                label: Text('유명천체'),
                              ),
                            ],
                            selected: {filters.famousOnly},
                            onSelectionChanged: (selection) =>
                                viewModel.setFamousOnly(selection.single),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          '카탈로그',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilterChip(
                              key: const Key('sky-map-catalog-all'),
                              label: const Text('전체'),
                              selected: filters.catalogs.isEmpty,
                              onSelected: filters.famousOnly
                                  ? null
                                  : (_) => viewModel.clearCatalogFilters(),
                            ),
                            for (final type in SkyMapFilters.supportedCatalogs)
                              FilterChip(
                                label: Text(type.label),
                                selected: filters.catalogs.contains(type),
                                selectedColor: type.accentColor.withValues(
                                  alpha: 0.25,
                                ),
                                checkmarkColor: type.accentColor,
                                labelStyle: TextStyle(
                                  color: filters.catalogs.contains(type)
                                      ? AppColors.textPrimary
                                      : AppColors.textSecondary,
                                ),
                                onSelected: filters.famousOnly
                                    ? null
                                    : (_) => viewModel.toggleCatalog(type),
                              ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          '천체 종류 (범례)',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilterChip(
                              key: const Key('sky-map-type-all'),
                              label: const Text('전체'),
                              selected: filters.objectTypes.isEmpty,
                              onSelected: filters.famousOnly
                                  ? null
                                  : (_) => viewModel.clearObjectTypeFilters(),
                            ),
                            for (final type
                                in SkyMapFilters.supportedObjectTypes)
                              FilterChip(
                                avatar: SkyMapObjectSymbol(
                                  kind: type.symbolKind,
                                  color: type.symbolKind.paletteColor,
                                  size: 14,
                                ),
                                label: Text(type.label),
                                selected: filters.objectTypes.contains(type),
                                selectedColor: AppColors.messier.withValues(
                                  alpha: 0.25,
                                ),
                                checkmarkColor: AppColors.messier,
                                labelStyle: TextStyle(
                                  color: filters.objectTypes.contains(type)
                                      ? AppColors.textPrimary
                                      : AppColors.textSecondary,
                                ),
                                onSelected: filters.famousOnly
                                    ? null
                                    : (_) => viewModel.toggleObjectType(type),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SwitchListTile(
                          key: const ValueKey('sky-map-solar-system-filter'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            '태양계',
                            style: TextStyle(color: AppColors.textPrimary),
                          ),
                          subtitle: const Text(
                            '태양 · 달 · 수성~해왕성',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          value: filters.showSolarSystem,
                          activeThumbColor: AppColors.solar,
                          onChanged: viewModel.setShowSolarSystem,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            '은하수',
                            style: TextStyle(color: AppColors.textPrimary),
                          ),
                          subtitle: const Text(
                            'COBE/DIRBE 실제 천구 밝기 자료',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          value: filters.showMilkyWay,
                          activeThumbColor: AppColors.milky,
                          onChanged: viewModel.setShowMilkyWay,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            '관측지 시야',
                            style: TextStyle(color: AppColors.textPrimary),
                          ),
                          subtitle: const Text(
                            '등록된 방위각·고도 가림 영역',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          value: filters.showObservationSiteHorizon,
                          activeThumbColor: AppColors.messier,
                          onChanged: viewModel.setShowObservationSiteHorizon,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            '별자리 표시',
                            style: TextStyle(color: AppColors.textPrimary),
                          ),
                          value: filters.showConstellations,
                          activeThumbColor: AppColors.messier,
                          onChanged: viewModel.setShowConstellations,
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            '밝은 별 표시',
                            style: TextStyle(color: AppColors.textPrimary),
                          ),
                          subtitle: const Text(
                            '1~3등성 (실좌표 성도 카탈로그)',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          value: filters.showBrightStars,
                          activeThumbColor: AppColors.star,
                          onChanged: viewModel.setShowBrightStars,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}
