import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../core/constants/database_constants.dart';
import '../database/app_database.dart';
import '../models/astro_filter.dart';
import '../models/sync_outbox_item.dart';

class AstroFilterLocalDataSource {
  AstroFilterLocalDataSource({this.database});

  final Database? database;
  Future<Database> get _db => AppDatabase.resolve(database);
  static const _table = DatabaseConstants.tableFilterResources;
  static const _outbox = DatabaseConstants.tableSyncOutbox;
  static const _bootstrapKey = 'astro:filters:bootstrap:v1';
  static const _scope = "operation_type='FILTER_MUTATION'";

  Future<List<ExternalFilter>> listExternal({bool includeDeleted = false}) async =>
      (await _list(AstroFilterResourceKind.external, includeDeleted: includeDeleted)).cast<ExternalFilter>();

  Future<List<EquipmentBuiltInFilter>> listBuiltIn(String equipmentId, {bool includeDeleted = false}) async =>
      (await _list(AstroFilterResourceKind.builtIn, equipmentId: equipmentId, includeDeleted: includeDeleted)).cast<EquipmentBuiltInFilter>();

  Future<List<EquipmentExternalFilterLink>> listLinks(String equipmentId, {bool includeDeleted = false}) async =>
      (await _list(AstroFilterResourceKind.link, equipmentId: equipmentId, includeDeleted: includeDeleted)).cast<EquipmentExternalFilterLink>();

  Future<List<AstroFilterResource>> _list(AstroFilterResourceKind kind, {
    String? equipmentId, required bool includeDeleted,
  }) async {
    final conditions = <String>['resource_type = ?', 'payload_json IS NOT NULL'];
    if (equipmentId != null) conditions.add('equipment_id = ?');
    if (!includeDeleted) {
      conditions.add('is_deleted = 0');
      if (equipmentId != null) {
        conditions.add('EXISTS (SELECT 1 FROM ${DatabaseConstants.tableEquipment} e '
          'WHERE e.id = $_table.equipment_id)');
      }
      if (kind == AstroFilterResourceKind.link) {
        conditions.add("EXISTS (SELECT 1 FROM $_table master WHERE master.resource_type = 'ExternalFilter' "
          'AND master.resource_id = $_table.external_filter_id AND master.is_deleted = 0)');
      }
    }
    final rows = await (await _db).query(_table,
      where: conditions.join(' AND '),
      whereArgs: [kind.feedValue, if (equipmentId != null) equipmentId.toLowerCase()],
      orderBy: 'resource_id',
    );
    return rows.map((row) => _decode(kind, row)).toList(growable: false);
  }

  Future<AstroFilterResource?> get(AstroFilterResourceKind kind, String id) async {
    final row = await _row(await _db, kind, id.toLowerCase());
    return row?['payload_json'] == null ? null : _decode(kind, row!);
  }

  Future<int?> revision(AstroFilterResourceKind kind, String id) async =>
      (await _row(await _db, kind, id.toLowerCase()))?['revision'] as int?;

  Future<List<AvailableEquipmentFilter>> listAvailable(String equipmentId) async {
    final rows = await (await _db).rawQuery('''
      SELECT item.resource_type, item.resource_id, item.payload_json,
             item.revision, item.is_deleted, item.deleted_at,
             master.payload_json AS master_payload
      FROM $_table item
      INNER JOIN ${DatabaseConstants.tableEquipment} equipment
        ON equipment.id = item.equipment_id AND equipment.is_active = 1
      LEFT JOIN $_table master ON master.resource_type = 'ExternalFilter'
        AND master.resource_id = item.external_filter_id AND master.is_deleted = 0
      WHERE item.equipment_id = ? AND item.is_deleted = 0
        AND (item.resource_type = 'EquipmentBuiltInFilter' OR master.payload_json IS NOT NULL)
      ORDER BY item.resource_type, item.resource_id
    ''', [equipmentId.toLowerCase()]);
    return rows.map((row) {
      if (row['resource_type'] == AstroFilterResourceKind.builtIn.feedValue) {
        final filter = _decode(AstroFilterResourceKind.builtIn, row) as EquipmentBuiltInFilter;
        return AvailableEquipmentFilter(source: AvailableFilterSource.builtIn,
          filterId: filter.id, type: filter.type, productName: filter.productName);
      }
      final master = ExternalFilter.fromJson(jsonDecode(row['master_payload'] as String) as Map<String, dynamic>);
      return AvailableEquipmentFilter(source: AvailableFilterSource.external,
        filterId: master.id, linkId: row['resource_id'] as String,
        type: master.type, productName: master.productName);
    }).toList(growable: false);
  }

