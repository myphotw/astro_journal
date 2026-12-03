import 'package:astro_journal/core/constants/equipment_kind.dart';
import 'package:astro_journal/core/constants/equipment_purpose.dart';
import 'package:astro_journal/data/models/astro_filter.dart';
import 'package:astro_journal/data/models/equipment.dart';
import 'package:astro_journal/data/models/equipment_remote.dart';
import 'package:astro_journal/data/models/sync_outbox_item.dart';
import 'package:astro_journal/data/repositories/astro_filter_repository.dart';
import 'package:astro_journal/data/repositories/equipment_repository.dart';
import 'package:astro_journal/features/settings/view/equipment_list_screen.dart';
import 'package:astro_journal/features/settings/view/external_filter_management_screen.dart';
import 'package:astro_journal/features/settings/view/settings_screen.dart';
import 'package:astro_journal/features/settings/viewmodel/equipment_view_model.dart';
import 'package:astro_journal/features/settings/viewmodel/settings_view_model.dart';
import 'package:astro_journal/features/settings/widgets/equipment_filter_management.dart';
import 'package:astro_journal/services/tc_backend_equipment_service.dart';
import 'package:astro_journal/services/tc_backend_filter_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const _equipmentId = '00000000-0000-4000-8000-000000000001';
const _masterId = '10000000-0000-4000-8000-000000000002';
const _linkId = '00000000-0000-4000-8000-000000000003';
const _otherMasterId = '20000000-0000-4000-8000-000000000004';

