import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../data/models/astro_filter.dart';
import '../data/models/backend_upload_result.dart';
import 'tc_backend_auth_service.dart';
import 'tc_backend_settings_service.dart';

final class FilterRemoteException implements Exception {
  const FilterRemoteException(this.type, {this.statusCode, this.code, this.currentRevision, this.resourceId});

  final BackendUploadErrorType type;
  final int? statusCode;
  final String? code;
  final int? currentRevision;
  final String? resourceId;

  @override
  String toString() => 'Filter API: ${code ?? statusCode ?? type.name}';
}

/// Result of a write; external DELETE intentionally returns no full snapshot.
typedef AstroFilterWriteResult = ({String id, int revision,
  DateTime? deletedAt, AstroFilterResource? resource});

class TcBackendFilterService {
  TcBackendFilterService({required this.settings, required this.authHeaders,
    http.Client? client, this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final TcBackendSettingsService settings;
  final TcBackendAuthHeaders authHeaders;
  final http.Client _client;
  final Duration timeout;

  static const _external = '/api/astro/external-filters';

  String _uuid(String value) => parseAstroFilterId({'id': value}, 'id');
  String _equipment(String id) => '/api/astro/equipment/${_uuid(id)}';

  Future<List<ExternalFilter>> listExternal() =>
      _list(_external, ExternalFilter.fromJson);

  Future<List<EquipmentBuiltInFilter>> listBuiltIn(String equipmentId) =>
      _list('${_equipment(equipmentId)}/built-in-filters', EquipmentBuiltInFilter.fromJson);

  Future<List<EquipmentExternalFilterLink>> listLinks(String equipmentId) =>
      _list('${_equipment(equipmentId)}/external-filter-links', EquipmentExternalFilterLink.fromJson);

  Future<List<AvailableEquipmentFilter>> listAvailable(String equipmentId) =>
      _list('${_equipment(equipmentId)}/available-filters', AvailableEquipmentFilter.fromJson);

  Future<EquipmentBuiltInFilter> getBuiltIn(String equipmentId, String id) async {
    final result = EquipmentBuiltInFilter.fromJson(_object(await _send('GET',
      '${_equipment(equipmentId)}/built-in-filters/${_uuid(id)}',
    )));
    if (result.id != _uuid(id) || result.equipmentId != _uuid(equipmentId)) {
      throw const FormatException('Mismatched built-in filter response.');
    }
    return result;
  }

  Future<AstroFilterResource> getResource(AstroFilterResourceKind kind, String id) async {
    final uuid = _uuid(id);
    final path = switch (kind) {
      AstroFilterResourceKind.external => '$_external/$uuid',
      AstroFilterResourceKind.builtIn => '/api/astro/equipment-built-in-filters/$uuid',
      AstroFilterResourceKind.link => '/api/astro/equipment-external-filter-links/$uuid',
    };
    final resource = AstroFilterResource.decode(kind, _object(await _send('GET', path)));
    if (resource.id != uuid) throw const FormatException('Mismatched filter resource ID.');
    return resource;
  }

  Future<AstroFilterWriteResult> mutate(AstroFilterMutation mutation) async {
    final create = mutation.action == AstroFilterAction.create;
    final delete = mutation.action == AstroFilterAction.delete;
    final collection = switch (mutation.kind) {
      AstroFilterResourceKind.external => _external,
      AstroFilterResourceKind.builtIn => '${_equipment(mutation.equipmentId!)}/built-in-filters',
      AstroFilterResourceKind.link => '${_equipment(mutation.equipmentId!)}/external-filter-links',
    };
    final id = mutation.id?.toLowerCase();
    final key = mutation.idempotencyKey;
    if (create && !mutation.nonIdempotentCreate && key == null) {
      throw const FormatException('Missing filter idempotency key.');
    }
    final json = _object(await _send(
      create ? 'POST' : (delete ? 'DELETE' : 'PATCH'),
      create ? collection : '$collection/$id',
      idempotencyKey: key,
      query: delete ? {'expected_revision': '${mutation.expectedRevision}'} : null,
      body: delete ? null : {
        if (!create) 'expected_revision': mutation.expectedRevision,
        if (mutation.type != null) 'filter_type': mutation.type!.wireValue,
        if (mutation.productName != null) 'product_name': mutation.productName,
        if (mutation.externalFilterId != null) 'external_filter_id': mutation.externalFilterId!.toLowerCase(),
      },
    ));
    if (delete && mutation.kind == AstroFilterResourceKind.external) {
      final deletedId = parseAstroFilterId(json, 'external_filter_id');
      final deletedAt = DateTime.tryParse(json['deleted_at']?.toString() ?? '');
      final revision = filterRevision(json, 'revision');
      if (id != deletedId || json['deleted'] != true || deletedAt == null ||
          revision <= mutation.expectedRevision!) {
        throw const FormatException('Invalid external filter delete result.');
      }
      return (id: deletedId, revision: revision, deletedAt: deletedAt, resource: null);
    }
    final resource = AstroFilterResource.decode(mutation.kind, json);
    if ((!create && resource.id != id) ||
        resource.equipmentId != mutation.equipmentId?.toLowerCase() ||
        (mutation.externalFilterId != null && resource.externalFilterId != mutation.externalFilterId!.toLowerCase()) ||
        (delete != resource.isDeleted) ||
        (!create && !delete && resource.revision <= mutation.expectedRevision!) ||
        (delete && resource.revision < mutation.expectedRevision!)) {
      throw const FormatException('Mismatched filter mutation response.');
    }
    return (id: resource.id, revision: resource.revision, deletedAt: resource.deletedAt, resource: resource);
  }

  Future<List<T>> _list<T>(String path, T Function(Map<String, dynamic>) decode) async {
    final json = await _send('GET', path);
    if (json is! List) throw const FormatException('Filter list is not an array.');
    return json.map((row) => decode(_object(row))).toList(growable: false);
  }

  Map<String, dynamic> _object(Object? value) {
    if (value is Map<String, dynamic>) return value;
    throw const FormatException('Filter response is not an object.');
  }

  Future<Object?> _send(String method, String path, {
    Map<String, String>? query, Map<String, Object?>? body, String? idempotencyKey,
  }) async {
    final configuration = await settings.load();
    final baseUrl = TcBackendSettings.normalizeBaseUrl(configuration.baseUrl);
    if (!configuration.enabled || baseUrl == null) {
      throw const FilterRemoteException(BackendUploadErrorType.notConfigured);
    }
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final request = http.Request(method, uri)
      ..headers.addAll(await authHeaders.build(json: body != null));
    if (idempotencyKey != null) request.headers['Idempotency-Key'] = idempotencyKey;
    if (body != null) request.body = jsonEncode(body);
    try {
      final response = await _client.send(request).then(http.Response.fromStream).timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw _httpError(response);
      }
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on TimeoutException {
      throw const FilterRemoteException(BackendUploadErrorType.timeout);
    } on SocketException {
      throw const FilterRemoteException(BackendUploadErrorType.network);
    } on http.ClientException {
      throw const FilterRemoteException(BackendUploadErrorType.network);
    }
  }

  FilterRemoteException _httpError(http.Response response) {
    String? code;
    int? revision;
    String? resourceId;
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      final detail = body is Map ? body['detail'] : null;
      if (detail is Map) {
        const known = {'REVISION_CONFLICT', 'IDEMPOTENCY_KEY_CONFLICT',
          'RESOURCE_TOMBSTONED', 'EQUIPMENT_FILTER_ALREADY_EXISTS', 'EQUIPMENT_INACTIVE'};
        if (known.contains(detail['code'])) code = detail['code'] as String;
        if (detail['current_revision'] is int) revision = detail['current_revision'] as int;
        if (detail['resource_id'] != null || detail['external_filter_id'] != null) {
          resourceId = parseAstroFilterId({'id': detail['resource_id'] ?? detail['external_filter_id']}, 'id');
        }
      }
    } on FormatException {
      // Status still drives retry when the server sends a non-JSON error.
    }
    return FilterRemoteException(switch (response.statusCode) {
      401 || 403 => BackendUploadErrorType.unauthorized,
      408 => BackendUploadErrorType.timeout,
      409 => BackendUploadErrorType.http409,
      422 => BackendUploadErrorType.http422,
      >= 500 => BackendUploadErrorType.http5xx,
      _ => BackendUploadErrorType.http400,
    }, statusCode: response.statusCode, code: code, currentRevision: revision, resourceId: resourceId);
  }
}
