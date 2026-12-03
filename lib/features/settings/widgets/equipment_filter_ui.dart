import 'package:flutter/material.dart';

import '../../../data/models/astro_filter.dart';
import '../../../data/models/sync_outbox_item.dart';

typedef FilterInput = ({AstroFilterType type, String name});

bool isUncertainFilterCreate(SyncOutboxItem item) =>
    item.lastError == 'filter_review|CREATE_OUTCOME_UNKNOWN';

String filterOperationStatus(SyncOutboxItem item) {
  if (isUncertainFilterCreate(item)) return '공용 등록 결과 미확인 · 서버 목록 확인 필요';
  if (item.state == SyncOutboxState.failed) {
    return switch (item.lastError?.split('|').last) {
      'REVISION_CONFLICT' || 'CONFLICT' => '서버 변경과 충돌 · 최신 정보 확인 필요',
      'EQUIPMENT_FILTER_ALREADY_EXISTS' => '서버에 이미 등록 또는 연결되어 있습니다.',
      'RESOURCE_TOMBSTONED' => '서버에서 이미 삭제되었습니다.',
      'EQUIPMENT_REMOVED' => '장비가 삭제되어 요청을 완료할 수 없습니다.',
      _ => '동기화 실패 · 요청 확인 필요',
    };
  }
  if (item.state == SyncOutboxState.processing) return '서버 응답 대기';
  if (item.nextRetryAt != null) return '연결 또는 서버 오류 · 재시도 대기';
  return '동기화 대기';
}

String filterOperationTitle(
  SyncOutboxItem item,
  Map<String, ExternalFilter> external,
) {
  final payload = item.payload;
  final subject = switch (AstroFilterResourceKind.fromFeed(
    '${payload['resource_type']}',
  )) {
    AstroFilterResourceKind.builtIn => '내장 필터',
    AstroFilterResourceKind.external => '공용 외부 필터',
    _ => '외부 필터 연결',
  };
  final action = switch (payload['action']) {
    'update' => '수정',
    'delete' => subject == '외부 필터 연결' ? '해제' : '삭제',
    _ => subject == '외부 필터 연결' ? '추가' : '등록',
  };
  final name =
      payload['product_name'] ??
      external[payload['external_filter_id'] ?? payload['resource_id']]
          ?.productName;
  return '$subject $action${name == null ? '' : ' · $name'}';
}

Future<FilterInput?> showFilterEditor(
  BuildContext context,
  String title, {
  AstroFilterType? type,
  String? name,
  String? notice,
}) {
  final formKey = GlobalKey<FormState>();
  var selected = type;
  var productName = name ?? '';
  return showDialog<FilterInput>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (notice != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(notice),
                ),
              DropdownButtonFormField<AstroFilterType>(
                initialValue: type,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '필터 유형'),
                items: [
                  for (final value in AstroFilterType.values)
                    DropdownMenuItem(
                      value: value,
                      child: Text(value.wireValue),
                    ),
                ],
                onChanged: (value) => selected = value,
                validator: (value) => value == null ? '필터 유형을 선택하세요.' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: name,
                decoration: const InputDecoration(labelText: '제품명'),
                onChanged: (value) => productName = value,
                validator: (value) {
                  try {
                    filterProductName(value);
                    return null;
                  } on FormatException {
                    return '제품명을 1~200자로 입력하세요.';
                  }
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () {
            if (!formKey.currentState!.validate()) return;
            Navigator.pop(context, (type: selected!, name: productName.trim()));
          },
          child: const Text('확인'),
        ),
      ],
    ),
  );
}

Future<bool> confirmFilterAction(
  BuildContext context,
  String title,
  String description,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(description),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
