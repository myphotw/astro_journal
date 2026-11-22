import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/navigation/app_navigation_notifier.dart';
import '../../../services/gallery_incremental_refresh_service.dart';
import '../../../services/tc_backend_connection_manager.dart';

import '../../../core/constants/analysis_status.dart';
import '../../../core/constants/catalog_type.dart';
import '../../../core/constants/gallery_object_category.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/pc_design.dart';
import '../../../data/models/catalog_object.dart';
import '../../../data/models/shooting_record.dart';
import '../../../shared/widgets/app_file_image.dart';
import '../../../shared/widgets/collapsible_filter_panel.dart';
import '../../../shared/widgets/inline_catalog_search_results.dart';
import '../../../shared/widgets/mobile_content_layout.dart';
import '../../../shared/widgets/mobile_photo_tile.dart';
import '../../../shared/widgets/responsive_filter_chips.dart';
import '../viewmodel/gallery_view_model.dart';
import 'gallery_detail_screen.dart';

Color _catalogColor(CatalogType? type) =>
    type?.accentColor ?? AppColors.messier;

int _gridCrossAxisCount(double width) {
  const minTileWidth = 152.0;
  final contentWidth = width - AppTheme.spacingLg * 2;
  final count =
      ((contentWidth + AppTheme.spacingSm) /
              (minTileWidth + AppTheme.spacingSm))
          .floor();
  if (count < 1) return 1;
  if (count > 8) return 8;
  return count;
}

