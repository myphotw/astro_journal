import 'dart:convert';

import '../data/datasources/astro_filter_local_datasource.dart';
import '../data/datasources/equipment_local_datasource.dart';
import '../data/models/astro_filter.dart';
import '../data/models/backend_upload_result.dart';
import '../data/models/sync_outbox_item.dart';
import '../data/models/tc_backend_change.dart';
import '../data/repositories/sync_outbox_repository.dart';
import 'tc_backend_equipment_service.dart';
import 'tc_backend_filter_service.dart';
import 'tc_backend_sync_gate.dart';

/// Filter-specific commands, invoked by the existing push and pull runners.
/// No independent cursor, outbox, or recurring worker.
class AstroFilterSyncHandler {
  AstroFilterSyncHandler({required this.remote, required this.local,
    required this.equipment, required this.equipmentRemote, required this.outbox,
    required this.syncGate});

  final TcBackendFilterService remote;
  final AstroFilterLocalDataSource local;
  final EquipmentLocalDataSource equipment;
  final EquipmentRemoteApi equipmentRemote;
  final SyncOutboxRepository outbox;
  final TcBackendSyncGate syncGate;
  Future<void>? _bootstrap;

  Future<void> bootstrap() {
    final running = _bootstrap;
    if (running != null) return running;
    return _bootstrap = syncGate.runExclusive(_bootstrapOnce).whenComplete(() => _bootstrap = null);
  }

  Future<void> _bootstrapOnce() async {
    if (await local.isBootstrapped()) return;
    final resources = <AstroFilterResource>[...(await remote.listExternal())];
    for (final parent in await equipmentRemote.list()) {
      final id = parent.equipment.id;
      try {
        final builtIns = await remote.listBuiltIn(id);
        final links = await remote.listLinks(id);
        if ([...builtIns, ...links].any((item) => item.equipmentId != id.toLowerCase())) {
          throw const FormatException('Filter list returned a different equipment ID.');
        }
        resources.addAll(builtIns);
        resources.addAll(links);
      } on FilterRemoteException catch (error) {
        if (error.statusCode != 404) rethrow;
        // A parent can be deleted between the equipment and child lists.
        // A missing child endpoint for a still-present parent is not success.
        try {
          await equipmentRemote.get(id);
        } on EquipmentRemoteException catch (parentError) {
          if (parentError.type == EquipmentRemoteErrorType.notFound) continue;
          rethrow;
        }
        throw error;
      }
    }

    final listed = {for (final resource in resources) (resource.kind, resource.id)};
    final missing = <AstroFilterResource>[];
    // Reconcile active cache rows absent from a new snapshot, e.g. after a
    // capture reset reuses a newer common cursor. Lists omit tombstones.
    for (final cached in await local.activeResources()) {
      if (listed.contains((cached.kind, cached.id))) continue;
      try {
        resources.add(await remote.getResource(cached.kind, cached.id));
      } on FilterRemoteException catch (error) {
        if (error.statusCode != 404) rethrow;
        missing.add(cached);
      }
    }
    await local.applyBootstrap(resources, missing: missing);
  }

  /// The caller already holds the common synchronization gate.
  Future<void> applyChange(TcBackendChange change, AstroFilterResourceKind kind) async {
    final id = parseAstroFilterId({'id': change.resourceId}, 'id');
    final revision = filterRevision({'revision': change.revision}, 'revision');
    if (change.tombstone || change.operation == TcBackendChangeOperation.delete) {
      await local.applyTombstone(kind, id, revision, change.deletedAt);
      return;
    }
    if ((await local.revision(kind, id) ?? 0) >= revision) return;
    try {
      final resource = await remote.getResource(kind, id);
      if (resource.revision < revision) {
        throw const FormatException('Filter detail is older than its feed event.');
      }
      await local.applyResource(resource);
    } on FilterRemoteException catch (error) {
      if (error.statusCode != 404 || kind != AstroFilterResourceKind.external) rethrow;
      // The external GET hides deleted rows; the later DELETE event carries
      // the canonical deletion revision. Do not fabricate it here.
      final known = await local.revision(kind, id);
      if (known != null) await local.applyTombstone(kind, id, known, null);
    }
  }

  /// Uses the common runner's retry/error policy for safe retryable writes.
  Future<void> push(SyncOutboxItem snapshot) async {
    final item = await local.readOperation(snapshot.operationId);
    if (item == null || item.state == SyncOutboxState.synced || item.state == SyncOutboxState.cancelled) return;
    final mutation = AstroFilterMutation.fromJson(item.payload);
    if (item.lastError?.startsWith('filter_review|') == true) return;
    if (await local.hasEarlierMutation(item, mutation)) return;
    final equipmentId = mutation.equipmentId;
    if (equipmentId != null) {
      if (await equipment.getById(equipmentId) == null) {
        await _review(item, 'EQUIPMENT_REMOVED');
        return;
      }
      // Equipment's own outbox runs first; wait until the reference exists.
      if (!await equipment.isServerBacked(equipmentId)) return;
    }
    if (mutation.nonIdempotentCreate) {
      if (item.state == SyncOutboxState.processing) {
        await _review(item, 'CREATE_OUTCOME_UNKNOWN');
        return;
      }
      // A process death after sending the POST is also an ambiguous result.
      await outbox.updateState(item.operationId, SyncOutboxState.processing);
    }
    try {
      final result = await remote.mutate(mutation);
      await local.commitMutation(item, mutation, id: result.id, revision: result.revision,
        deletedAt: result.deletedAt, resource: result.resource);
    } on FilterRemoteException catch (error) {
      if (mutation.nonIdempotentCreate && error.type.isRetryable) {
        await _review(item, 'CREATE_OUTCOME_UNKNOWN');
        return;
      }
      if (error.statusCode == 409) {
        await _saveConflict(item, mutation, error);
        return;
      }
      rethrow;
    } on FormatException {
      if (mutation.nonIdempotentCreate) {
        await _review(item, 'CREATE_OUTCOME_UNKNOWN');
        return;
      }
      rethrow;
    }
  }

  Future<void> _saveConflict(SyncOutboxItem item, AstroFilterMutation mutation,
      FilterRemoteException error) async {
    AstroFilterResource? canonical;
    final id = mutation.id ?? error.resourceId;
    if (id != null) {
      try {
        canonical = await remote.getResource(mutation.kind, id);
        await local.applyResource(canonical);
      } on FilterRemoteException {
        // Keep the conflict even when current server data is unavailable.
      } on FormatException {
        // A malformed snapshot cannot replace the local canonical cache.
      }
    }
    await outbox.patch(item.operationId, {'payload_json': jsonEncode({
      ...item.payload, 'conflict_code': error.code ?? 'CONFLICT',
      if (error.currentRevision != null) 'current_revision': error.currentRevision,
      if (canonical != null) 'conflict_snapshot': canonical.toJson(),
    })});
    await _review(item, error.code ?? 'CONFLICT');
  }

  Future<void> _review(SyncOutboxItem item, String code) => outbox.updateState(
    item.operationId, SyncOutboxState.failed, error: 'filter_review|$code');
}
