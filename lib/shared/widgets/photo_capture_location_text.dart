import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models/observation_site.dart';
import '../../data/repositories/observation_site_repository.dart';
import '../../services/photo_capture_location.dart';

/// Displays only the saved values, without resolving or updating the place.
class PhotoCaptureLocationText extends StatelessWidget {
  const PhotoCaptureLocationText({super.key, this.locationName, this.address});

  final String? locationName;
  final String? address;

  @override
  Widget build(BuildContext context) {
    final name = locationName?.trim() ?? '';
    final placeAddress = address?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (name.isNotEmpty) Text('관측지: $name'),
        if (placeAddress.isNotEmpty) Text('주소: $placeAddress'),
        if (name.isEmpty && placeAddress.isEmpty) const Text('위치 없음'),
      ],
    );
  }
}

/// A common editor. The address comes from a selected or already saved site.
class PhotoCaptureLocationFields extends StatefulWidget {
  const PhotoCaptureLocationFields({
    super.key,
    required this.latitude,
    required this.longitude,
    required this.address,
    required this.locationName,
    this.onSelectSite,
  });

  final TextEditingController latitude;
  final TextEditingController longitude;
  final TextEditingController address;
  final TextEditingController locationName;
  final VoidCallback? onSelectSite;

  @override
  State<PhotoCaptureLocationFields> createState() =>
      _PhotoCaptureLocationFieldsState();
}

class _PhotoCaptureLocationFieldsState
    extends State<PhotoCaptureLocationFields> {
  Future<List<ObservationSite>>? _sites;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sites ??= _load(context.read<ObservationSiteRepository?>());
  }

  Future<List<ObservationSite>> _load(
    ObservationSiteRepository? repository,
  ) async {
    try {
      final sites = await repository?.list() ?? const <ObservationSite>[];
      return sites.where((site) => site.deletedAt == null).toList();
    } catch (_) {
      return const [];
    }
  }

  void _apply(PhotoCaptureLocation location) {
    widget.locationName.text = location.name ?? '';
    widget.address.text = location.address ?? '';
    widget.latitude.text = location.latitude?.toString() ?? '';
    widget.longitude.text = location.longitude?.toString() ?? '';
    widget.onSelectSite?.call();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FutureBuilder<List<ObservationSite>>(
        future: _sites,
        builder: (context, snapshot) => MenuAnchor(
          menuChildren: [
            for (final site in snapshot.data ?? const <ObservationSite>[])
              MenuItemButton(
                key: ValueKey('capture-site-${site.id}'),
                leadingIcon: site.isFavorite
                    ? const Icon(Icons.star, size: 16)
                    : null,
                onPressed: () => _apply(PhotoCaptureLocation.fromSite(site)),
                child: Text(site.name),
              ),
            MenuItemButton(
              onPressed: () => _apply(const PhotoCaptureLocation()),
              child: const Text('촬영 장소 지우기'),
            ),
          ],
          builder: (context, controller, _) => OutlinedButton.icon(
            key: const Key('capture-site-menu'),
            onPressed: controller.isOpen ? controller.close : controller.open,
            icon: const Icon(Icons.place_outlined),
            label: const Text('저장 관측지 선택'),
          ),
        ),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: widget.locationName,
        decoration: const InputDecoration(labelText: '관측지명'),
      ),
      ValueListenableBuilder(
        valueListenable: widget.address,
        builder: (context, value, _) {
          if (value.text.trim().isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('주소: ${value.text}'),
          );
        },
      ),
      Row(
        children: [
          Expanded(child: _coordinate(widget.latitude, '위도')),
          const SizedBox(width: 12),
          Expanded(child: _coordinate(widget.longitude, '경도')),
        ],
      ),
    ],
  );

  Widget _coordinate(TextEditingController controller, String label) =>
      TextField(
        controller: controller,
        decoration: InputDecoration(labelText: label),
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
      );
}