class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key, this.showHomeNavigation = false});

  final bool showHomeNavigation;

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen> {
  bool _isSearching = false;
  bool _isRefreshing = false;
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: context.read<GalleryViewModel>().searchQuery,
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshGallery() async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    String message;
    try {
      await context.read<TcBackendConnectionManager>().reconnect();
      if (!mounted) return;
      final result = await context
          .read<GalleryIncrementalRefreshService>()
          .refresh(force: true);
      message = result == GalleryRefreshResult.offline
          ? '서버에 연결할 수 없습니다. 저장된 사진은 계속 볼 수 있습니다.'
          : '새 사진 확인을 완료했습니다.';
    } catch (_) {
      message = '새 사진을 확인하지 못했습니다. 기존 사진은 유지됩니다.';
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => widget.showHomeNavigation
      ? _buildContent(context)
      : MobileContentTheme(builder: _buildContent);

  Widget _buildContent(BuildContext context) {
    return Selector<
      GalleryViewModel,
      ({
        bool loading,
        String? error,
        List<ShootingRecord> filtered,
        GalleryViewMode viewMode,
        GallerySortOrder sortOrder,
        String searchQuery,
        GalleryObjectCategory categoryFilter,
        bool hasActiveFilters,
        bool favoritesOnly,
        String? locationFilter,
        int photoOrderRevision,
      })
    >(
      selector: (_, vm) => (
        loading: vm.isLoading,
        error: vm.errorMessage,
        filtered: vm.filteredRecords,
        viewMode: vm.viewMode,
        sortOrder: vm.sortOrder,
        searchQuery: vm.searchQuery,
        categoryFilter: vm.categoryFilter,
        hasActiveFilters: vm.hasActiveFilters,
        favoritesOnly: vm.favoritesOnly,
        locationFilter: vm.filterLocation,
        photoOrderRevision: vm.photoOrderRevision,
      ),
      builder: (context, state, _) {
        final viewModel = context.read<GalleryViewModel>();

        final mobile = PcDesign.isMobileContent(context);
        final pc = widget.showHomeNavigation;
        final styled = pc || mobile;
        final searchField = _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                style: TextStyle(
                  color: mobile ? PcDesign.text : AppColors.textPrimary,
                  fontSize: 16,
                ),
                decoration: InputDecoration(
                  hintText: 'M27, NGC 6853, Dumbbell, 오리온…',
                  hintStyle: TextStyle(
                    color: mobile ? PcDesign.muted : AppColors.textSecondary,
                  ),
                  prefixIcon: mobile ? const Icon(Icons.search) : null,
                  border: mobile ? null : InputBorder.none,
                ),
                onChanged: (value) {
                  viewModel.setSearchQuery(value);
                  setState(() {});
                },
              )
            : null;
        return Scaffold(
          backgroundColor: pc ? PcDesign.background : null,
          appBar: AppBar(
            backgroundColor: pc ? PcDesign.background : null,
            foregroundColor: pc ? PcDesign.muted : null,
            titleSpacing: mobile ? AppTheme.spacingSm : null,
            leading: widget.showHomeNavigation
                ? IconButton(
                    tooltip: '홈으로',
                    icon: const Icon(Icons.home_outlined),
                    onPressed: () =>
                        context.read<AppNavigationNotifier>().navigateTo(0),
                  )
                : null,
            title: (!mobile ? searchField : null) ?? const Text('갤러리'),
            actions: [
              IconButton(
                icon: _isRefreshing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                tooltip: '새 사진 확인',
                onPressed: _isRefreshing ? null : _refreshGallery,
              ),
              IconButton(
                icon: Icon(_isSearching ? Icons.close : Icons.search),
                tooltip: _isSearching ? '검색 닫기' : '검색',
                onPressed: () {
                  setState(() {
                    if (_isSearching) {
                      _searchController.clear();
                      viewModel.setSearchQuery('');
                    } else if (_searchController.text !=
                        viewModel.searchQuery) {
                      _searchController.text = viewModel.searchQuery;
                    }
                    _isSearching = !_isSearching;
                  });
                },
              ),
              PopupMenuButton<GallerySortOrder>(
                tooltip: '정렬',
                icon: const Icon(Icons.sort),
                initialValue: state.sortOrder,
                onSelected: viewModel.setSortOrder,
                itemBuilder: (_) => GallerySortOrder.values
                    .map(
                      (order) => PopupMenuItem(
                        value: order,
                        child: Row(
                          children: [
                            if (state.sortOrder == order)
                              const Icon(Icons.check, size: 18)
                            else
                              const SizedBox(width: 18),
                            const SizedBox(width: 8),
                            Text(order.label),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
              IconButton(
                icon: Icon(
                  state.favoritesOnly ? Icons.star : Icons.star_border,
                  color: state.favoritesOnly
                      ? (styled ? PcDesign.accent : Colors.amber)
                      : null,
                ),
                tooltip: state.favoritesOnly ? '전체 보기' : '즐겨찾기만',
                onPressed: viewModel.toggleFavoritesOnly,
              ),
            ],
          ),
          body: state.loading
              ? const Center(child: CircularProgressIndicator())
              : state.error != null
              ? Center(child: Text(state.error!))
              : _buildResults(
                  viewModel,
                  pc: pc,
                  mobile: mobile,
                  searchField: mobile ? searchField : null,
                  viewMode: state.viewMode,
                  hasActiveFilters: state.hasActiveFilters,
                  noResults: state.filtered.isEmpty,
                ),
        );
      },
    );
  }

  Widget _buildResults(
    GalleryViewModel viewModel, {
    required bool pc,
    required bool mobile,
    required Widget? searchField,
    required GalleryViewMode viewMode,
    required bool hasActiveFilters,
    required bool noResults,
  }) {
    final header = <Widget>[
      if (searchField != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacingLg,
            AppTheme.spacingSm,
            AppTheme.spacingLg,
            0,
          ),
          child: searchField,
        ),
      if (_isSearching)
        InlineCatalogSearchResults(
          query: _searchController.text,
          allObjects: viewModel.allCatalogObjects,
          onObjectSelected: (object) {
            _searchController.text = object.displayName;
            viewModel.setSearchQuery(object.displayName);
            setState(() => _isSearching = false);
          },
        ),
      if (!mobile || !_isSearching) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacingLg,
            AppTheme.spacingSm,
            AppTheme.spacingLg,
            0,
          ),
          child: FullWidthSegmentedButton<GalleryViewMode>(
            style: pc
                ? ButtonStyle(
                    foregroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? PcDesign.text
                          : PcDesign.muted,
                    ),
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.selected)
                          ? PcDesign.raised
                          : PcDesign.card,
                    ),
                    side: const WidgetStatePropertyAll(
                      BorderSide(color: PcDesign.border),
                    ),
                  )
                : null,
            segments: const [
              ButtonSegment(
                value: GalleryViewMode.byObject,
                label: Text('천체별'),
                icon: Icon(Icons.grid_view_outlined, size: 16),
              ),
              ButtonSegment(
                value: GalleryViewMode.byDate,
                label: Text('날짜별'),
                icon: Icon(Icons.view_list_outlined, size: 16),
              ),
            ],
            selected: {viewMode},
            onSelectionChanged: (selection) {
              viewModel.setViewMode(selection.first);
            },
          ),
        ),
      ],
      if (mobile)
        CollapsibleFilterPanel(
          key: const Key('gallery-filter-panel'),
          summary: [
            if (viewModel.categoryFilter != GalleryObjectCategory.all)
              viewModel.categoryFilter.label,
            ?viewModel.filterLocation,
            if (!viewModel.hasCategoryOrLocationFilter) '전체',
          ].join(' · '),
          child: _GalleryFilters(viewModel: viewModel, styled: true),
        )
      else
        _GalleryFilters(viewModel: viewModel, styled: pc),
    ];
    final emptyAfterFiltering = hasActiveFilters && noResults;
    final result = emptyAfterFiltering
        ? Padding(
            padding: const EdgeInsets.all(AppTheme.spacingLg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '검색 결과가 없습니다.',
                  style: TextStyle(
                    color: mobile ? PcDesign.muted : AppColors.textSecondary,
                  ),
                ),
                if (viewModel.hasCategoryOrLocationFilter)
                  TextButton(
                    onPressed: viewModel.clearFilters,
                    child: const Text('필터 초기화'),
                  ),
              ],
            ),
          )
        : _GalleryBody(viewModel: viewModel, pc: pc || mobile);
    if (mobile) {
      return MobileContentLayout(
        header: header,
        searching: _isSearching,
        body: emptyAfterFiltering
            ? SingleChildScrollView(primary: false, child: result)
            : result,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...header,
        if (emptyAfterFiltering) result else Expanded(child: result),
      ],
    );
  }
}

