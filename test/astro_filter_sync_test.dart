import 'dart:convert';

import 'package:astro_journal/core/constants/database_constants.dart';
import 'package:astro_journal/core/constants/equipment_kind.dart';
import 'package:astro_journal/core/constants/equipment_purpose.dart';
import 'package:astro_journal/data/database/app_database.dart';
import 'package:astro_journal/data/datasources/astro_filter_local_datasource.dart';
import 'package:astro_journal/data/datasources/equipment_local_datasource.dart';
import 'package:astro_journal/data/models/astro_filter.dart';
import 'package:astro_journal/data/models/equipment.dart';
import 'package:astro_journal/data/models/equipment_remote.dart';
import 'package:astro_journal/data/models/sync_outbox_item.dart';
import 'package:astro_journal/data/models/tc_backend_change.dart';
import 'package:astro_journal/data/repositories/astro_filter_repository.dart';
import 'package:astro_journal/data/repositories/sync_outbox_repository_impl.dart';
import 'package:astro_journal/services/astro_filter_sync_handler.dart';
import 'package:astro_journal/services/tc_backend_auth_service.dart';
import 'package:astro_journal/services/tc_backend_equipment_service.dart';
import 'package:astro_journal/services/tc_backend_filter_service.dart';
import 'package:astro_journal/services/tc_backend_settings_service.dart';
import 'package:astro_journal/services/tc_backend_sync_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _equipmentId = '00000000-0000-4000-8000-000000000001';
const _externalId = '00000000-0000-4000-8000-000000000002';
const _builtInId = '00000000-0000-4000-8000-000000000003';
const _linkId = '00000000-0000-4000-8000-000000000004';
final _date = DateTime.utc(2026, 12, 3);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  late Database db;
  late AstroFilterLocalDataSource local;
  late EquipmentLocalDataSource equipment;
  late SyncOutboxRepositoryImpl outbox;
  late TcBackendSettingsService settings;
  late EquipmentRemoteAggregate parent;

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    // Exercise v36 -> v37 without touching any installed application database.
    await AppDatabase.createForTest(db, 36);
    equipment = EquipmentLocalDataSource(database: db);
    parent = EquipmentRemoteAggregate(
      equipment: const Equipment(id: _equipmentId, name: 'Camera',
        kind: EquipmentKind.smartTelescope, purpose: EquipmentPurpose.imaging),
      revision: 1, createdAt: _date, updatedAt: _date,
    );
    await equipment.applyRemoteAggregate(parent);
    await AppDatabase.migrateForTest(db, 36, DatabaseConstants.databaseVersion);
    addTearDown(db.close);
    local = AstroFilterLocalDataSource(database: db);
    outbox = SyncOutboxRepositoryImpl(database: db);
    SharedPreferences.setMockInitialValues({});
    settings = TcBackendSettingsService();
    await settings.save(const TcBackendSettings(baseUrl: 'https://backend.test', enabled: true));
  });

  AstroFilterSyncHandler handler(MockClient client) => AstroFilterSyncHandler(
    remote: TcBackendFilterService(settings: settings,
      authHeaders: TcBackendAuthHeaders(const EmptyTcBackendTokenStore()), client: client),
    local: local, equipment: equipment, equipmentRemote: _EquipmentApi(parent),
    outbox: outbox, syncGate: TcBackendSyncGate(),
  );

  test('active bootstrap and external tombstones preserve independent links and built-ins', () async {
    final sync = handler(MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/external-filters')) return _json([_external()]);
      if (path.endsWith('/built-in-filters')) return _json([_builtIn()]);
      if (path.endsWith('/external-filter-links')) return _json([_link()]);
      throw StateError('Unexpected request: $path');
    }));
    await sync.bootstrap();
    expect(await local.isBootstrapped(), isTrue);
    expect((await equipment.getById(_equipmentId))?.name, 'Camera');
    expect((await local.listAvailable(_equipmentId)).map((item) => item.type.wireValue),
      ['IR-cut', 'Hα/OIII']);
    const delete = TcBackendChange(resourceType: 'ExternalFilter', resourceId: _externalId,
      operation: TcBackendChangeOperation.delete, revision: 2, tombstone: true);
    await sync.applyChange(delete, AstroFilterResourceKind.external);
    await sync.applyChange(delete, AstroFilterResourceKind.external);
    await local.applyResource(ExternalFilter.fromJson(_external()));
    expect((await local.listAvailable(_equipmentId)).single.filterId, _builtInId);
    expect((await local.listLinks(_equipmentId, includeDeleted: true)).single.isDeleted, isTrue);
    expect((await local.get(AstroFilterResourceKind.external, _externalId))?.revision, 2);
  });

  test('shared outbox preserves the child create key across retries and replays', () async {
    final headers = <String?>[];
    final sync = handler(MockClient((request) async {
      headers.add(request.headers['idempotency-key']);
      expect(request.url.path, endsWith('/$_equipmentId/built-in-filters'));
      expect(jsonDecode(request.body), {'filter_type': 'IR-cut', 'product_name': 'Glass'});
      if (headers.length == 1) throw http.ClientException('Connection interrupted');
      return _json(_builtIn(), 201);
    }));
    final repo = AstroFilterRepository(local, outbox, remote: sync.remote, schedulePush: () {});
    final operation = await repo.enqueue(AstroFilterMutation(kind: AstroFilterResourceKind.builtIn,
      action: AstroFilterAction.create, equipmentId: _equipmentId,
      type: AstroFilterType.infraredCut, productName: 'Glass'));
    await expectLater(sync.push((await repo.operation(operation))!), throwsA(isA<FilterRemoteException>()));
    await sync.push((await repo.operation(operation))!);
    expect(headers, [operation, operation]);
    expect((await repo.operation(operation))?.state, SyncOutboxState.synced);
    expect((await repo.listBuiltIn(_equipmentId)).single.id, _builtInId);
  });

  test('ambiguous master create is never retried even by retry-all', () async {
    var requests = 0;
    final sync = handler(MockClient((request) async {
      requests++;
      expect(request.headers.containsKey('idempotency-key'), isFalse);
      throw http.ClientException('Response lost');
    }));
    final repo = AstroFilterRepository(local, outbox, remote: sync.remote, schedulePush: () {});
    final operation = await repo.enqueue(AstroFilterMutation(kind: AstroFilterResourceKind.external,
      action: AstroFilterAction.create, type: AstroFilterType.sulfurIIOxygenIII,
      productName: 'SO 7nm'));
    await sync.push((await repo.operation(operation))!);
    await outbox.retryAllFailed();
    final item = (await repo.operation(operation))!;
    expect(item.state, SyncOutboxState.failed);
    expect(item.lastError, 'filter_review|CREATE_OUTCOME_UNKNOWN');
    await sync.push(item);
    expect(requests, 1);
  });

  test('only a preceding successful local PATCH rebases a queued revision', () async {
    await local.applyResource(ExternalFilter.fromJson(_external()));
    var patches = 0;
    final sync = handler(MockClient((request) async {
      if (request.method == 'GET') {
        return _json({..._external(), 'revision': 3, 'product_name': 'Server change'});
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      patches++;
      expect(body['expected_revision'], patches);
      if (patches == 1) {
        return _json({..._external(), 'revision': 2, 'product_name': 'First edit'});
      }
      return _json({'detail': {'code': 'REVISION_CONFLICT', 'current_revision': 3}}, 409);
    }));
    final repo = AstroFilterRepository(local, outbox, remote: sync.remote, schedulePush: () {});
    Future<String> edit(String name) => repo.enqueue(AstroFilterMutation(
      kind: AstroFilterResourceKind.external, action: AstroFilterAction.update,
      id: _externalId, expectedRevision: 1, productName: name));
    final first = await edit('First edit');
    final second = await edit('Second edit');
    await sync.push((await repo.operation(first))!);
    await sync.push((await repo.operation(second))!);
    await outbox.retryAllFailed();
    final item = (await repo.operation(second))!;
    expect(item.payload['expected_revision'], 2);
    expect(item.payload['product_name'], 'Second edit');
    expect(item.payload['conflict_snapshot']['revision'], 3);
    expect(item.state, SyncOutboxState.failed);
    expect((await repo.listExternal()).single.productName, 'Server change');
  });
}

class _EquipmentApi extends Fake implements EquipmentRemoteApi {
  _EquipmentApi(this.parent);
  final EquipmentRemoteAggregate parent;
  @override
  Future<List<EquipmentRemoteAggregate>> list() async => [parent];
}

http.Response _json(Object value, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), status);

Map<String, Object?> _row(String id) => {'id': id, 'revision': 1,
  'created_at': _date.toIso8601String(), 'updated_at': _date.toIso8601String(), 'deleted_at': null};
Map<String, Object?> _external() => {..._row(_externalId), 'filter_type': 'Hα/OIII', 'product_name': 'HO 7nm'};
Map<String, Object?> _builtIn() => {..._row(_builtInId), 'equipment_id': _equipmentId, 'filter_type': 'IR-cut', 'product_name': 'Glass'};
Map<String, Object?> _link() => {..._row(_linkId), 'equipment_id': _equipmentId, 'external_filter_id': _externalId};
