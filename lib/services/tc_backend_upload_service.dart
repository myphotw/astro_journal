import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:uuid/uuid.dart';

import '../data/models/backend_upload_result.dart';
import '../data/models/capture_filters_field.dart';
import '../data/models/shooting_record.dart';
import 'metadata_format.dart';
import 'tc_backend_settings_service.dart';
import 'tc_backend_auth_service.dart';

/// Upload-only metadata used by tc-backend to choose the physical file path.
/// ObservationRecord data remains a separate API concern.
class TcBackendUploadMetadata {
  const TcBackendUploadMetadata({
    this.observationDate,
    this.canonicalTargetId,
    this.targetDisplayName,
  });

  final String? observationDate;
  final String? canonicalTargetId;
  final String? targetDisplayName;

  Map<String, String> toFields() {
    final fields = <String, String>{};
    _addIfPresent(fields, 'observation_date', observationDate);
    _addIfPresent(fields, 'canonical_target_id', canonicalTargetId);
    _addIfPresent(fields, 'target_display_name', targetDisplayName);
    return fields;
  }

  static TcBackendUploadMetadata? fromPayload(Map<String, dynamic> payload) {
    final metadata = TcBackendUploadMetadata(
      observationDate: payload['observation_date'] as String?,
      canonicalTargetId: payload['canonical_target_id'] as String?,
      targetDisplayName: payload['target_display_name'] as String?,
    );
    return metadata.toFields().isEmpty ? null : metadata;
  }

  static void _addIfPresent(
    Map<String, String> fields,
    String name,
    String? value,
  ) {
    final trimmed = value?.trim();
    if (trimmed != null && trimmed.isNotEmpty) fields[name] = trimmed;
  }
}

abstract class TcBackendUploadStages {
  Future<UploadStartResult> startUpload(
    ShootingRecord record, {
    required String clientFileId,
    TcBackendUploadMetadata? metadata,
  });
  Future<UploadJobResult> getUploadJobStatus(String uploadJobId);
  Future<ObservationRecordResult> createObservationRecord(
    ShootingRecord record,
    int commonFileId, {
    String? clientRecordId,
    String? uploadJobId,
  });
}

