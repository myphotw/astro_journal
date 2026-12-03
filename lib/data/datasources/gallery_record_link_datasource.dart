import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../core/constants/database_constants.dart';
import '../database/app_database.dart';
import '../models/capture_filters_field.dart';

abstract class GalleryRecordLinkDataSource {
  Future<Map<String, String>> localIdsByBackendRecordId();
}

abstract interface class GalleryCaptureFilterAcknowledgements {
  Future<Set<String>> confirmedCaptureFilterRecords({String? backendRecordId});
}

class SyncOutboxGalleryRecordLinkDataSource
    implements GalleryRecordLinkDataSource, GalleryCaptureFilterAcknowledgements {
  factory SyncOutboxGalleryRecordLinkDataSource({Database? database}) =>
      SyncOutboxGalleryRecordLinkDataSource._(database);

  SyncOutboxGalleryRecordLinkDataSource._(this._database);

  Database? _database;

  Future<Database> get _db async {
    _database = await AppDatabase.resolve(_database);
    return _database!;
  }

  @override
  Future<Map<String, String>> localIdsByBackendRecordId() async {
    final rows = await (await _db).query(
      DatabaseConstants.tableSyncOutbox,
      columns: const ['backend_record_id', 'local_record_id'],
      where:
          "operation_type='PHOTO_UPLOAD_AND_RECORD' "
          'AND backend_record_id IS NOT NULL '
          'AND local_record_id IS NOT NULL '
          "AND state!='CANCELLED'",
      orderBy:
          "CASE WHEN state='SYNCED' THEN 0 ELSE 1 END, "
          'updated_at DESC, id DESC',
    );
    final links = <String, String>{};
    for (final row in rows) {
      links.putIfAbsent(
        row['backend_record_id'] as String,
        () => row['local_record_id'] as String,
      );
    }
    return links;
  }

  @override
  Future<Set<String>> confirmedCaptureFilterRecords({String? backendRecordId}) async {
    final rows = await (await _db).query(
      DatabaseConstants.tableSyncOutbox,
      columns: const ['backend_record_id', 'payload_json'],
      where: "operation_type IN ('PHOTO_UPLOAD_AND_RECORD','RECORD_PATCH') "
          "AND backend_record_id IS NOT NULL AND state='SYNCED' "
          "AND payload_json LIKE ?"
          "${backendRecordId == null ? '' : ' AND backend_record_id = ?'}",
      whereArgs: [
        '%"${CaptureFiltersField.syncKey}":"${CaptureFiltersField.confirmed}"%',
        if (backendRecordId != null) backendRecordId,
      ],
    );
    final confirmed = <String>{};
    for (final row in rows) {
      try {
        final payload = jsonDecode(row['payload_json'] as String);
        if (payload is Map &&
            payload[CaptureFiltersField.syncKey] == CaptureFiltersField.confirmed) {
          confirmed.add(row['backend_record_id'] as String);
        }
      } on FormatException {
        // A corrupt legacy Outbox payload is not server confirmation.
      }
    }
    return confirmed;
  }
}

class EmptyGalleryRecordLinkDataSource implements GalleryRecordLinkDataSource {
  const EmptyGalleryRecordLinkDataSource();

  @override
  Future<Map<String, String>> localIdsByBackendRecordId() async => const {};
}
