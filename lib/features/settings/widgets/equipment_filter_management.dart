import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/models/astro_filter.dart';
import '../../../data/models/sync_outbox_item.dart';
import '../../../data/repositories/astro_filter_repository.dart';
import 'equipment_filter_ui.dart';

enum _AddFilter { builtIn, external }

enum _FilterAction { edit, remove }

/// Inline in the equipment form. These operations are independent of its v1
/// capability draft and the form's Save button.
class EquipmentFilterManagement extends StatefulWidget {
  const EquipmentFilterManagement({
    super.key,
    required this.equipmentId,
    required this.equipmentActive,
    required this.repository,
    this.refreshFromServer,
  });

  final String equipmentId;
  final bool equipmentActive;
  final AstroFilterRepository repository;
  final Future<void> Function()? refreshFromServer;

  @override
  State<EquipmentFilterManagement> createState() =>
      _EquipmentFilterManagementState();
}

class _EquipmentFilterManagementState extends State<EquipmentFilterManagement> {
  List<EquipmentBuiltInFilter> _builtIns = [];
  Map<String, ExternalFilter> _external = {};
  Map<String, ExternalFilter> _lastServerExternal = {};
  List<EquipmentExternalFilterLink> _links = [];
  List<SyncOutboxItem> _pending = [];
  String? _loadError;
  bool _loaded = false;
  bool _bootstrapped = false;
  bool _busy = false;
  Future<void>? _localRead;
  late final Timer _poll;

  AstroFilterRepository get _repository => widget.repository;
  String get _equipmentId => widget.equipmentId.toLowerCase();

