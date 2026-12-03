import 'package:uuid/uuid.dart';

import '../../services/tc_backend_filter_service.dart';

import '../datasources/astro_filter_local_datasource.dart';
import '../models/astro_filter.dart';
import '../models/sync_outbox_item.dart';
import 'sync_outbox_repository.dart';

/// Canonical reads are offline-capable. Mutations return an operation UUID,
/// not a provisional filter ID; the server response supplies resource IDs.
class AstroFilterRepository {
  AstroFilterRepository(this._local, this._outbox, {required this.remote, required this.schedulePush});

  final AstroFilterLocalDataSource _local;
  final SyncOutboxRepository _outbox;
  final TcBackendFilterService remote;
  final void Function() schedulePush;

  Future<List<ExternalFilter>> listExternal({bool includeDeleted = false}) =>
      _local.listExternal(includeDeleted: includeDeleted);
  Future<List<EquipmentBuiltInFilter>> listBuiltIn(String equipmentId, {bool includeDeleted = false}) =>
      _local.listBuiltIn(equipmentId, includeDeleted: includeDeleted);
  Future<List<EquipmentExternalFilterLink>> listLinks(String equipmentId, {bool includeDeleted = false}) =>
      _local.listLinks(equipmentId, includeDeleted: includeDeleted);
  Future<List<AvailableEquipmentFilter>> listAvailable(String equipmentId) => _local.listAvailable(equipmentId);
  /// Server projection for online consumers; it has no revisions and must not
  /// be projected back into the entity cache as if it were canonical rows.
  Future<List<AvailableEquipmentFilter>> listAvailableFromServer(String equipmentId) => remote.listAvailable(equipmentId);
  Future<AstroFilterResource?> get(AstroFilterResourceKind kind, String id) => _local.get(kind, id);
  Future<SyncOutboxItem?> operation(String operationId) => _local.readOperation(operationId);
  Future<List<SyncOutboxItem>> pendingOperations() => _local.pendingOperations();
  Future<bool> isBootstrapped() => _local.isBootstrapped();

  Future<String> enqueue(AstroFilterMutation mutation) async {
    final operationId = const Uuid().v4();
    final payload = <String, dynamic>{...mutation.toJson()};
    for (final field in ['resource_id', 'equipment_id', 'external_filter_id']) {
      final id = payload[field];
      if (id is String) payload[field] = id.toLowerCase();
    }
    if (mutation.action == AstroFilterAction.create && !mutation.nonIdempotentCreate) {
      // Reuse this queued command's identity on every retry and restart.
      payload['idempotency_key'] = operationId;
    }
    await _outbox.create(SyncOutboxItem(
      operationId: operationId, operationType: SyncOperationType.filterMutation,
      payload: payload,
    ));
    schedulePush();
    return operationId;
  }

  /// Allows a caller to discard a blocked draft after checking canonical data.
  /// A disputed external create must not be submitted a second time implicitly.
  Future<bool> discardFailed(String operationId) async {
    final discarded = await _local.discardFailed(operationId);
    if (discarded) schedulePush();
    return discarded;
  }
}