class _GalleryFilters extends StatelessWidget {
  const _GalleryFilters({required this.viewModel, required this.styled});

  final GalleryViewModel viewModel;
  final bool styled;

  @override
  Widget build(BuildContext context) {
    final locations = viewModel.availableLocations;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingMd),
          child: Row(
            children: [
              Expanded(
                child: PopupMenuButton<({String? location})>(
                  key: const Key('gallery-location-filter'),
                  tooltip: '촬영 장소 선택',
                  initialValue: (location: viewModel.filterLocation),
                  onSelected: (item) =>
                      viewModel.setLocationFilter(item.location),
                  constraints: const BoxConstraints(
                    maxWidth: 320,
                    maxHeight: 280,
                  ),
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: (location: null),
                      child: Text('전체 장소'),
                    ),
                    for (final location in locations)
                      PopupMenuItem(
                        value: (location: location),
                        child: Text(location),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        const Icon(Icons.place_outlined, size: 18),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            viewModel.filterLocation ?? '전체 장소',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(Icons.arrow_drop_down),
                      ],
                    ),
                  ),
                ),
              ),
              if (viewModel.hasCategoryOrLocationFilter)
                TextButton(
                  onPressed: viewModel.clearFilters,
                  child: const Text('필터 초기화'),
                ),
            ],
          ),
        ),
        _CategoryFilterBar(viewModel: viewModel, pc: styled),
      ],
    );
  }
}

class _CategoryFilterBar extends StatelessWidget {
  const _CategoryFilterBar({required this.viewModel, required this.pc});

  final GalleryViewModel viewModel;
  final bool pc;

