import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/models/astro_filter.dart';
import '../../../data/models/equipment.dart';
import '../../../data/models/sync_outbox_item.dart';
import '../../../data/repositories/astro_filter_repository.dart';
import '../../../data/repositories/equipment_repository.dart';
import '../../../services/tc_backend_equipment_service.dart';
import '../widgets/equipment_filter_ui.dart';

typedef _Connections = ({Map<String, List<String>> devices, int unverified});

enum _Action { edit, delete }

class ExternalFilterManagementScreen extends StatefulWidget {
  const ExternalFilterManagementScreen({
    super.key,
    required this.repository,
    required this.equipmentRepository,
    required this.equipmentRemote,
  });

  final AstroFilterRepository repository;
  final EquipmentRepository equipmentRepository;
  final EquipmentRemoteApi equipmentRemote;

  @override
  State<ExternalFilterManagementScreen> createState() =>
      _ExternalFilterManagementScreenState();
}

class _ExternalFilterManagementScreenState
    extends State<ExternalFilterManagementScreen> {
  List<ExternalFilter> _filters = [];
  List<SyncOutboxItem> _pending = [];
  _Connections? _links;
  bool _hasList = false;
  bool _liveFilters = false;
  bool _liveLinks = false;
  bool _queueReadable = false;
  bool _busy = false;
  String? _notice;
  String _query = '';
  final _search = TextEditingController();
  late final Timer _poll;

  AstroFilterRepository get _repository => widget.repository;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_run(_reload));
    });
    // Only observe outstanding work in the common Outbox while this page is open.
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_busy &&
          _pending.any((item) => item.state != SyncOutboxState.failed)) {
        unawaited(_run(_observeCompletion));
      }
    });
  }

  @override
  void dispose() {
    _poll.cancel();
    _search.dispose();
    super.dispose();
  }

  bool _isMasterOperation(SyncOutboxItem item) =>
      item.payload['resource_type'] ==
      AstroFilterResourceKind.external.feedValue;

  bool _isCreate(SyncOutboxItem item) =>
      item.payload['action'] == AstroFilterAction.create.name;

  Future<void> _readPending() async {
    try {
      final pending = await _repository.pendingOperations();
      if (!mounted) return;
      setState(() {
        _pending = pending.where(_isMasterOperation).toList();
        _queueReadable = true;
      });
    } catch (_) {
      if (mounted) setState(() => _queueReadable = false);
    }
  }

  Future<void> _observeCompletion() async {
    final active = _pending.where(
      (item) => item.state != SyncOutboxState.failed,
    );
    final ids = active.map((item) => item.operationId).toSet();
    await _readPending();
    if (mounted &&
        _queueReadable &&
        !ids.every((id) => _pending.any((item) => item.operationId == id))) {
      await _reload();
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) _message('외부 필터 작업을 처리하지 못했습니다. 새로고침해 주세요.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reload() async {
    await _readPending();
    if (!mounted) return;
    if (!_hasList) await _readCache();
    if (!mounted) return;
    try {
      final filters = await _repository.remote.listExternal();
      if (!mounted) return;
      setState(() {
        _filters = filters.where((item) => !item.isDeleted).toList();
        _hasList = true;
        _liveFilters = true;
        _liveLinks = false;
        _links = null;
        _notice = null;
      });
    } catch (_) {
      if (!mounted) return;
      await _readCache();
      if (mounted) {
        setState(() => _notice = '서버 필터 목록을 확인하지 못했습니다.');
      }
      return;
    }
    try {
      final remoteEquipment = await widget.equipmentRemote.list();
      final links = await _readConnections(
        remoteEquipment
            .where((item) => item.deletedAt == null)
            .map((item) => item.equipment),
        _repository.remote.listLinks,
      );
      if (!mounted) return;
      setState(() {
        _links = links;
        _liveLinks = true;
      });
    } catch (_) {
      if (mounted) setState(() => _notice = '서버에서 연결 장비 현황을 확인하지 못했습니다.');
    }
  }

  Future<void> _readCache() async {
    try {
      final cached = await _repository.listExternal();
      final bootstrapped = await _repository.isBootstrapped();
      if (!mounted) return;
      setState(() {
        // An unbootstrapped empty cache must not erase a prior verified list.
        if (bootstrapped || !_hasList || cached.isNotEmpty) {
          _filters = cached;
        }
        _hasList = true;
        _liveFilters = false;
        _liveLinks = false;
        _links = null;
      });
      if (bootstrapped) {
        final equipment = await widget.equipmentRepository.getAll();
        final links = await _readConnections(equipment, _repository.listLinks);
        if (mounted) setState(() => _links = links);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _liveFilters = false;
          _liveLinks = false;
          _links = null;
          _notice = '저장된 필터 정보를 일부 읽지 못했습니다.';
        });
      }
    }
  }

  Future<_Connections> _readConnections(
    Iterable<Equipment> equipment,
    Future<List<EquipmentExternalFilterLink>> Function(String) readLinks,
  ) async {
    final devices = <String, List<String>>{};
    var unverified = 0;
    final items = equipment.toList();
    // There is no bulk link endpoint. Limit concurrent reads and query each
    // device only once per refresh, not once per filter.
    for (var start = 0; mounted && start < items.length; start += 4) {
      final results =
          await Future.wait<(Equipment, List<EquipmentExternalFilterLink>?)>(
            items.skip(start).take(4).map((device) async {
              try {
                final id = device.id.toLowerCase();
                final links = await readLinks(id);
                if (links.any((link) => link.equipmentId != id)) {
                  return (device, null);
                }
                return (device, links);
              } catch (_) {
                return (device, null);
              }
            }),
          );
      for (final (device, links) in results) {
        if (links == null) {
          unverified++;
          continue;
        }
        final name = device.name.isEmpty ? device.id : device.name;
        for (final id
            in links
                .where((link) => !link.isDeleted)
                .map((link) => link.externalFilterId)
                .toSet()) {
          (devices[id] ??= []).add(device.isActive ? name : '$name (비활성)');
        }
      }
    }
    return (devices: devices, unverified: unverified);
  }

  void _message(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _queue(AstroFilterMutation mutation) async {
    final id = await _repository.enqueue(mutation);
    if (!mounted) return;
    _message('동기화 대기열에 저장했습니다. 서버 확정 후 목록에 반영됩니다.');
    await _readPending();
    // The push may have completed before the first pending read.
    if (mounted &&
        _queueReadable &&
        !_pending.any((item) => item.operationId == id)) {
      await _reload();
    }
  }

  bool _matches(ExternalFilter item, Object? type, Object? name) =>
      !item.isDeleted &&
      item.type.wireValue == type &&
      name is String &&
      item.productName.toLowerCase() == name.trim().toLowerCase();

  Future<void> _create() async {
    final input = await showFilterEditor(context, '새 외부 필터 등록');
    if (input == null || !mounted) return;
    // A non-idempotent create is not sent while a server read already fails.
    // Unknown POST outcomes are still handled by the existing sync handler.
    List<ExternalFilter> current;
    try {
      current = await _repository.remote.listExternal();
    } catch (_) {
      if (mounted) _message('서버 목록을 확인할 수 없어 신규 등록을 요청하지 않았습니다.');
      return;
    }
    await _readPending();
    if (!mounted || !_queueReadable) return;
    if (_pending.any(_isCreate)) {
      _message('먼저 기존 공용 필터 등록 요청을 확인해 주세요.');
      return;
    }
    if (current.any(
      (item) => _matches(item, input.type.wireValue, input.name),
    )) {
      _message('같은 유형과 제품명의 공용 필터가 이미 있습니다.');
      await _reload();
      return;
    }
    await _queue(
      AstroFilterMutation(
        kind: AstroFilterResourceKind.external,
        action: AstroFilterAction.create,
        type: input.type,
        productName: input.name,
      ),
    );
  }

  Future<void> _edit(ExternalFilter filter) async {
    final input = await showFilterEditor(
      context,
      '공용 필터 정보 수정',
      type: filter.type,
      name: filter.productName,
      notice: '수정된 정보는 이 필터를 연결한 모든 장비에 적용됩니다.',
    );
    if (input == null ||
        !mounted ||
        (input.type == filter.type && input.name == filter.productName))
      return;
    await _queue(
      AstroFilterMutation(
        kind: filter.kind,
        id: filter.id,
        action: AstroFilterAction.update,
        expectedRevision: filter.revision,
        type: input.type,
        productName: input.name,
      ),
    );
  }

  Future<void> _delete(ExternalFilter filter) async {
    final confirmed = await confirmFilterAction(
      context,
      '공용 필터 삭제',
      '${filter.productName}\n공용 필터 자체가 삭제되며, 연결된 모든 장비에서 '
          '연결이 해제됩니다. 현재 장비만 해제하려면 장비 상세 화면에서 처리하세요.',
      '공용 필터 삭제',
    );
    if (!confirmed || !mounted) return;
    await _queue(
      AstroFilterMutation(
        kind: filter.kind,
        id: filter.id,
        action: AstroFilterAction.delete,
        expectedRevision: filter.revision,
      ),
    );
  }

  Future<void> _review(SyncOutboxItem item) async {
    var description = '실패한 요청만 정리합니다. 충돌이 있었다면 새로고침한 뒤 현재 값으로 편집하세요.';
    if (isUncertainFilterCreate(item)) {
      List<ExternalFilter> checked;
      try {
        checked = await _repository.remote.listExternal();
      } catch (_) {
        if (mounted) _message('서버 목록을 확인하지 못했습니다. 등록 요청은 그대로 유지합니다.');
        return;
      }
      final count = checked
          .where(
            (filter) => _matches(
              filter,
              item.payload['filter_type'],
              item.payload['product_name'],
            ),
          )
          .length;
      description = count == 0
          ? '같은 유형·제품명을 찾지 못했지만 기존 등록 실패가 확정된 것은 아닙니다. 요청을 정리해도 자동으로 재등록하지 않습니다.'
          : '서버 목록에 같은 유형·제품명이 $count개 있습니다. 기존 요청의 결과라고 단정할 수 없습니다. 확인한 필터를 사용하고 다시 등록하지 마세요.';
    }
    if (!mounted) return;
    final confirmed = await confirmFilterAction(
      context,
      '필터 요청 확인',
      description,
      '실패 요청 정리',
    );
    if (!confirmed || !mounted) return;
    await _repository.discardFailed(item.operationId);
    if (mounted) await _readPending();
  }

  String _connectionsLabel(ExternalFilter filter) {
    final links = _links;
    if (links == null) return _busy ? '연결 장비 확인 중' : '연결 장비 미확인';
    final devices = links.devices[filter.id] ?? const <String>[];
    if (devices.isEmpty) {
      if (links.unverified > 0) return '연결 장비 미확인 (일부 조회 실패)';
      return _liveLinks ? '연결된 장비 없음' : '기기 캐시에 연결 기록 없음';
    }
    return '${_liveLinks ? '연결 장비' : '캐시의 연결 장비'} ${devices.length}대: '
        '${devices.join(', ')}${links.unverified > 0 ? ' · 일부 장비 미확인' : ''}';
  }

  Widget _filterCard(ExternalFilter filter) => Card(
    child: ListTile(
      title: Text(filter.productName),
      subtitle: Text('${filter.type.wireValue}\n${_connectionsLabel(filter)}'),
      trailing: PopupMenuButton<_Action>(
        tooltip: '공용 필터 관리',
        enabled:
            !_busy &&
            _queueReadable &&
            !_pending.any((item) => item.payload['resource_id'] == filter.id),
        itemBuilder: (_) => const [
          PopupMenuItem(value: _Action.edit, child: Text('공용 필터 정보 수정')),
          PopupMenuItem(value: _Action.delete, child: Text('공용 필터 삭제')),
        ],
        onSelected: (action) => _run(
          () => action == _Action.edit ? _edit(filter) : _delete(filter),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final filters =
        _filters
            .where(
              (filter) => '${filter.productName} ${filter.type.wireValue}'
                  .toLowerCase()
                  .contains(_query),
            )
            .toList()
          ..sort((a, b) => a.productName.compareTo(b.productName));
    final byId = {for (final filter in _filters) filter.id: filter};
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('외부 필터 관리'),
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.textPrimary,
        actions: [
          IconButton(
            tooltip: '외부 필터 목록 새로고침',
            onPressed: _busy
                ? null
                : () => _run(() async {
                    _repository.schedulePush();
                    await _reload();
                  }),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy || !_queueReadable || _pending.any(_isCreate)
            ? null
            : () => _run(_create),
        icon: const Icon(Icons.add),
        label: const Text('새 외부 필터 등록'),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
        itemCount: 1 + _pending.length + filters.length,
        itemBuilder: (context, index) {
          if (index == 0)
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('여러 장비가 공유하는 필터입니다. 연결과 해제는 장비 상세에서 합니다.'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: '제품명 또는 필터 유형 검색',
                    ),
                    onChanged: (text) =>
                        setState(() => _query = text.trim().toLowerCase()),
                  ),
                  if (_hasList && !_liveFilters)
                    const Text('기기에 보관된 서버 필터 목록을 표시합니다.'),
                  if (_notice != null) Text(_notice!),
                  if (!_queueReadable && !_busy)
                    const Text('동기화 상태를 읽을 수 없습니다. 새로고침해 주세요.'),
                  if (_busy && !_hasList) const LinearProgressIndicator(),
                  if (filters.isEmpty && _hasList)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _query.isNotEmpty
                            ? '검색 결과가 없습니다.'
                            : _liveFilters
                            ? '등록된 외부 필터가 없습니다.'
                            : '기기에 보관된 외부 필터가 없습니다.',
                      ),
                    ),
                  if (_pending.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text('필터 동기화'),
                    ),
                ],
              ),
            );
          if (index <= _pending.length) {
            final item = _pending[index - 1];
            return Card(
              child: ListTile(
                title: Text(filterOperationTitle(item, byId)),
                subtitle: Text(filterOperationStatus(item)),
                trailing: item.state == SyncOutboxState.failed
                    ? TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(() => _review(item)),
                        child: const Text('확인'),
                      )
                    : null,
              ),
            );
          }
          return _filterCard(filters[index - 1 - _pending.length]);
        },
      ),
    );
  }
}