  Future<bool> isBootstrapped() async => (await (await _db).query(
    DatabaseConstants.tableGalleryCache, columns: ['cache_key'],
    where: 'cache_key = ?', whereArgs: [_bootstrapKey], limit: 1,
  )).isNotEmpty;

  Future<List<AstroFilterResource>> activeResources() async {
    final rows = await (await _db).query(_table,
      where: 'is_deleted = 0 AND payload_json IS NOT NULL');
    return rows.map((row) => _decode(
      AstroFilterResourceKind.fromFeed(row['resource_type'] as String)!, row,
    )).toList(growable: false);
  }

  /// Never replace all rows from lists that exclude tombstones. A lower/equal
  /// revision snapshot must not overwrite a feed event already applied.
  Future<void> applyBootstrap(List<AstroFilterResource> resources, {
    List<AstroFilterResource> missing = const [],
  }) async {
    await (await _db).transaction((txn) async {
      for (final resource in resources) {
        await _merge(txn, resource.kind, resource.id, resource.revision,
          deleted: resource.isDeleted, deletedAt: resource.deletedAt, resource: resource);
      }
      for (final resource in missing) {
        await _merge(txn, resource.kind, resource.id, resource.revision, deleted: true);
      }
      await txn.insert(DatabaseConstants.tableGalleryCache, {
        'cache_key': _bootstrapKey, 'payload_json': '{}',
        'cached_at': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<void> applyResource(AstroFilterResource resource) async {
    await (await _db).transaction((txn) => _merge(txn,
      resource.kind, resource.id, resource.revision, deleted: resource.isDeleted,
      deletedAt: resource.deletedAt, resource: resource));
  }

  Future<void> applyTombstone(AstroFilterResourceKind kind, String id,
      int revision, DateTime? deletedAt) async {
    await (await _db).transaction((txn) => _merge(txn,
      kind, id.toLowerCase(), revision, deleted: true, deletedAt: deletedAt));
  }

  Future<SyncOutboxItem?> readOperation(String operationId) async {
    final rows = await (await _db).query(_outbox, where: '$_scope AND operation_id = ?',
      whereArgs: [operationId], limit: 1);
    return rows.isEmpty ? null : SyncOutboxItem.fromMap(rows.single);
  }

  Future<List<SyncOutboxItem>> pendingOperations() async {
    final rows = await (await _db).query(_outbox,
      where: "$_scope AND state NOT IN ('SYNCED','CANCELLED')", orderBy: 'id');
    return rows.map(SyncOutboxItem.fromMap).toList(growable: false);
  }

  Future<bool> hasQueuedOperations() async => (await (await _db).query(
    _outbox, columns: ['id'], where: "$_scope AND state='QUEUED'", limit: 1,
  )).isNotEmpty;

  Future<bool> discardFailed(String operationId) async => (await (await _db).update(
    _outbox, {'state': 'CANCELLED', 'updated_at': DateTime.now().toUtc().toIso8601String()},
    where: "$_scope AND operation_id = ? AND state = 'FAILED'", whereArgs: [operationId],
  )) == 1;

  Future<bool> hasEarlierMutation(SyncOutboxItem item, AstroFilterMutation mutation) async {
    if (mutation.id == null || item.id == null) return false;
    final earlier = await (await _db).query(_outbox, columns: ['payload_json'],
      where: "$_scope AND id < ? AND state NOT IN ('SYNCED','CANCELLED')", whereArgs: [item.id]);
    return earlier.any((row) => _sameIdentity(_payload(row), mutation));
  }

  Future<void> commitMutation(SyncOutboxItem item, AstroFilterMutation mutation, {
    required String id, required int revision, required DateTime? deletedAt,
    required AstroFilterResource? resource,
  }) async {
    await (await _db).transaction((txn) async {
      final deleted = mutation.action == AstroFilterAction.delete;
      await _merge(txn, mutation.kind, id, revision, deleted: deleted,
        deletedAt: deletedAt, resource: resource);
      final now = DateTime.now().toUtc().toIso8601String();
      if (mutation.action == AstroFilterAction.update &&
          revision == mutation.expectedRevision! + 1) {
        final pending = await txn.query(_outbox, columns: ['id', 'payload_json'],
          where: "$_scope AND id > ? AND state='QUEUED'", whereArgs: [item.id]);
        for (final row in pending) {
          final payload = _payload(row);
          if (_sameIdentity(payload, mutation) &&
              payload['expected_revision'] == mutation.expectedRevision) {
            payload['expected_revision'] = revision;
            await txn.update(_outbox, {'payload_json': jsonEncode(payload), 'updated_at': now},
              where: 'id = ?', whereArgs: [row['id']]);
          }
        }
      }
      await txn.update(_outbox, {
        'state': 'SYNCED', 'last_error': null, 'next_retry_at': null,
        'updated_at': now, 'completed_at': now,
        'payload_json': jsonEncode({...item.payload, 'result_id': id, 'result_revision': revision}),
      }, where: '$_scope AND operation_id = ?', whereArgs: [item.operationId]);
    });
  }

  Future<Map<String, Object?>?> _row(DatabaseExecutor db, AstroFilterResourceKind kind, String id) async {
    final rows = await db.query(_table,
      where: 'resource_type = ? AND resource_id = ?', whereArgs: [kind.feedValue, id], limit: 1);
    return rows.isEmpty ? null : rows.single;
  }

  Future<void> _merge(DatabaseExecutor db, AstroFilterResourceKind kind, String id,
      int revision, {required bool deleted, DateTime? deletedAt, AstroFilterResource? resource}) async {
    final previous = await _row(db, kind, id);
    final oldRevision = previous?['revision'] as int?;
    final wasDeleted = previous?['is_deleted'] == 1;
    if (oldRevision != null && (oldRevision > revision || (wasDeleted && !deleted))) return;
    if (oldRevision == revision && wasDeleted == deleted &&
        previous?['payload_json'] != null && (deletedAt == null || previous?['deleted_at'] != null)) return;
    await db.insert(_table, {
      'resource_type': kind.feedValue, 'resource_id': id,
      'equipment_id': resource?.equipmentId ?? previous?['equipment_id'],
      'external_filter_id': resource?.externalFilterId ?? previous?['external_filter_id'],
      'revision': revision, 'is_deleted': deleted ? 1 : 0,
      'deleted_at': deletedAt?.toUtc().toIso8601String() ?? previous?['deleted_at'],
      'payload_json': resource == null ? (previous?['payload_json']) : jsonEncode(resource.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    if (kind == AstroFilterResourceKind.external && deleted) {
      // Suppress every known link in the same local transaction. The link's
      // own feed tombstone will advance its revision (never guess it here).
      await db.update(_table, {
        'is_deleted': 1,
        if (deletedAt != null) 'deleted_at': deletedAt.toUtc().toIso8601String(),
      }, where: "resource_type = 'EquipmentExternalFilterLink' AND external_filter_id = ? AND is_deleted = 0",
        whereArgs: [id]);
    }
  }

  AstroFilterResource _decode(AstroFilterResourceKind kind, Map<String, Object?> row) =>
      AstroFilterResource.decode(kind, {..._payload(row),
        'revision': row['revision'], 'deleted_at': row['deleted_at'], 'is_deleted': row['is_deleted'] == 1});

  Map<String, dynamic> _payload(Map<String, Object?> row) =>
      jsonDecode(row['payload_json'] as String) as Map<String, dynamic>;

  bool _sameIdentity(Map<String, dynamic> payload, AstroFilterMutation mutation) =>
      payload['resource_type'] == mutation.kind.feedValue &&
      payload['resource_id'] == mutation.id?.toLowerCase();
}