  @override
  Widget build(BuildContext context) {
    final mobile = PcDesign.isMobileContent(context);
    return ResponsiveFilterChipGrid(
      singleRow: !mobile,
      minColumnWidth: mobile ? 70 : null,
      maxColumns: mobile ? 6 : null,
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spacingMd,
        AppTheme.spacingSm,
        AppTheme.spacingMd,
        AppTheme.spacingSm,
      ),
      itemCount: GalleryObjectCategory.filterValues.length,
      itemBuilder: (context, index) {
        final category = GalleryObjectCategory.filterValues[index];
        final selected = viewModel.categoryFilter == category;
        return ExpandedFilterChip(
          compact: true,
          label: Text(
            category.label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: mobile ? 12 : 10),
          ),
          selected: selected,
          backgroundColor: pc ? PcDesign.card : null,
          selectedColor: pc ? PcDesign.raised : null,
          side: pc
              ? BorderSide(color: selected ? PcDesign.accent : PcDesign.border)
              : null,
          onSelected: (_) => viewModel.setCategoryFilter(category),
          labelStyle: TextStyle(
            color: pc ? (selected ? PcDesign.text : PcDesign.muted) : null,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ),
        );
      },
    );
  }
}

class _GalleryBody extends StatelessWidget {
  const _GalleryBody({required this.viewModel, required this.pc});

  final GalleryViewModel viewModel;
  final bool pc;

  @override
  Widget build(BuildContext context) {
    final muted = PcDesign.isMobileContent(context)
        ? PcDesign.muted
        : AppColors.textSecondary;
    if (viewModel.viewMode == GalleryViewMode.byDate) {
      if (viewModel.filteredRecords.isEmpty) {
        return Center(
          child: Text(
            '표시할 촬영 기록이 없습니다.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
        );
      }
      return _DateGroupedView(viewModel: viewModel, pc: pc);
    }

    if (viewModel.targetGroups.isEmpty) {
      return Center(
        child: Text(
          '표시할 촬영 기록이 없습니다.',
          textAlign: TextAlign.center,
          style: TextStyle(color: muted),
        ),
      );
    }
    return _ObjectGridView(viewModel: viewModel, pc: pc);
  }
}

// ─── 날짜별 리스트 뷰 ───────────────────────────────────────────────────────

class _DateGroupedView extends StatelessWidget {
  const _DateGroupedView({required this.viewModel, required this.pc});

  final GalleryViewModel viewModel;
  final bool pc;

  String _formatDate(DateTime dt) {
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final wd = weekdays[dt.weekday - 1];
    return '${dt.year}.${dt.month.toString().padLeft(2, '0')}.${dt.day.toString().padLeft(2, '0')} ($wd)';
  }

  @override
  Widget build(BuildContext context) {
    final groups = viewModel.recordsGroupedByDate;
    final muted = PcDesign.isMobileContent(context)
        ? PcDesign.muted
        : AppColors.textSecondary;

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: AppTheme.spacingMd),
      itemCount: groups.length,
      itemBuilder: (context, groupIndex) {
        final group = groups[groupIndex];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.spacingLg,
                AppTheme.spacingMd,
                AppTheme.spacingLg,
                AppTheme.spacingSm,
              ),
              child: Row(
                children: [
                  Icon(Icons.calendar_today_outlined, size: 14, color: muted),
                  const SizedBox(width: 6),
                  Text(
                    _formatDate(group.date),
                    style: TextStyle(
                      color: muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${group.records.length}개',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            ...group.records.map(
              (record) => _DateGroupRecordRow(
                record: record,
                pc: pc,
                catalogObject: viewModel.catalogObjectFor(
                  record.celestialObjectId,
                ),
                onTap: () {
                  final photos = viewModel.photoRecordsForGalleryDetail;
                  if (photos.isEmpty) return;
                  // 대표사진은 썸네일만 — 상세는 항상 목록 1번부터
                  GalleryDetailScreen.open(
                    context,
                    records: photos,
                    record: photos.first,
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DateGroupRecordRow extends StatelessWidget {
  const _DateGroupRecordRow({
    required this.record,
    required this.pc,
    required this.catalogObject,
    required this.onTap,
  });

  final ShootingRecord record;
  final bool pc;
  final CatalogObject? catalogObject;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = pc ? PcDesign.text : _catalogColor(catalogObject?.catalog);
    final photoUri = record.galleryThumbnailUri;
    final mobile = PcDesign.isMobileContent(context);
    final muted = mobile ? PcDesign.muted : AppColors.textSecondary;

    final row = Material(
      color: mobile ? PcDesign.card : Colors.transparent,
      shape: mobile
          ? const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(
                Radius.circular(AppTheme.cardRadius),
              ),
              side: BorderSide(color: PcDesign.border),
            )
          : null,
      clipBehavior: mobile ? Clip.antiAlias : Clip.none,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: mobile
              ? const EdgeInsets.symmetric(horizontal: 8, vertical: 5)
              : const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacingLg,
                  vertical: AppTheme.spacingSm,
                ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: mobile ? 64 : 56,
                  height: mobile ? 64 : 56,
                  child: photoUri != null && photoUri.isNotEmpty
                      ? AppFileImage(
                          path: photoUri,
                          fit: BoxFit.cover,
                          memCacheWidth: 160,
                          memCacheHeight: 160,
                          filterQuality: FilterQuality.low,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) =>
                              const _ListThumbPlaceholder(),
                        )
                      : const _ListThumbPlaceholder(),
                ),
              ),
              const SizedBox(width: AppTheme.spacingMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      catalogObject?.displayName ?? record.celestialObjectId,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (catalogObject != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        catalogObject!.displayCommonName,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (record.location != null &&
                        record.location!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        record.location!,
                        style: TextStyle(color: muted, fontSize: 11),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (record.analysisStatus != AnalysisStatus.completed) ...[
                      const SizedBox(height: 4),
                      _AnalysisStatusChip(status: record.analysisStatus),
                    ],
                  ],
                ),
              ),
              if (record.isFavorite)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Icon(
                    Icons.star,
                    color: pc ? PcDesign.accent : Colors.amber,
                    size: 18,
                  ),
                ),
              Icon(Icons.chevron_right, color: muted, size: 20),
            ],
          ),
        ),
      ),
    );
    return mobile
        ? Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, AppTheme.spacingXs),
            child: row,
          )
        : row;
  }
}