void main() {
  testWidgets('설정의 장비 관리에서 두 메뉴에 독립적으로 진입한다', (tester) async {
    final repository = _FilterRepository();
    final equipment = _CachedEquipment(const []);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AstroFilterRepository>.value(value: repository),
          Provider<EquipmentRepository>.value(value: equipment),
          Provider<EquipmentRemoteApi>.value(value: _RemoteEquipment(const [])),
          ChangeNotifierProvider(create: (_) => EquipmentViewModel(equipment)),
          ChangeNotifierProvider<SettingsViewModel>(create: (_) => _Settings()),
        ],
        child: const MaterialApp(home: SettingsScreen(pcSections: true)),
      ),
    );
    await tester.pumpAndSettle();
    final equipmentTab = find.widgetWithText(Tab, '장비 관리');
    await tester.ensureVisible(equipmentTab);
    await tester.tap(equipmentTab);
    await tester.pumpAndSettle();

    await _tapText(tester, '장비 등록·관리');
    expect(find.byType(EquipmentListScreen), findsOneWidget);
    expect(find.text('외부 필터 관리'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await _tapText(tester, '외부 필터 관리');
    expect(find.byType(ExternalFilterManagementScreen), findsOneWidget);
    expect(find.byType(EquipmentListScreen), findsNothing);
    expect(find.text('등록된 외부 필터가 없습니다.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(DefaultTabController.of(tester.element(equipmentTab)).index, 2);
    expect(find.text('장비 등록·관리'), findsOneWidget);
    expect(find.text('외부 필터 관리'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('내장 추가는 기존 Outbox를 사용하고 확정된 목록만 표시한다', (tester) async {
    final repository = _FilterRepository();
    await _show(tester, repository);
    await _tapText(tester, '필터 추가');
    await _tapText(tester, '내장 필터 추가');
    await _enterFilter(tester, '내장 제품', 'IR-cut');

    final command = repository.commands.single;
    expect(command.kind, AstroFilterResourceKind.builtIn);
    expect(command.equipmentId, _equipmentId);
    expect(command.type!.wireValue, 'IR-cut');
    expect(find.text('동기화 대기'), findsOneWidget);
    expect(find.text('내장 제품'), findsNothing);

    repository.builtIns.add(
      EquipmentBuiltInFilter.fromJson({
        ..._metadata(_otherMasterId),
        'equipment_id': _equipmentId,
        'product_name': '내장 제품',
        'filter_type': 'IR-cut',
      }),
    );
    repository.finish('1', SyncOutboxState.synced);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('내장 제품'), findsOneWidget);
    expect(find.text('내장 필터 · IR-cut'), findsOneWidget);
    expect(find.text('동기화 대기'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('연결된 공용 필터는 중복 연결할 수 없다', (tester) async {
    final repository = _FilterRepository()
      ..external.addAll([
        _master(_masterId, '연결된 제품'),
        _master(_otherMasterId, '새 연결 제품'),
      ])
      ..links.add(
        EquipmentExternalFilterLink.fromJson({
          ..._metadata(_linkId),
          'equipment_id': _equipmentId,
          'external_filter_id': _masterId,
        }),
      );
    repository.remote.filters.addAll(repository.external);
    repository.remote.links.addAll(repository.links);
    await _show(tester, repository);
    await _openExternal(tester);
    expect(find.text('새 외부 필터 등록'), findsNothing);
    expect(find.byTooltip('공용 필터 관리'), findsNothing);
    expect(find.text('Hα/OIII · 이미 연결됨'), findsOneWidget);
    final linkedOption = find.widgetWithText(ListTile, 'Hα/OIII · 이미 연결됨');
    expect(tester.widget<ListTile>(linkedOption).onTap, isNull);
    await _tapText(tester, '새 연결 제품');
    expect(repository.commands.single.kind, AstroFilterResourceKind.link);
    expect(repository.commands.single.externalFilterId, _otherMasterId);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('공용 등록은 장비 연결과 분리되며 확정 후 목록에 나타난다', (tester) async {
    final repository = _FilterRepository();
    await _showShared(tester, repository);
    await _tapText(tester, '새 외부 필터 등록');
    await _enterFilter(tester, '새 공용 제품', 'Hα/OIII');

    expect(repository.commands.single.kind, AstroFilterResourceKind.external);
    expect(repository.commands.single.id, isNull);
    expect(repository.commands.single.equipmentId, isNull);
    expect(find.text('새 공용 제품'), findsNothing);

    repository.remote.filters.add(_master(_masterId, '새 공용 제품'));
    repository.finish('1', SyncOutboxState.synced, resultId: _masterId);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(find.text('새 공용 제품'), findsOneWidget);
    expect(repository.commands, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await _show(tester, repository);
    await _openExternal(tester);
    await _tapText(tester, '새 공용 제품');
    expect(repository.commands, hasLength(2));
    expect(repository.commands.last.kind, AstroFilterResourceKind.link);
    expect(repository.commands.last.externalFilterId, _masterId);
    expect(repository.commands.last.equipmentId, _equipmentId);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('공용 등록 결과 미확인은 재등록이나 연결을 요청하지 않는다', (tester) async {
    final repository = _FilterRepository();
    await _showShared(tester, repository);
    final listCallsOnEntry = repository.remote.listCalls;
    await _tapText(tester, '새 외부 필터 등록');
    await _enterFilter(tester, '결과 미확인 제품', 'SII/OIII');
    repository.finish(
      '1',
      SyncOutboxState.failed,
      error: 'filter_review|CREATE_OUTCOME_UNKNOWN',
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(find.text('공용 등록 결과 미확인 · 서버 목록 확인 필요'), findsOneWidget);
    final create = find.byType(FloatingActionButton);
    expect(tester.widget<FloatingActionButton>(create).onPressed, isNull);
    await _tapText(tester, '확인');
    expect(find.text('필터 요청 확인'), findsOneWidget);
    await _tapText(tester, '실패 요청 정리');
    expect(repository.remote.listCalls - listCallsOnEntry, 2);
    expect(repository.commands, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (action, kind, expectedId) in [
    ('현재 장비에서 연결 해제', AstroFilterResourceKind.link, _linkId),
    ('공용 필터 삭제', AstroFilterResourceKind.external, _masterId),
  ]) {
    testWidgets('$action: 해당 리소스만 삭제 요청한다', (tester) async {
      final repository = _FilterRepository()
        ..external.add(_master(_masterId, '공용 제품'))
        ..links.add(
          EquipmentExternalFilterLink.fromJson({
            ..._metadata(_linkId),
            'equipment_id': _equipmentId,
            'external_filter_id': _masterId,
          }),
        );
      if (kind == AstroFilterResourceKind.external) {
        repository.remote.filters.addAll(repository.external);
        await _showShared(tester, repository);
        await tester.tap(find.byTooltip('공용 필터 관리'));
      } else {
        await _show(tester, repository);
        await tester.tap(find.byTooltip('필터 관리'));
        await tester.pumpAndSettle();
        expect(find.text('공용 필터 정보 수정'), findsNothing);
        expect(find.text('공용 필터 삭제'), findsNothing);
      }
      await tester.pumpAndSettle();
      await _tapText(tester, action);
      expect(repository.commands, isEmpty);
      await _tapText(tester, action);

      final command = repository.commands.single;
      expect(command.kind, kind);
      expect(command.id, expectedId);
      expect(command.expectedRevision, 1);
      expect(
        command.equipmentId,
        kind == AstroFilterResourceKind.link ? _equipmentId : isNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('서버 연결 목록은 장비 이름을 표시하고 부분 실패를 구분한다', (tester) async {
    const secondEquipmentId = '00000000-0000-4000-8000-000000000005';
    final repository = _FilterRepository();
    repository.remote.filters.add(_master(_masterId, '서버 공용 제품'));
    repository.remote.links.add(
      EquipmentExternalFilterLink.fromJson({
        ..._metadata(_linkId),
        'equipment_id': _equipmentId,
        'external_filter_id': _masterId,
      }),
    );
    repository.remote.failedEquipmentId = secondEquipmentId;
    await _showShared(
      tester,
      repository,
      equipment: const [
        Equipment(
          id: _equipmentId,
          name: '첫 장비',
          kind: EquipmentKind.smartTelescope,
          purpose: EquipmentPurpose.imaging,
        ),
        Equipment(
          id: secondEquipmentId,
          name: '둘째 장비',
          kind: EquipmentKind.smartTelescope,
          purpose: EquipmentPurpose.imaging,
        ),
      ],
    );
    expect(find.textContaining('연결 장비 1대: 첫 장비 · 일부 장비 미확인'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<void> _showShared(
  WidgetTester tester,
  _FilterRepository repository, {
  List<Equipment> equipment = const [],
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: ExternalFilterManagementScreen(
        repository: repository,
        equipmentRepository: _CachedEquipment(equipment),
        equipmentRemote: _RemoteEquipment(equipment),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, _FilterRepository repository) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: EquipmentFilterManagement(
            equipmentId: _equipmentId,
            equipmentActive: true,
            repository: repository,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final finder = find.text(text).last;
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openExternal(WidgetTester tester) async {
  await _tapText(tester, '필터 추가');
  await _tapText(tester, '외부 필터 연결');
}

Future<void> _enterFilter(WidgetTester tester, String name, String type) async {
  await tester.tap(find.byType(DropdownButtonFormField<AstroFilterType>));
  await tester.pumpAndSettle();
  await _tapText(tester, type);
  await tester.enterText(find.byType(TextFormField), name);
  await _tapText(tester, '확인');
}

Map<String, dynamic> _metadata(String id) => {
  'id': id,
  'revision': 1,
  'created_at': '2026-01-01T00:00:00Z',
  'updated_at': '2026-01-01T00:00:00Z',
};

ExternalFilter _master(String id, String name) => ExternalFilter.fromJson({
  ..._metadata(id),
  'product_name': name,
  'filter_type': 'Hα/OIII',
});

class _Settings extends ChangeNotifier implements SettingsViewModel {
  @override
  bool get isLoading => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FilterRepository implements AstroFilterRepository {
  final commands = <AstroFilterMutation>[];
  final external = <ExternalFilter>[];
  final builtIns = <EquipmentBuiltInFilter>[];
  final links = <EquipmentExternalFilterLink>[];
  final _outbox = <String, SyncOutboxItem>{};

  @override
  final _FilterRemote remote = _FilterRemote();

  @override
  Future<List<ExternalFilter>> listExternal({
    bool includeDeleted = false,
  }) async => [...external];
  @override
  Future<List<EquipmentBuiltInFilter>> listBuiltIn(
    String equipmentId, {
    bool includeDeleted = false,
  }) async => [...builtIns];
  @override
  Future<List<EquipmentExternalFilterLink>> listLinks(
    String equipmentId, {
    bool includeDeleted = false,
  }) async => [...links];
  @override
  Future<bool> isBootstrapped() async => true;
  @override
  Future<AstroFilterResource?> get(
    AstroFilterResourceKind kind,
    String id,
  ) async => external.where((item) => item.id == id).firstOrNull;
  @override
  Future<SyncOutboxItem?> operation(String operationId) async =>
      _outbox[operationId];
  @override
  Future<List<SyncOutboxItem>> pendingOperations() async => _outbox.values
      .where((item) => item.state != SyncOutboxState.synced)
      .toList();
  @override
  Future<String> enqueue(AstroFilterMutation mutation) async {
    commands.add(mutation);
    final id = '${commands.length}';
    _outbox[id] = SyncOutboxItem(operationId: id, payload: mutation.toJson());
    return id;
  }

  @override
  Future<bool> discardFailed(String operationId) async =>
      _outbox.remove(operationId) != null;

  void finish(
    String id,
    SyncOutboxState state, {
    String? resultId,
    String? error,
  }) {
    _outbox[id] = SyncOutboxItem(
      operationId: id,
      state: state,
      lastError: error,
      payload: {
        ..._outbox[id]!.payload,
        if (resultId != null) 'result_id': resultId,
      },
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FilterRemote implements TcBackendFilterService {
  int listCalls = 0;
  final filters = <ExternalFilter>[];
  final links = <EquipmentExternalFilterLink>[];
  String? failedEquipmentId;

  @override
  Future<List<ExternalFilter>> listExternal() async {
    listCalls++;
    return [...filters];
  }

  @override
  Future<List<EquipmentExternalFilterLink>> listLinks(
    String equipmentId,
  ) async {
    if (equipmentId == failedEquipmentId)
      throw StateError('Link list unavailable');
    return links.where((link) => link.equipmentId == equipmentId).toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CachedEquipment implements EquipmentRepository {
  _CachedEquipment(this.equipment);
  final List<Equipment> equipment;

  @override
  Future<List<Equipment>> getAll({bool activeOnly = false}) async => equipment;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RemoteEquipment implements EquipmentRemoteApi {
  _RemoteEquipment(this.equipment);
  final List<Equipment> equipment;

  @override
  Future<List<EquipmentRemoteAggregate>> list() async => [
    for (final item in equipment)
      EquipmentRemoteAggregate(
        equipment: item,
        revision: 1,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
