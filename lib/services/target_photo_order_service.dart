import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/models/gallery_observation_projection.dart';
import '../data/models/shooting_record.dart';

/// Local display order, shared by the catalog and the gallery. Records and
/// their remote identifiers are not rewritten by a move.
class TargetPhotoOrderService extends ChangeNotifier {
  TargetPhotoOrderService({
    Future<bool> Function(SharedPreferences, String, String)? writeOrder,
  }) : _writeOrder = writeOrder ?? _writePreference;

  static const _prefix = 'target_photo_order_v1:';
  final Future<bool> Function(SharedPreferences, String, String) _writeOrder;
  final _orders = <String, List<List<String>>>{};
  final _writing = <String>{};
  SharedPreferences? _preferences;
  Future<void>? _loading;
  int _revision = 0;

  int get revision => _revision;

  static Future<bool> _writePreference(
    SharedPreferences preferences,
    String key,
    String value,
  ) => preferences.setString(key, value);

  Future<void> load() async {
    if (_preferences != null) return;
    try {
      await (_loading ??= _read());
    } finally {
      _loading = null;
    }
  }

  Future<void> _read() async {
    final preferences = await SharedPreferences.getInstance();
    for (final key in preferences.getKeys().where(
      (k) => k.startsWith(_prefix),
    )) {
      try {
        final json = jsonDecode(preferences.getString(key)!);
        if (json is! List) continue;
        _orders[key.substring(_prefix.length)] = [
          for (final entry in json)
            if (entry is List) entry.whereType<String>().toList(),
        ];
      } on FormatException {
        // A corrupt local preference should not hide the photos.
      } on TypeError {
        // Ignore data of an unexpected preference type.
      }
    }
    _preferences = preferences;
  }

  static bool hasPhoto(ShootingRecord record) =>
      record.photoUri?.isNotEmpty == true;

  static Iterable<String> _keys(ShootingRecord record) sync* {
    yield record.id;
    final backendId = record.backendRecordId;
    if (backendId != null && backendId.isNotEmpty) {
      final remoteKey = GalleryObservationProjection.remoteLocalId(backendId);
      if (remoteKey != record.id) yield remoteKey;
    }
  }

  /// The caller supplies the existing default order. Unknown photos are
  /// appended in that order; absent photos never occupy a visible position.
  List<ShootingRecord> apply(
    String targetId,
    List<ShootingRecord> defaultOrder,
  ) {
    final saved = _orders[targetId];
    if (saved == null) return defaultOrder;
    final ranks = <String, int>{};
    for (final (index, keys) in saved.indexed) {
      for (final key in keys) {
        ranks.putIfAbsent(key, () => index);
      }
    }
    int rankFor(ShootingRecord photo) {
      var priority = saved.length;
      for (final key in _keys(photo)) {
        final rank = ranks[key];
        if (rank != null && rank < priority) priority = rank;
      }
      return priority;
    }

    final ordered =
        [
          for (final (index, photo) in defaultOrder.indexed)
            if (hasPhoto(photo))
              (index: index, photo: photo, rank: rankFor(photo)),
        ]..sort((a, b) {
          final cmp = a.rank.compareTo(b.rank);
          return cmp != 0 ? cmp : a.index.compareTo(b.index);
        });
    var index = 0;
    return [
      for (final record in defaultOrder)
        if (hasPhoto(record)) ordered[index++].photo else record,
    ];
  }

  Future<void> save(String targetId, List<ShootingRecord> orderedPhotos) async {
    if (!_writing.add(targetId)) {
      throw StateError('A photo order update is already in progress.');
    }
    try {
      await load();
      final saved = [
        for (final record in orderedPhotos.where(hasPhoto))
          _keys(record).toList(),
      ];
      final preferences = _preferences!;
      try {
        if (!await _writeOrder(
          preferences,
          '$_prefix$targetId',
          jsonEncode(saved),
        )) {
          throw StateError('Could not save the photo order.');
        }
      } catch (_) {
        // Legacy preferences update their memory cache before writing to disk.
        // Refresh it so a subsequent reader does not see the rejected order.
        try {
          await preferences.reload();
        } catch (_) {
          // The last committed in-memory order is still available below.
        }
        rethrow;
      }
      _orders[targetId] = saved;
      _revision++;
      notifyListeners();
    } finally {
      _writing.remove(targetId);
    }
  }
}
