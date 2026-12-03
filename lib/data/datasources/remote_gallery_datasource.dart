import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/capture_filters_field.dart';
import '../models/gallery_item.dart';
import '../../services/app_logger.dart';
import '../../services/tc_backend_auth_service.dart';

class RemoteGalleryException implements Exception {
  const RemoteGalleryException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'RemoteGalleryException: $message';
}

abstract class GalleryRemoteDataSource {
  Future<List<GalleryItem>> getGallery({Map<String, String>? query});
  Future<GalleryItem> getDetail(String recordId);
}

class RemoteGalleryDataSource implements GalleryRemoteDataSource {
  RemoteGalleryDataSource({
    required this.baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
    TcBackendAuthHeaders? authHeaders,
  }) : _client = client ?? http.Client(),
       _authHeaders =
           authHeaders ??
           TcBackendAuthHeaders(const EmptyTcBackendTokenStore());

  final String baseUrl;
  final http.Client _client;
  final Duration timeout;
  final TcBackendAuthHeaders _authHeaders;

  @override
  Future<List<GalleryItem>> getGallery({Map<String, String>? query}) async {
    // A gallery list is a complete snapshot, never an arbitrary starting page.
    // Offset pagination has no server snapshot token. Reject observable count
    // or page drift; equal-count concurrent replacements remain undetectable.
    final parameters = {...?query, 'page': '1'};
    final collected = <String, GalleryItem>{};
    int? total;
    int? pageSize;
    var page = 1;
    while (true) {
      final body = _object(await _get('/api/astro/gallery', query: parameters));
      final reportedTotal = body['total'];
      final reportedPage = body['page'];
      final reportedSize = body['page_size'];
      if (reportedTotal is! int ||
          reportedTotal < 0 ||
          reportedPage is! int ||
          reportedPage != page ||
          reportedSize is! int ||
          reportedSize <= 0 ||
          (total != null && total != reportedTotal) ||
          (pageSize != null && pageSize != reportedSize)) {
        throw const RemoteGalleryException(
          'Gallery pagination metadata is incomplete or changed.',
        );
      }
      total = reportedTotal;
      pageSize = reportedSize;
      final items = _items(body);
      final lastPage = total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
      if (items.length > pageSize ||
          (page < lastPage && items.length != pageSize) ||
          (total > 0 && items.isEmpty)) {
        throw const RemoteGalleryException('Gallery page is incomplete.');
      }
      for (final item in items) {
        final existing = collected[item.backendRecordId];
        // Keep first-seen ordering, but never replace a newer duplicate.
        if (existing == null || item.revision > existing.revision) {
          collected[item.backendRecordId] = item;
        }
      }
      if (page == lastPage) {
        if (collected.length != total) {
          throw const RemoteGalleryException(
            'Gallery total does not match collected records.',
          );
        }
        return collected.values.toList(growable: false);
      }
      page++;
      parameters['page'] = '$page';
      // Pin the server's first-page size without changing its default.
      parameters['page_size'] = '$pageSize';
    }
  }