  @override
  void initState() {
    super.initState();
    unawaited(_refreshLocal());
    // The repository exposes snapshots, not a change stream. Observe local
    // completion only while this form is open; this does not initiate sync.
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_busy &&
          ((_loaded && !_bootstrapped && _loadError == null) ||
              _pending.any((item) => item.state != SyncOutboxState.failed))) {
        unawaited(_refreshLocal());
      }
    });
  }

  @override
  void dispose() {
    _poll.cancel();
    super.dispose();
  }

  Future<void> _refreshLocal() => _localRead ??= _readLocal().whenComplete(() {
    _localRead = null;
  });

  Future<void> _readLocal() async {
    try {
      // A commit between reads must not hide a pending row while the UI
      // still has the old canonical list, which would stop local polling.
      final pending = await _repository.pendingOperations();
      final bootstrapped = await _repository.isBootstrapped();
      final (builtIns, external, links) = await (
        _repository.listBuiltIn(_equipmentId),
        _repository.listExternal(includeDeleted: true),
        _repository.listLinks(_equipmentId, includeDeleted: true),
      ).wait;
      if (!mounted) return;
      // A link can commit before Pull populates the selected master's local
      // row. The picker's verified snapshot is sufficient for display only.
      final known = {..._lastServerExternal};
      for (final filter in external) {
        if (filter.isDeleted) {
          known.remove(filter.id);
        } else if ((known[filter.id]?.revision ?? 0) <= filter.revision) {
          known[filter.id] = filter;
        }
      }
      setState(() {
        _builtIns = builtIns;
        _external = known;
        _links = links.where((item) => !item.isDeleted).toList();
        _pending = pending.where(_concernsThisForm).toList();
        _bootstrapped = bootstrapped;
        _loaded = true;
        _loadError = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadError = '필터 정보를 읽지 못했습니다. 새로고침해 주세요.');
      }
    }
  }

  bool _concernsThisForm(SyncOutboxItem item) =>
      item.payload['equipment_id'] == _equipmentId;

  Future<void> _run(
    Future<void> Function() action, {
    required String error,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final localRead = _localRead;
      if (localRead != null) await localRead;
      if (!mounted) return;
      await action();
    } catch (_) {
      if (mounted) _message(error);
    } finally {
      if (mounted) await _refreshLocal();
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _queue(AstroFilterMutation mutation) async {
    await _repository.enqueue(mutation);
    if (mounted) _message('필터 변경을 저장했습니다. 서버 동기화 후 목록에 반영됩니다.');
  }

  Future<void> _add() async {
    final action = await showDialog<_AddFilter>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('필터 추가'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _AddFilter.builtIn),
            child: const Text('내장 필터 추가'),
          ),
          SimpleDialogOption(
            onPressed: widget.equipmentActive
                ? () => Navigator.pop(context, _AddFilter.external)
                : null,
            child: Text(
              widget.equipmentActive ? '외부 필터 연결' : '외부 필터 연결 (장비 활성화 필요)',
            ),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == _AddFilter.builtIn) await _editBuiltIn();
    if (action == _AddFilter.external) await _pickExternal();
  }

  Future<void> _editBuiltIn([EquipmentBuiltInFilter? existing]) async {
    final input = await showFilterEditor(
      context,
      '내장 필터 ${existing == null ? '추가' : '수정'}',
      type: existing?.type,
      name: existing?.productName,
    );
    if (input == null || !mounted) return;
    await _queue(
      AstroFilterMutation(
        kind: AstroFilterResourceKind.builtIn,
        action: existing == null
            ? AstroFilterAction.create
            : AstroFilterAction.update,
        equipmentId: _equipmentId,
        id: existing?.id,
        expectedRevision: existing?.revision,
        type: input.type,
        productName: input.name,
      ),
    );
  }

  Future<void> _pickExternal() async {
    var choices = await _repository.listExternal();
    var cached = false;
    List<EquipmentExternalFilterLink>? serverLinks;
    try {
      choices = await _repository.remote.listExternal();
      if (!mounted) return;
      _lastServerExternal = {
        for (final item in choices)
          if (!item.isDeleted) item.id: item,
      };
      try {
        final links = await _repository.remote.listLinks(_equipmentId);
        if (links.every((link) => link.equipmentId == _equipmentId)) {
          serverLinks = links.where((link) => !link.isDeleted).toList();
        }
      } catch (_) {
        // Keep canonical local links when the live link list is unavailable.
      }
    } catch (_) {
      cached = true;
    }
    if (!mounted) return;
    final links = serverLinks ?? await _repository.listLinks(_equipmentId);
    final pending = await _repository.pendingOperations();
    if (!mounted) return;
    final sorted = choices.where((filter) => !filter.isDeleted).toList()
      ..sort((a, b) => a.productName.compareTo(b.productName));
    final selected = await showDialog<ExternalFilter>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('외부 필터 연결'),
        content: SizedBox(
          width: 400,
          height: (MediaQuery.sizeOf(context).height * .45)
              .clamp(100.0, 340.0)
              .toDouble(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (cached) _hint('서버에 연결할 수 없어 마지막으로 확인한 필터를 표시합니다.'),
              if (sorted.isEmpty)
                _hint('연결할 필터가 없습니다. 장비 관리 > 외부 필터 관리에서 등록할 수 있습니다.'),
              if (sorted.isNotEmpty)
                Expanded(
                  child: ListView.builder(
                    itemCount: sorted.length,
                    itemBuilder: (context, index) {
                      final filter = sorted[index];
                      final blocked = _linkBlock(filter.id, links, pending);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(filter.productName),
                        subtitle: Text(
                          '${filter.type.wireValue} · ${blocked ?? '외부 필터'}',
                        ),
                        onTap: blocked == null
                            ? () => Navigator.pop(context, filter)
                            : null,
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
    if (mounted && selected != null) await _attach(selected, serverLinks);
  }

  String? _linkBlock(
    String id,
    List<EquipmentExternalFilterLink> links,
    List<SyncOutboxItem> pending,
  ) {
    if (links.any((link) => link.externalFilterId == id)) return '이미 연결됨';
    if (pending.any(
      (item) =>
          item.payload['equipment_id'] == _equipmentId &&
          item.payload['external_filter_id'] == id,
    )) {
      return '연결 요청 확인 필요';
    }
    if (pending.any(
      (item) =>
          item.payload['resource_type'] ==
              AstroFilterResourceKind.external.feedValue &&
          item.payload['resource_id'] == id &&
          item.payload['action'] == AstroFilterAction.delete.name,
    )) {
      return '공용 삭제 요청 확인 필요';
    }
    return null;
  }

  Future<void> _attach(
    ExternalFilter filter,
    List<EquipmentExternalFilterLink>? serverLinks,
  ) async {
    final links = serverLinks ?? await _repository.listLinks(_equipmentId);
    final pending = await _repository.pendingOperations();
    if (!mounted) return;
    final blocked = _linkBlock(filter.id, links, pending);
    if (blocked != null) {
      _message(blocked);
      return;
    }
    await _queue(
      AstroFilterMutation(
        kind: AstroFilterResourceKind.link,
        action: AstroFilterAction.create,
        equipmentId: _equipmentId,
        externalFilterId: filter.id,
      ),
    );
  }

  Future<void> _delete(AstroFilterResource item, String name) async {
    final (title, description) = switch (item) {
      EquipmentBuiltInFilter() => ('내장 필터 삭제', '현재 장비에서만 삭제합니다.'),
      EquipmentExternalFilterLink() => (
        '현재 장비에서 연결 해제',
        '공용 필터와 다른 장비의 연결은 유지됩니다.',
      ),
      ExternalFilter() => throw ArgumentError('Expected an equipment filter.'),
    };
    final confirmed = await confirmFilterAction(
      context,
      title,
      '$name\n$description',
      title,
    );
    if (!confirmed || !mounted) return;
    await _queue(
      AstroFilterMutation(
        kind: item.kind,
        action: AstroFilterAction.delete,
        id: item.id,
        equipmentId: item.equipmentId,
        expectedRevision: item.revision,
      ),
    );
  }

  Future<void> _reviewFailed(SyncOutboxItem item) async {
    final confirmed = await confirmFilterAction(
      context,
      '필터 요청 확인',
      '실패한 요청만 정리하며 서버의 필터는 변경하지 않습니다. '
          '충돌이 있었다면 새로고침 후 현재 값으로 다시 편집하세요.',
      '실패 요청 정리',
    );
    if (confirmed && mounted) await _repository.discardFailed(item.operationId);
  }

  bool _blocking(AstroFilterResource item) => _pending.any(
    (op) =>
        op.payload['resource_type'] == item.kind.feedValue &&
        op.payload['resource_id'] == item.id,
  );

  Future<void> _refreshFromServer() async {
    try {
      if (widget.refreshFromServer != null) await widget.refreshFromServer!();
    } finally {
      // A manual refresh also nudges the existing push runner. It does not
      // bypass backoff or clear an ambiguous/failed operation.
      if (mounted) _repository.schedulePush();
    }
  }

  Widget _externalTile(
    ExternalFilter filter,
    EquipmentExternalFilterLink link,
  ) => _tile(
    key: ValueKey(link.id),
    name: filter.productName,
    subtitle: '외부 필터 · ${filter.type.wireValue}',
    enabled: !_blocking(link),
    removeLabel: '현재 장비에서 연결 해제',
    onRemove: () => _delete(link, filter.productName),
  );

  Widget _tile({
    required Key key,
    required String name,
    required String subtitle,
    required bool enabled,
    String? editLabel,
    required String removeLabel,
    Future<void> Function()? onEdit,
    required Future<void> Function() onRemove,
  }) => Card(
    margin: const EdgeInsets.only(top: 6),
    child: ListTile(
      key: key,
      title: Text(name),
      subtitle: Text(subtitle),
      trailing: PopupMenuButton<_FilterAction>(
        tooltip: '필터 관리',
        enabled: enabled && !_busy,
        itemBuilder: (_) => [
          if (editLabel != null)
            PopupMenuItem(value: _FilterAction.edit, child: Text(editLabel)),
          PopupMenuItem(value: _FilterAction.remove, child: Text(removeLabel)),
        ],
        onSelected: (action) => unawaited(
          _run(switch (action) {
            _FilterAction.edit => onEdit!,
            _FilterAction.remove => onRemove,
          }, error: '필터 변경을 저장하지 못했습니다.'),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final linked = _links.where(
      (link) => _external.containsKey(link.externalFilterId),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '지원 필터',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              tooltip: '필터 목록 새로고침',
              onPressed: _busy
                  ? null
                  : () => _run(
                      _refreshFromServer,
                      error: '서버 필터 목록을 갱신하지 못했습니다. 기존 목록은 유지됩니다.',
                    ),
              icon: const Icon(Icons.refresh),
            ),
            TextButton.icon(
              onPressed: !_loaded || _busy
                  ? null
                  : () => _run(_add, error: '필터를 추가하지 못했습니다.'),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('필터 추가'),
            ),
          ],
        ),
        _hint('이 목록의 변경은 장비 저장과 별도로 동기화됩니다.'),
        _hint('외부 필터 등록·수정·삭제는 장비 관리 > 외부 필터 관리에서 할 수 있습니다.'),
        if (!_loaded && _loadError == null) const LinearProgressIndicator(),
        if (_loadError case final error?) _hint(error),
        if (_loaded && !_bootstrapped)
          _hint('초기 필터 동기화 전입니다. 현재 기기의 목록만 표시합니다.'),
        if (_loaded) ...[
          _heading('내장 필터'),
          if (_builtIns.isEmpty) _hint('등록된 내장 필터가 없습니다.'),
          for (final filter in _builtIns)
            _tile(
              key: ValueKey(filter.id),
              name: filter.productName,
              subtitle: '내장 필터 · ${filter.type.wireValue}',
              enabled: !_blocking(filter),
              editLabel: '내장 필터 수정',
              removeLabel: '내장 필터 삭제',
              onEdit: () => _editBuiltIn(filter),
              onRemove: () => _delete(filter, filter.productName),
            ),
          _heading('외부 필터'),
          if (linked.isEmpty) _hint('연결된 외부 필터가 없습니다.'),
          for (final link in linked)
            _externalTile(_external[link.externalFilterId]!, link),
          if (_pending.isNotEmpty) _heading('필터 동기화'),
          for (final item in _pending)
            Card(
              margin: const EdgeInsets.only(top: 6),
              child: ListTile(
                title: Text(filterOperationTitle(item, _external)),
                subtitle: Text(filterOperationStatus(item)),
                trailing: item.state == SyncOutboxState.failed
                    ? TextButton(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => _reviewFailed(item),
                                error: '필터 요청을 확인하지 못했습니다.',
                              ),
                        child: const Text('확인'),
                      )
                    : null,
              ),
            ),
        ],
      ],
    );
  }

  Widget _hint(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(
      text,
      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
    ),
  );

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );
}