/// 대상 자동 분석(Plate Solve) 상태를 나타내는 작은 배지.
/// [AnalysisStatus.completed]는 정상 상태라 표시하지 않는다.
class _AnalysisStatusChip extends StatelessWidget {
  const _AnalysisStatusChip({required this.status});

  final AnalysisStatus status;

  @override
  Widget build(BuildContext context) {
    final isFailed = status == AnalysisStatus.failed;
    final mobile = PcDesign.isMobileContent(context);
    final color = isFailed
        ? (mobile ? Theme.of(context).colorScheme.error : Colors.redAccent)
        : (mobile ? PcDesign.muted : AppColors.textSecondary);
    final icon = isFailed ? Icons.error_outline : Icons.hourglass_top;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 4),
        Text(
          status.label,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _ListThumbPlaceholder extends StatelessWidget {
  const _ListThumbPlaceholder();

  @override
  Widget build(BuildContext context) {
    final mobile = PcDesign.isMobileContent(context);
    return Container(
      color: mobile ? PcDesign.background : AppColors.background,
      child: Center(
        child: Icon(
          Icons.photo_outlined,
          color: mobile ? PcDesign.muted : AppColors.textSecondary,
          size: 24,
        ),
      ),
    );
  }
}

// ─── 대상별 그리드 뷰 ──────────────────────────────────────────────────────

class _ObjectGridView extends StatelessWidget {
  const _ObjectGridView({required this.viewModel, required this.pc});

  final GalleryViewModel viewModel;
  final bool pc;

  @override
  Widget build(BuildContext context) {
    final groups = viewModel.targetGroups;
    final photos = GalleryViewModel.photosInTargetOrder(groups);

    return LayoutBuilder(
      builder: (context, constraints) {
        final mobileDelegate = PcDesign.isMobileContent(context)
            ? MobilePhotoTile.gridDelegate(
                context,
                width: constraints.maxWidth,
                minTileWidth: 156,
                imageAspectRatio: 1.05,
              )
            : null;
        final padding = mobileDelegate == null
            ? const EdgeInsets.all(AppTheme.spacingLg)
            : MobilePhotoTile.gridPadding;
        final columns =
            mobileDelegate?.crossAxisCount ??
            _gridCrossAxisCount(constraints.maxWidth);
        final spacing =
            mobileDelegate?.crossAxisSpacing ??
            (columns >= 6 ? 6.0 : AppTheme.spacingSm);
        final tileWidth =
            (constraints.maxWidth -
                padding.horizontal -
                spacing * (columns - 1)) /
            columns;
        final requestedCacheSize =
            (tileWidth * MediaQuery.of(context).devicePixelRatio).ceil();
        final thumbnailCacheSize = requestedCacheSize < 256
            ? 256
            : requestedCacheSize > 480
            ? 480
            : requestedCacheSize;
        return GridView.builder(
          padding: padding,
          gridDelegate:
              mobileDelegate ??
              SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: spacing,
                mainAxisSpacing: spacing,
                childAspectRatio: 0.85,
              ),
          itemCount: groups.length,
          itemBuilder: (context, index) {
            final group = groups[index];
            return _GalleryGroupCard(
              group: group,
              pc: pc,
              thumbnailCacheSize: thumbnailCacheSize,
              onTap: () {
                if (group.records.isEmpty) return;
                // 대표사진은 그리드 썸네일만 — 상세는 그룹 순서의 첫 사진부터
                GalleryDetailScreen.open(
                  context,
                  records: photos,
                  record: group.records.first,
                );
              },
            );
          },
        );
      },
    );
  }
}

class _GalleryGroupCard extends StatelessWidget {
  const _GalleryGroupCard({
    required this.group,
    required this.pc,
    required this.thumbnailCacheSize,
    required this.onTap,
  });