  @override
  Future<GalleryItem> getDetail(String recordId) async {
    final json = _object(
      await _get('/api/astro/gallery/${Uri.encodeComponent(recordId)}'),
    );
    // Astro Gallery's `file_id` is the SHA-256 asset identity. Plate Solve
    // requires the positive CommonFile database identity exposed as `file_id`
    // by the canonical ObservationRecord API. Keep the two identities separate
    // and only enrich fields that Gallery did not already provide. A valid
    // Gallery Plate Solve status/result is canonical and must not be replaced
    // by an older ObservationRecord snapshot fetched for identity recovery.
    final needsCommonFileId = _positiveInt(json['common_file_id']) == null;
    final plateSolveStatus = _string(json['plate_solve_status'])?.toUpperCase();
    final galleryJobId = _string(json['plate_solve_job_id']);
    final galleryResult = GalleryItem.parsePlateSolveResult(
      json['plate_solve_result'],
    );
    final needsPlateSolveStatus = plateSolveStatus == null;
    final needsPlateSolveJobId =
        plateSolveStatus != null && galleryJobId == null;
    final needsPlateSolveResult =
        plateSolveStatus == 'COMPLETED' &&
        galleryResult?.hasOverlayCoordinates != true;
    if (needsCommonFileId ||
        needsPlateSolveStatus ||
        needsPlateSolveJobId ||
        needsPlateSolveResult) {
      if (needsCommonFileId) {
        AppLogger.info(
          'RemoteGalleryDataSource',
          'common_file_id recovery request '
              'backend_record_id=$recordId source=ObservationRecord detail',
        );
      }
      try {
        final record = _object(
          await _get('/api/astro/records/${Uri.encodeComponent(recordId)}'),
        );
        // Enrich an absent field only from the same record revision.
        final recordFilters = CaptureFiltersField.fromMap(record);
        if (!json.containsKey(CaptureFiltersField.key) &&
            recordFilters.isPresent &&
            (record['record_id'] ?? record['id']) == json['record_id'] &&
            record['revision'] != null &&
            record['revision'] == json['revision']) {
          json[CaptureFiltersField.key] = recordFilters.toWire();
        }
        if (needsCommonFileId) {
          final hasFileId = record.containsKey('file_id');
          final rawFileId = record['file_id'];
          final commonFileId = _positiveInt(rawFileId);
          AppLogger.info(
            'RemoteGalleryDataSource',
            'common_file_id recovery response '
                'backend_record_id=$recordId http=success '
                'file_id_present=$hasFileId '
                'file_id_type=${rawFileId?.runtimeType ?? "null"} '
                'parsed_common_file_id=${commonFileId ?? "null"}',
          );
          if (commonFileId != null) json['common_file_id'] = commonFileId;
        }
        final recordPlateSolveStatus = _string(record['plate_solve_status']);
        final plateSolveJobId = _string(record['plate_solve_job_id']);
        final sameOrUnknownJob =
            galleryJobId == null || galleryJobId == plateSolveJobId;
        if (needsPlateSolveStatus &&
            sameOrUnknownJob &&
            recordPlateSolveStatus != null) {
          json['plate_solve_status'] = recordPlateSolveStatus;
        }
        if (galleryJobId == null && plateSolveJobId != null) {
          json['plate_solve_job_id'] = plateSolveJobId;
        }
        if ((needsPlateSolveStatus || needsPlateSolveResult) &&
            galleryResult?.hasOverlayCoordinates != true &&
            sameOrUnknownJob &&
            (recordPlateSolveStatus == null ||
                recordPlateSolveStatus.toUpperCase() == 'COMPLETED')) {
          final fallback = GalleryItem.parsePlateSolveResult(
            record['plate_solve_result'],
          );
          if (fallback != null &&
              (fallback.hasOverlayCoordinates || galleryResult == null)) {
            json['plate_solve_result'] = record['plate_solve_result'];
          }
        }
      } on RemoteGalleryException catch (error) {
        if (needsCommonFileId) {
          AppLogger.info(
            'RemoteGalleryDataSource',
            'common_file_id recovery response '
                'backend_record_id=$recordId http=failure '
                'status_code=${error.statusCode ?? "transport_or_parse"} '
                'file_id_present=unknown file_id_type=unknown '
                'parsed_common_file_id=null',
          );
        }
        // Gallery detail remains usable when fallback enrichment is
        // unavailable; its canonical fields stay unchanged.
      }
    }
    final item = _item(json);
    final plateSolvePayload = json['plate_solve_result'];
    final payloadHasWcs =
        plateSolvePayload is Map &&
        (plateSolvePayload['wcs'] is Map ||
            plateSolvePayload['fits_wcs'] is Map ||
            plateSolvePayload['fitsWcs'] is Map);
    if (plateSolvePayload is Map) {
      AppLogger.info(
        'RemoteGalleryDataSource',
        '[WCS_DEBUG] gallery_detail backend_record_id=$recordId '
            'payload_wcs=$payloadHasWcs '
            'mapper_wcs=${item.plateSolve?.wcs != null} '
            'gallery_image=${item.plateSolve?.imageWidth ?? "null"}x'
            '${item.plateSolve?.imageHeight ?? "null"}',
      );
    }
    return item;
  }

  Future<dynamic> _get(String path, {Map<String, String>? query}) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    try {
      final response = await _client
          .get(uri, headers: await _authHeaders.build())
          .timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw RemoteGalleryException(
          'Gallery request failed with HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
        );
      }
      if (response.body.trim().isEmpty) {
        throw const RemoteGalleryException('Gallery response is empty.');
      }
      return jsonDecode(response.body);
    } on RemoteGalleryException {
      rethrow;
    } on TimeoutException {
      throw const RemoteGalleryException('Gallery request timed out.');
    } on SocketException {
      throw const RemoteGalleryException('Gallery backend is unreachable.');
    } on http.ClientException {
      throw const RemoteGalleryException('Gallery backend is unreachable.');
    } on FormatException {
      throw const RemoteGalleryException('Gallery response is malformed.');
    }
  }

  List<GalleryItem> _items(dynamic decoded) {
    dynamic value = decoded;
    if (value is Map) {
      value = value['items'] ?? value['results'] ?? value['data'];
      if (value is Map) {
        value = value['items'] ?? value['results'];
      }
    }
    if (value is! List) {
      throw const RemoteGalleryException('Gallery list is malformed.');
    }
    try {
      return value
          .map((item) => _item(Map<String, dynamic>.from(item as Map)))
          .toList(growable: false);
    } on RemoteGalleryException {
      rethrow;
    } on Object {
      throw const RemoteGalleryException('Gallery item is malformed.');
    }
  }

  Map<String, dynamic> _object(dynamic decoded) {
    dynamic value = decoded;
    if (value is Map && value['data'] is Map) value = value['data'];
    if (value is! Map) {
      throw const RemoteGalleryException('Gallery response is malformed.');
    }
    return Map<String, dynamic>.from(value);
  }

  GalleryItem _item(Map<String, dynamic> json) {
    try {
      return GalleryItem.fromJson(json);
    } on FormatException {
      throw const RemoteGalleryException('Gallery item is malformed.');
    }
  }

  int? _positiveInt(Object? value) {
    if (value is num && value.toInt() > 0) return value.toInt();
    final parsed = int.tryParse(value?.toString() ?? '');
    return parsed != null && parsed > 0 ? parsed : null;
  }

  String? _string(Object? value) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }
}