/// Best-effort A2 adapter. It deliberately has no SQLite/outbox dependency.
class TcBackendUploadService implements TcBackendUploadStages {
  TcBackendUploadService({
    required this.settingsService,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 20),
    this.maxPollDuration = const Duration(seconds: 45),
    Future<void> Function(Duration)? delay,
    TcBackendAuthHeaders? authHeaders,
  }) : _client = client ?? http.Client(),
       _delay = delay ?? Future<void>.delayed,
       _authHeaders =
           authHeaders ??
           TcBackendAuthHeaders(const EmptyTcBackendTokenStore());

  final TcBackendSettingsService settingsService;
  final http.Client _client;
  final Duration requestTimeout;
  final Duration maxPollDuration;
  final Future<void> Function(Duration) _delay;
  final TcBackendAuthHeaders _authHeaders;
  final Map<String, _HashCacheEntry> _hashCache = {};

  /// Coordinator stage API; A2 [uploadRecord] remains the compatibility API.
  @override
  Future<UploadStartResult> startUpload(
    ShootingRecord record, {
    required String clientFileId,
    TcBackendUploadMetadata? metadata,
  }) async {
    final settings = await settingsService.load();
    final base = TcBackendSettings.normalizeBaseUrl(settings.baseUrl);
    if (!settings.enabled || base == null) {
      throw const _UploadException(
        BackendUploadErrorType.notConfigured,
        'TC-Backend is not configured.',
      );
    }
    final file = File(record.photoUri ?? '');
    if (!await file.exists()) {
      throw const _UploadException(
        BackendUploadErrorType.uploadRejected,
        'Local photo file is unavailable.',
      );
    }
    final response = await _upload(
      base,
      file,
      clientFileId,
      await contentSha256(file),
      metadata: metadata,
    );
    return UploadStartResult(
      uploadJobId: response.jobId,
      backendFileId: response.backendFileId,
      commonFileId: response.commonFileId,
    );
  }

  @override
  Future<UploadJobResult> getUploadJobStatus(String uploadJobId) async {
    final settings = await settingsService.load();
    final base = TcBackendSettings.normalizeBaseUrl(settings.baseUrl);
    if (!settings.enabled || base == null) {
      throw const _UploadException(
        BackendUploadErrorType.notConfigured,
        'TC-Backend is not configured.',
      );
    }
    return _getUploadJobStatus(base, uploadJobId);
  }

  /// Legacy all-in-one compatibility API. Durable outbox synchronization uses
  /// [getUploadJobStatus] so a server-side WAITING job never blocks the app.
  Future<UploadJobResult> pollUploadJob(String uploadJobId) async {
    final settings = await settingsService.load();
    final base = TcBackendSettings.normalizeBaseUrl(settings.baseUrl);
    if (!settings.enabled || base == null) {
      throw const _UploadException(
        BackendUploadErrorType.notConfigured,
        'TC-Backend is not configured.',
      );
    }
    return _pollUploadJob(base, uploadJobId);
  }

  @override
  Future<ObservationRecordResult> createObservationRecord(
    ShootingRecord record,
    int commonFileId, {
    String? clientRecordId,
    String? uploadJobId,
  }) async {
    final settings = await settingsService.load();
    final base = TcBackendSettings.normalizeBaseUrl(settings.baseUrl);
    if (!settings.enabled || base == null) {
      throw const _UploadException(
        BackendUploadErrorType.notConfigured,
        'TC-Backend is not configured.',
      );
    }
    final result = await _createRecord(
      base,
      commonFileId,
      record,
      clientRecordId: clientRecordId,
      uploadJobId: uploadJobId,
    );
    return ObservationRecordResult(
      backendRecordId: result.id,
      revision: result.revision,
      captureFiltersConfirmed: result.captureFiltersConfirmed,
    );
  }

  Future<BackendUploadResult> uploadRecord(
    ShootingRecord record, {
    String? clientFileId,
    TcBackendUploadMetadata? metadata,
    bool includeCaptureFilters = false,
  }) async {
    final settings = await settingsService.load();
    final baseUrl = TcBackendSettings.normalizeBaseUrl(settings.baseUrl);
    if (!settings.enabled) return const BackendUploadResult.notAttempted();
    if (baseUrl == null ||
        record.photoUri == null ||
        record.photoUri!.isEmpty) {
      return const BackendUploadResult(
        attempted: false,
        success: false,
        errorType: BackendUploadErrorType.notConfigured,
        errorMessage: 'TC-Backend address or local photo is unavailable.',
      );
    }

    final resolvedClientFileId = clientFileId ?? const Uuid().v4();
    String? sha256;
    String? jobId;
    String? backendFileId;
    int? commonFileId;
    try {
      final file = File(record.photoUri!);
      if (!await file.exists()) {
        return BackendUploadResult(
          attempted: true,
          success: false,
          clientFileId: resolvedClientFileId,
          errorType: BackendUploadErrorType.uploadRejected,
          errorMessage: 'Local photo file is unavailable.',
        );
      }
      sha256 = await contentSha256(file);
      final upload = await _upload(
        baseUrl,
        file,
        resolvedClientFileId,
        sha256,
        metadata: metadata,
      );
      jobId = upload.jobId;
      backendFileId = upload.backendFileId;
      commonFileId = upload.commonFileId;
      if (backendFileId == null || commonFileId == null) {
        final completed = await _pollUploadJob(baseUrl, jobId);
        backendFileId ??= completed.backendFileId;
        commonFileId ??= completed.commonFileId;
      }
      // A2 compatibility: the public all-in-one result has historically
      // represented every ObservationRecord-create failure with this type.
      final _RecordResponse created;
      try {
        created = await _createRecord(
          baseUrl,
          commonFileId!,
          record,
          uploadJobId: jobId,
          includeCaptureFilters: includeCaptureFilters,
        );
      } on TcBackendUploadException catch (error) {
        return BackendUploadResult(
          attempted: true,
          success: false,
          clientFileId: resolvedClientFileId,
          contentSha256: sha256,
          uploadJobId: jobId,
          backendFileId: backendFileId,
          commonFileId: commonFileId,
          errorType: BackendUploadErrorType.recordCreateFailed,
          errorMessage: error.message,
        );
      }
      return BackendUploadResult(
        attempted: true,
        success: true,
        clientFileId: resolvedClientFileId,
        contentSha256: sha256,
        uploadJobId: jobId,
        backendFileId: backendFileId,
        commonFileId: commonFileId,
        backendRecordId: created.id,
        recordRevision: created.revision,
        captureFiltersConfirmed: created.captureFiltersConfirmed,
      );
    } on _UploadException catch (error) {
      return BackendUploadResult(
        attempted: true,
        success: false,
        clientFileId: resolvedClientFileId,
        contentSha256: sha256,
        uploadJobId: jobId,
        backendFileId: backendFileId,
        commonFileId: commonFileId,
        errorType: error.type,
        errorMessage: error.message,
      );
    } catch (_) {
      return BackendUploadResult(
        attempted: true,
        success: false,
        clientFileId: resolvedClientFileId,
        contentSha256: sha256,
        uploadJobId: jobId,
        backendFileId: backendFileId,
        commonFileId: commonFileId,
        errorType: BackendUploadErrorType.unreachable,
        errorMessage: 'TC-Backend connection failed.',
      );
    }
  }

  Future<String> contentSha256(File file) async {
    final stat = await file.stat();
    final cached = _hashCache[file.path];
    if (cached != null &&
        cached.length == stat.size &&
        cached.modified == stat.modified) {
      return cached.value;
    }
    final sink = _DigestSink();
    final converter = sha256.startChunkedConversion(sink);
    await for (final chunk in file.openRead()) {
      converter.add(chunk);
    }
    converter.close();
    final value = sink.value!.toString();
    _hashCache[file.path] = _HashCacheEntry(stat.size, stat.modified, value);
    return value;
  }

  Future<_UploadResponse> _upload(
    String baseUrl,
    File file,
    String clientFileId,
    String sha256, {
    TcBackendUploadMetadata? metadata,
  }) async {
    final request =
        http.MultipartRequest('POST', Uri.parse('$baseUrl/api/common/upload'))
          ..headers.addAll(await _authHeaders.build())
          ..fields['service_name'] = 'AstroJournal'
          ..fields['client_file_id'] = clientFileId
          ..fields['client_content_sha256'] = sha256
          ..fields.addAll(metadata?.toFields() ?? const <String, String>{})
          ..files.add(
            await http.MultipartFile.fromPath(
              'file',
              file.path,
              filename: path.basename(file.path),
            ),
          );
    final response = await _send(request);
    if (response.statusCode == 409) {
      throw const _UploadException(
        BackendUploadErrorType.idempotencyConflict,
        'Upload idempotency conflict.',
      );
    }
    final json = _responseMap(response, BackendUploadErrorType.uploadRejected);
    final jobId = _string(json['job_id']);
    if (jobId == null) {
      throw const _UploadException(
        BackendUploadErrorType.malformedResponse,
        'Upload response has no job_id.',
      );
    }
    return _UploadResponse(
      jobId,
      _string(json['backend_file_id']),
      _int(json['common_file_id']),
    );
  }

  Future<UploadJobResult> _getUploadJobStatus(
    String baseUrl,
    String jobId,
  ) async {
    final response = await _get(
      Uri.parse('$baseUrl/api/common/upload/jobs/$jobId'),
    );
    final map = _responseMap(response, BackendUploadErrorType.jobFailed);
    final raw = _string(map['status'])?.toUpperCase();
    final status = switch (raw) {
      'WAITING' => TcBackendUploadJobStatus.waiting,
      'PROCESSING' => TcBackendUploadJobStatus.processing,
      'COMPLETED' => TcBackendUploadJobStatus.completed,
      'FAILED' => TcBackendUploadJobStatus.failed,
      _ => throw const _UploadException(
        BackendUploadErrorType.malformedResponse,
        'Unknown upload job status.',
      ),
    };
    final fileId = _string(map['backend_file_id'] ?? map['file_id']);
    final commonFileId = _int(map['common_file_id']);
    if (status == TcBackendUploadJobStatus.completed && fileId == null) {
      throw const _UploadException(
        BackendUploadErrorType.malformedResponse,
        'Completed upload has no backend_file_id.',
      );
    }
    if (status == TcBackendUploadJobStatus.completed && commonFileId == null) {
      throw const _UploadException(
        BackendUploadErrorType.malformedResponse,
        'Completed upload has no valid common_file_id.',
      );
    }
    return UploadJobResult(
      uploadJobId: jobId,
      status: status,
      backendFileId: fileId,
      commonFileId: commonFileId,
      errorMessage: _string(map['error_message']),
    );
  }

  Future<UploadJobResult> _pollUploadJob(String baseUrl, String jobId) async {
    final started = DateTime.now();
    var interval = const Duration(seconds: 1);
    while (DateTime.now().difference(started) < maxPollDuration) {
      await _delay(interval);
      final result = await _getUploadJobStatus(baseUrl, jobId);
      if (result.status == TcBackendUploadJobStatus.completed) return result;
      if (result.status == TcBackendUploadJobStatus.failed) {
        throw _UploadException(
          BackendUploadErrorType.jobFailed,
          result.errorMessage ?? 'Upload job failed.',
        );
      }
      interval = const Duration(seconds: 2);
    }
    throw const _UploadException(
      BackendUploadErrorType.jobTimeout,
      'Upload job timed out.',
    );
  }

  Future<_RecordResponse> _createRecord(
    String baseUrl,
    int commonFileId,
    ShootingRecord record, {
    String? clientRecordId,
    String? uploadJobId,
    bool includeCaptureFilters = true,
  }) async {
    final payload = observationRecordPayload(
      record,
      commonFileId,
      clientRecordId: clientRecordId,
      uploadJobId: uploadJobId,
      includeCaptureFilters: includeCaptureFilters,
    );
    final request =
        http.Request('POST', Uri.parse('$baseUrl/api/astro/records'))
          ..headers.addAll(await _authHeaders.build(json: true))
          ..body = jsonEncode(payload);
    final response = await _send(request);
    final map = _responseMap(
      response,
      BackendUploadErrorType.recordCreateFailed,
    );
    final id = _string(map['record_id'] ?? map['id']);
    if (id == null) {
      throw const _UploadException(
        BackendUploadErrorType.malformedResponse,
        'ObservationRecord response has no record ID.',
      );
    }
    final revision = (map['revision'] as num?)?.toInt();
    final requested = CaptureFiltersField.fromMap(payload);
    final returned = CaptureFiltersField.fromMap(map);
    return _RecordResponse(
      id,
      revision,
      captureFiltersConfirmed: requested.isPresent
          ? returned.confirms(requested)
          : null,
    );
  }

  Map<String, dynamic> observationRecordPayload(
    ShootingRecord record,
    int commonFileId, {
    String? clientRecordId,
    String? uploadJobId,
    bool includeCaptureFilters = true,
  }) {
    final legacyEquipmentName = record.exif?.equipment.trim();
    final payload = <String, dynamic>{
      'file_id': commonFileId,
      if (uploadJobId != null) 'upload_job_id': uploadJobId,
      'catalog_object_id': record.celestialObjectId,
      'captured_at': record.capturedAt.toUtc().toIso8601String(),
      'latitude': record.exif?.lat,
      'longitude': record.exif?.lng,
      'location_name': record.location ?? record.exif?.locationName,
      'memo': record.memo,
      'favorite': record.isFavorite,
      'representative': record.isRepresentative,
      'equipment_id': record.equipmentId == null &&
              legacyEquipmentName != null &&
              legacyEquipmentName.isNotEmpty
          ? legacyEquipmentName
          : null,
      'equipment_ref_id': record.equipmentId,
      'integration_seconds':
          record.integrationSeconds ??
          MetadataFormat.integrationSecondsFromExposure(
            record.exif?.exposure ?? '',
          ),
      'address': record.exif?.address,
      if (includeCaptureFilters && record.exif?.captureFilters != null)
        CaptureFiltersField.key:
            CaptureFiltersField.present(record.exif?.captureFilters).toWire(),
    };
    if (clientRecordId != null) {
      payload['client_record_id'] = clientRecordId;
    }
    return payload;
  }

  Future<http.Response> _send(http.BaseRequest request) async {
    try {
      final response = await _client.send(request).timeout(requestTimeout);
      return http.Response.fromStream(response);
    } on TimeoutException {
      throw const _UploadException(
        BackendUploadErrorType.timeout,
        'TC-Backend request timed out.',
      );
    } on SocketException {
      throw const _UploadException(
        BackendUploadErrorType.network,
        'TC-Backend is unreachable.',
      );
    } on http.ClientException {
      throw const _UploadException(
        BackendUploadErrorType.network,
        'TC-Backend is unreachable.',
      );
    }
  }

  Future<http.Response> _get(Uri uri) async {
    try {
      return await _client
          .get(uri, headers: await _authHeaders.build())
          .timeout(requestTimeout);
    } on TimeoutException {
      throw const _UploadException(
        BackendUploadErrorType.timeout,
        'TC-Backend request timed out.',
      );
    } on SocketException {
      throw const _UploadException(
        BackendUploadErrorType.network,
        'TC-Backend is unreachable.',
      );
    } on http.ClientException {
      throw const _UploadException(
        BackendUploadErrorType.network,
        'TC-Backend is unreachable.',
      );
    }
  }

  Map<String, dynamic> _responseMap(
    http.Response response,
    BackendUploadErrorType errorType,
  ) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // Unlisted 4xx are treated as non-retryable bad requests.
      final type = switch (response.statusCode) {
        401 => BackendUploadErrorType.unauthorized,
        400 => BackendUploadErrorType.http400,
        409 => BackendUploadErrorType.http409,
        422 => BackendUploadErrorType.http422,
        >= 500 && <= 599 => BackendUploadErrorType.http5xx,
        _ => BackendUploadErrorType.http400,
      };
      throw _UploadException(
        type,
        'TC-Backend HTTP ${response.statusCode}.',
        statusCode: response.statusCode,
      );
    }
    if (response.body.isEmpty) {
      throw const _UploadException(
        BackendUploadErrorType.malformedResponse,
        'TC-Backend response is empty.',
      );
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) throw const FormatException();
      final map = Map<String, dynamic>.from(decoded);
      return map['data'] is Map
          ? Map<String, dynamic>.from(map['data'] as Map)
          : map;
    } on FormatException {
      throw const _UploadException(
        BackendUploadErrorType.malformedResponse,
        'TC-Backend response is malformed.',
      );
    }
  }
}

String? _string(Object? value) =>
    value?.toString().trim().isEmpty ?? true ? null : value.toString();

int? _int(Object? value) => value is int ? value : null;

class _HashCacheEntry {
  const _HashCacheEntry(this.length, this.modified, this.value);
  final int length;
  final DateTime modified;
  final String value;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

class _UploadResponse {
  const _UploadResponse(this.jobId, this.backendFileId, this.commonFileId);
  final String jobId;
  final String? backendFileId;
  final int? commonFileId;
}

class _RecordResponse {
  const _RecordResponse(this.id, this.revision, {this.captureFiltersConfirmed});
  final String id;
  final int? revision;
  final bool? captureFiltersConfirmed;
}

class TcBackendUploadException implements Exception {
  const TcBackendUploadException(this.type, this.message, {this.statusCode});
  final BackendUploadErrorType type;
  final String message;
  final int? statusCode;
}

typedef _UploadException = TcBackendUploadException;