  final TargetGroup group;
  final bool pc;
  final int thumbnailCacheSize;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = pc ? PcDesign.text : _catalogColor(group.object.catalog);
    final photoUri = group.representativeRecord.galleryThumbnailUri;
    final image = Stack(
      fit: StackFit.expand,
      children: [
        if (photoUri != null && photoUri.isNotEmpty)
          AppFileImage(
            path: photoUri,
            fit: BoxFit.cover,
            memCacheWidth: thumbnailCacheSize,
            memCacheHeight: thumbnailCacheSize,
            filterQuality: FilterQuality.low,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const _PhotoPlaceholder(),
          )
        else
          const _PhotoPlaceholder(),
        if (group.photoCount > 1)
          Positioned(
            top: 8,
            right: 8,
            child: _CountBadge(count: group.photoCount, pc: pc),
          ),
        if (group.representativeRecord.isFavorite)
          Positioned(
            top: 8,
            left: 8,
            child: Icon(
              Icons.star,
              color: pc ? PcDesign.accent : Colors.amber,
              size: 20,
            ),
          ),
      ],
    );
    if (PcDesign.isMobileContent(context)) {
      final title = group.object.displayName;
      final name = group.object.displayCommonName;
      return MobilePhotoTile(
        key: ValueKey('mobile-gallery-tile-${group.object.id}'),
        image: image,
        title: title,
        subtitle: [
          if (name.isNotEmpty && name != title) name,
          '${group.photoCount}장',
        ].join(' · '),
        onTap: onTap,
      );
    }

    return Card(
      color: pc ? PcDesign.card : null,
      shape: pc
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.cardRadius),
              side: const BorderSide(color: PcDesign.border),
            )
          : null,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: image),
            Padding(
              padding: const EdgeInsets.all(AppTheme.spacingSm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.object.displayName,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    group.object.displayCommonName,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: pc ? PcDesign.muted : AppColors.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${group.photoCount}장',
                    style: TextStyle(
                      color: pc ? PcDesign.muted : AppColors.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count, required this.pc});

  final int count;
  final bool pc;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: pc ? PcDesign.secondary : Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          color: pc ? PcDesign.background : Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

class _PhotoPlaceholder extends StatelessWidget {
  const _PhotoPlaceholder();

  @override
  Widget build(BuildContext context) {
    final mobile = PcDesign.isMobileContent(context);
    return Container(
      color: mobile ? PcDesign.background : AppColors.background,
      child: Center(
        child: Icon(
          Icons.nights_stay_outlined,
          color: mobile ? PcDesign.muted : AppColors.textSecondary,
          size: 32,
        ),
      ),
    );
  }
}
