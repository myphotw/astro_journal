import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:astro_journal/data/models/backend_upload_result.dart';
import 'package:astro_journal/data/models/capture_filters_field.dart';
import 'package:astro_journal/data/models/exif_info.dart';
import 'package:astro_journal/data/models/shooting_record.dart';
import 'package:astro_journal/services/tc_backend_settings_service.dart';
import 'package:astro_journal/services/tc_backend_upload_service.dart';

void main() {
  late Directory temp;
  late File photo;
  late TcBackendSettingsService settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = TcBackendSettingsService();
    temp = await Directory.systemTemp.createTemp('astro_upload_test_');
    photo = File('${temp.path}/sample.jpg');
    await photo.writeAsBytes(utf8.encode('astro-journal-photo'));
  });
  tearDown(() => temp.delete(recursive: true));

  ShootingRecord record() => ShootingRecord(
    id: 'local-record',
    celestialObjectId: 'M42',
    capturedAt: DateTime.parse('2026-01-02T03:04:05+09:00'),
    photoUri: photo.path,
    memo: 'Orion',
    location: 'Seoul',
    createdAt: DateTime.now(),
    isFavorite: true,
    isRepresentative: true,
  );

  test('disabled backend makes no network call', () async {
    var calls = 0;
    final service = TcBackendUploadService(
      settingsService: settings,
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', 500);
      }),
    );
    final result = await service.uploadRecord(record());
    expect(result.attempted, isFalse);
    expect(calls, 0);
  });

  test('record CREATE payload maps canonical Gallery general info', () {
    final service = TcBackendUploadService(settingsService: settings);
    final payload = service.observationRecordPayload(
      ShootingRecord(
        id: 'local-record',
        celestialObjectId: 'M42',
        capturedAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
        createdAt: DateTime.utc(2026, 1, 2),
        exif: const ExifInfo(
          filename: 'm42.fit',
          size: '',
          date: '',
          equipment: 'Canonical Draco',
          equipmentId: '11111111-1111-4111-8111-111111111111',
          focal: '',
          fstop: '',
          exposure: '1분30초',
          integrationSeconds: 90,
          iso: '',
          resolution: '',
          address: 'Seoul Observatory',
        ),
      ),
      178,
    );

    expect(payload['equipment_id'], isNull);
    expect(
      payload['equipment_ref_id'],
      '11111111-1111-4111-8111-111111111111',
    );
    expect(payload['integration_seconds'], 90);
    expect(payload['address'], 'Seoul Observatory');
    expect(payload, isNot(contains('equipment_name_snapshot')));
  });

  test('uploads, polls and creates an observation record', () async {
    await settings.save(
      const TcBackendSettings(
        baseUrl: 'https://backend.example',
        enabled: true,
      ),
    );
    final requests = <http.Request>[];
    final service = TcBackendUploadService(
      settingsService: settings,
      delay: (_) async {},
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path.endsWith('/upload')) {
          return http.Response(
            jsonEncode({'job_id': 'job-1', 'status': 'WAITING'}),
            200,
          );
        }
        if (request.url.path.endsWith('/jobs/job-1')) {
          return http.Response(
            jsonEncode({
              'status': 'COMPLETED',
              'backend_file_id': 'sha-file',
              'common_file_id': 178,
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'record_id': 'record-1', 'revision': 2}),
          201,
        );
      }),
    );
    final result = await service.uploadRecord(
      record(),
      metadata: const TcBackendUploadMetadata(
        observationDate: '2026-01-02',
        canonicalTargetId: 'M42',
        targetDisplayName: 'Orion Nebula',
      ),
    );
    expect(result.success, isTrue);
    expect(result.uploadJobId, 'job-1');
    expect(result.backendFileId, 'sha-file');
    expect(result.commonFileId, 178);
    expect(result.backendRecordId, 'record-1');
    expect(result.recordRevision, 2);
    final body = jsonDecode(requests.last.body) as Map<String, dynamic>;
    expect(body['file_id'], 178);
    expect(body['file_id'], isA<int>());
    expect(body['upload_job_id'], 'job-1');
    expect(body['catalog_object_id'], 'M42');
    expect(body['captured_at'], '2026-01-01T18:04:05.000Z');
    expect(body['location_name'], 'Seoul');
    final uploadBody = requests.first.body;
    expect(_multipartField(uploadBody, 'service_name'), 'AstroJournal');
    expect(_multipartField(uploadBody, 'observation_date'), '2026-01-02');
    expect(_multipartField(uploadBody, 'canonical_target_id'), 'M42');
    expect(_multipartField(uploadBody, 'target_display_name'), 'Orion Nebula');
    expect(
      _multipartField(uploadBody, 'client_content_sha256'),
      matches(RegExp(r'^[0-9a-f]{64}$')),
    );
  });

  test('omits empty optional upload metadata fields', () async {
    await settings.save(
      const TcBackendSettings(
        baseUrl: 'https://backend.example',
        enabled: true,
      ),
    );
    late http.Request sent;
    final service = TcBackendUploadService(
      settingsService: settings,
      client: MockClient((request) async {
        sent = request;
        return http.Response(
          jsonEncode({
            'job_id': 'job-1',
            'backend_file_id': 'logical-file',
            'common_file_id': 178,
          }),
          200,
        );
      }),
    );

    final started = await service.startUpload(
      record(),
      clientFileId: 'stable-client-id',
      metadata: const TcBackendUploadMetadata(
        observationDate: ' ',
        canonicalTargetId: '',
      ),
    );

    expect(started.backendFileId, 'logical-file');
    expect(started.commonFileId, 178);
    expect(sent.body, isNot(contains('name="observation_date"')));
    expect(sent.body, isNot(contains('name="canonical_target_id"')));
    expect(sent.body, isNot(contains('name="target_display_name"')));
  });

  test('fallback create uses each immediate upload response job ID', () async {
    await settings.save(
      const TcBackendSettings(baseUrl: 'https://backend.example', enabled: true),
    );
    const jobIds = [
      '11111111-1111-4111-8111-111111111111',
      '22222222-2222-4222-8222-222222222222',
    ];
    var uploadCount = 0;
    final createBodies = <Map<String, dynamic>>[];
    final service = TcBackendUploadService(
      settingsService: settings,
      client: MockClient((request) async {
        if (request.url.path == '/api/common/upload') {
          return http.Response(
            jsonEncode({
              'job_id': jobIds[uploadCount++],
              'backend_file_id': 'sha-file',
              'common_file_id': 178,
            }),
            200,
          );
        }
        expect(request.method, 'POST');
        expect(request.url.path, '/api/astro/records');
        createBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('{"record_id":"record-1"}', 201);
      }),
    );

    for (final jobId in jobIds) {
      final result = await service.uploadRecord(record());
      expect(result.success, isTrue);
      expect(result.uploadJobId, jobId);
    }
    expect(uploadCount, 2);
    expect(createBodies.map((body) => body['upload_job_id']), jobIds);
    expect(createBodies.map((body) => body['file_id']), [178, 178]);
  });

  test('record POST distinguishes selected filters, empty selection and unconfirmed replay', () async {
    await settings.save(const TcBackendSettings(baseUrl: 'https://backend.example', enabled: true));
    const selected = [
      {
        'source': 'built_in',
        'filterId': '11111111-1111-4111-8111-111111111111',
        'filterType': 'IR-cut',
        'productNameSnapshot': 'Internal',
      },
      {
        'source': 'external',
        'filterId': '22222222-2222-4222-8222-222222222222',
        'filterType': 'Hα/OIII',
        'productNameSnapshot': 'External',
      },
    ];
    final bodies = <Map<String, dynamic>>[];
    final service = TcBackendUploadService(
      settingsService: settings,
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        final replay = body['client_record_id'] == 'selected';
        // A duplicate client_record_id returns the original snapshot, not
        // the newer request body.
        return http.Response(
          jsonEncode({
            'record_id': 'server-record',
            'revision': 2,
            if (body['client_record_id'] != 'old-server')
              'capture_filters': replay ? selected : body['capture_filters'],
          }),
          201,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    Future<ObservationRecordResult> send(String key, List<Object?> value) {
      final filters = CaptureFiltersField.fromMap({'capture_filters': value}).value;
      final exif = ExifInfo.placeholder(filename: 'sample.jpg').copyWith(captureFilters: filters);
      return service.createObservationRecord(record().copyWith(exif: exif), 178, clientRecordId: key);
    }
    final created = await send('selected', selected);
    final replay = await send('selected', []);
    final noFilters = await send('empty', []);
    final oldServer = await send('old-server', selected);
    expect(created.backendRecordId, 'server-record');
    expect(created.revision, 2);
    expect(created.captureFiltersConfirmed, isTrue);
    expect(replay.captureFiltersConfirmed, isFalse);
    expect(noFilters.captureFiltersConfirmed, isTrue);
    expect(oldServer.captureFiltersConfirmed, isFalse);
    expect(bodies.map((body) => body['capture_filters']), [selected, [], [], selected]);
  });

  test('stage create forwards client_record_id and optional upload_job_id', () async {
    await settings.save(
      const TcBackendSettings(
        baseUrl: 'https://backend.example',
        enabled: true,
      ),
    );
    final requests = <http.Request>[];
    final service = TcBackendUploadService(
      settingsService: settings,
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(
          jsonEncode({'record_id': 'record-1', 'revision': 2}),
          201,
        );
      }),
    );

    await service.createObservationRecord(
      record(),
      178,
      clientRecordId: 'durable-client-record',
      uploadJobId: '11111111-1111-4111-8111-111111111111',
    );
    await service.createObservationRecord(
      record(),
      178,
      clientRecordId: 'durable-client-record',
    );

    expect(requests, hasLength(2));
    final body = jsonDecode(requests.first.body) as Map<String, dynamic>;
    final legacyBody = jsonDecode(requests.last.body) as Map<String, dynamic>;
    expect(body['file_id'], 178);
    expect(body['file_id'], isA<int>());
    expect(body['client_record_id'], 'durable-client-record');
    expect(body.remove('upload_job_id'), '11111111-1111-4111-8111-111111111111');
    expect(legacyBody, isNot(contains('upload_job_id')));
    expect(legacyBody, body);
  });

  test('returns job failure and lowercase streaming SHA-256', () async {
    await settings.save(
      const TcBackendSettings(
        baseUrl: 'https://backend.example',
        enabled: true,
      ),
    );
    final service = TcBackendUploadService(
      settingsService: settings,
      delay: (_) async {},
      client: MockClient(
        (request) async => request.url.path.endsWith('/upload')
            ? http.Response(jsonEncode({'job_id': 'job-fail'}), 200)
            : http.Response(jsonEncode({'status': 'FAILED'}), 200),
      ),
    );
    final hash = await service.contentSha256(photo);
    expect(hash, matches(RegExp(r'^[0-9a-f]{64}$')));
    final result = await service.uploadRecord(record());
    expect(result.errorType, BackendUploadErrorType.jobFailed);
  });

  test('handles upload conflict and record creation failure', () async {
    await settings.save(
      const TcBackendSettings(
        baseUrl: 'https://backend.example',
        enabled: true,
      ),
    );
    final conflict = TcBackendUploadService(
      settingsService: settings,
      client: MockClient((_) async => http.Response('{}', 409)),
    );
    expect(
      (await conflict.uploadRecord(record())).errorType,
      BackendUploadErrorType.idempotencyConflict,
    );

    final recordFailure = TcBackendUploadService(
      settingsService: settings,
      delay: (_) async {},
      client: MockClient((request) async {
        if (request.url.path.endsWith('/upload')) {
          return http.Response(
            jsonEncode({
              'job_id': 'done',
              'backend_file_id': 'file',
              'common_file_id': 178,
            }),
            200,
          );
        }
        return http.Response('{}', 500);
      }),
    );
    expect(
      (await recordFailure.uploadRecord(record())).errorType,
      BackendUploadErrorType.recordCreateFailed,
    );
  });

  test(
    'polling continues from WAITING and PROCESSING until completed',
    () async {
      await settings.save(
        const TcBackendSettings(
          baseUrl: 'https://backend.example',
          enabled: true,
        ),
      );
      for (final initial in ['WAITING', 'PROCESSING']) {
        var calls = 0;
        final service = TcBackendUploadService(
          settingsService: settings,
          delay: (_) async {},
          client: MockClient((_) async {
            calls++;
            return http.Response(
              jsonEncode(
                calls == 1
                    ? {'status': initial}
                    : {
                        'status': 'COMPLETED',
                        'backend_file_id': 'file-$initial',
                        'common_file_id': 178,
                      },
              ),
              200,
            );
          }),
        );
        final result = await service.pollUploadJob('job-$initial');
        expect(result.status, TcBackendUploadJobStatus.completed);
        expect(result.backendFileId, 'file-$initial');
        expect(result.commonFileId, 178);
        expect(calls, 2);
      }
    },
  );

  test(
    'polling rejects malformed, failed, and unknown job responses',
    () async {
      await settings.save(
        const TcBackendSettings(
          baseUrl: 'https://backend.example',
          enabled: true,
        ),
      );
      Future<void> expectJob(
        Map<String, dynamic> body,
        BackendUploadErrorType type,
      ) async {
        final service = TcBackendUploadService(
          settingsService: settings,
          delay: (_) async {},
          client: MockClient((_) async => http.Response(jsonEncode(body), 200)),
        );
        await expectLater(
          service.pollUploadJob('job'),
          throwsA(
            isA<TcBackendUploadException>().having((e) => e.type, 'type', type),
          ),
        );
      }

      await expectJob({
        'status': 'COMPLETED',
      }, BackendUploadErrorType.malformedResponse);
      await expectJob({
        'status': 'COMPLETED',
        'backend_file_id': 'logical-file',
      }, BackendUploadErrorType.malformedResponse);
      await expectJob({
        'status': 'COMPLETED',
        'backend_file_id': 'logical-file',
        'common_file_id': '178',
      }, BackendUploadErrorType.malformedResponse);
      await expectJob({'status': 'FAILED'}, BackendUploadErrorType.jobFailed);
      await expectJob({
        'status': 'UNKNOWN',
      }, BackendUploadErrorType.malformedResponse);
    },
  );
}

String? _multipartField(String body, String name) =>
    RegExp('name="$name"\\r?\\n\\r?\\n([^\\r\\n]*)').firstMatch(body)?.group(1);
