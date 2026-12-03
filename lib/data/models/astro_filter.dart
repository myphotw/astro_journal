enum AstroFilterType {
  infraredCut('IR-cut'),
  hydrogenAlphaOxygenIII('Hα/OIII'),
  sulfurIIOxygenIII('SII/OIII');

  const AstroFilterType(this.wireValue);
  final String wireValue;

  static AstroFilterType fromWire(Object? value) => values.firstWhere(
    (type) => type.wireValue == value,
    orElse: () => throw const FormatException('Unknown filter type.'),
  );
}

enum AstroFilterResourceKind {
  external('ExternalFilter'),
  builtIn('EquipmentBuiltInFilter'),
  link('EquipmentExternalFilterLink');

  const AstroFilterResourceKind(this.feedValue);
  final String feedValue;

  static AstroFilterResourceKind? fromFeed(String value) {
    for (final kind in values) {
      if (kind.feedValue == value) return kind;
    }
    return null;
  }
}

/// NAS identity and revision. No local draft is assigned a server ID.
sealed class AstroFilterResource {
  AstroFilterResource.fromJson(Map<String, dynamic> json)
    : id = parseAstroFilterId(json, 'id'),
      revision = filterRevision(json, 'revision'),
      createdAt = _date(json, 'created_at'),
      updatedAt = _date(json, 'updated_at'),
      deletedAt = json['deleted_at'] == null ? null : _date(json, 'deleted_at'),
      isDeleted = json['deleted_at'] != null || json['is_deleted'] == true;

  final String id;
  final int revision;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final bool isDeleted;
  AstroFilterResourceKind get kind;
  String? get equipmentId => null;
  String? get externalFilterId => null;

  static AstroFilterResource decode(
    AstroFilterResourceKind kind,
    Map<String, dynamic> json,
  ) => switch (kind) {
    AstroFilterResourceKind.external => ExternalFilter.fromJson(json),
    AstroFilterResourceKind.builtIn => EquipmentBuiltInFilter.fromJson(json),
    AstroFilterResourceKind.link => EquipmentExternalFilterLink.fromJson(json),
  };

  Map<String, Object?> toJson() => {
    'id': id,
    'revision': revision,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'deleted_at': deletedAt?.toUtc().toIso8601String(),
    if (isDeleted && deletedAt == null) 'is_deleted': true,
  };
}

final class ExternalFilter extends AstroFilterResource {
  ExternalFilter.fromJson(Map<String, dynamic> json)
    : type = AstroFilterType.fromWire(json['filter_type']),
      productName = filterProductName(json['product_name']),
      super.fromJson(json);

  final AstroFilterType type;
  final String productName;
  @override
  AstroFilterResourceKind get kind => AstroFilterResourceKind.external;

  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(), 'filter_type': type.wireValue, 'product_name': productName,
  };
}

final class EquipmentBuiltInFilter extends AstroFilterResource {
  EquipmentBuiltInFilter.fromJson(Map<String, dynamic> json)
    : equipmentId = parseAstroFilterId(json, 'equipment_id'),
      type = AstroFilterType.fromWire(json['filter_type']),
      productName = filterProductName(json['product_name']),
      super.fromJson(json);

  @override
  final String equipmentId;
  final AstroFilterType type;
  final String productName;
  @override
  AstroFilterResourceKind get kind => AstroFilterResourceKind.builtIn;

  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(), 'equipment_id': equipmentId,
    'filter_type': type.wireValue, 'product_name': productName,
  };
}

final class EquipmentExternalFilterLink extends AstroFilterResource {
  EquipmentExternalFilterLink.fromJson(Map<String, dynamic> json)
    : equipmentId = parseAstroFilterId(json, 'equipment_id'),
      externalFilterId = parseAstroFilterId(json, 'external_filter_id'),
      super.fromJson(json);

  @override
  final String equipmentId;
  @override
  final String externalFilterId;
  @override
  AstroFilterResourceKind get kind => AstroFilterResourceKind.link;

  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(), 'equipment_id': equipmentId,
    'external_filter_id': externalFilterId,
  };
}

enum AvailableFilterSource { builtIn, external }

final class AvailableEquipmentFilter {
  const AvailableEquipmentFilter({
    required this.source, required this.filterId, required this.type,
    required this.productName, this.linkId,
  });

  factory AvailableEquipmentFilter.fromJson(Map<String, dynamic> json) {
    final source = switch (json['source']) {
      'built_in' => AvailableFilterSource.builtIn,
      'external' => AvailableFilterSource.external,
      _ => throw const FormatException('Unknown available filter source.'),
    };
    final linkId = json['link_id'] == null ? null : parseAstroFilterId(json, 'link_id');
    if ((source == AvailableFilterSource.external) != (linkId != null)) {
      throw const FormatException('Invalid available filter link.');
    }
    return AvailableEquipmentFilter(
      source: source, filterId: parseAstroFilterId(json, 'filter_id'), linkId: linkId,
      type: AstroFilterType.fromWire(json['filter_type']),
      productName: filterProductName(json['product_name']),
    );
  }

  final AvailableFilterSource source;
  final String filterId;
  final String? linkId;
  final AstroFilterType type;
  final String productName;
}

enum AstroFilterAction { create, update, delete }

/// Durable command stored in the existing shared outbox payload.
final class AstroFilterMutation {
  AstroFilterMutation({
    required this.kind, required this.action, this.id, this.equipmentId,
    this.externalFilterId, this.expectedRevision, this.type, String? productName,
    this.idempotencyKey,
  }) : productName = productName == null ? null : filterProductName(productName) {
    final creating = action == AstroFilterAction.create;
    final deleting = action == AstroFilterAction.delete;
    final link = kind == AstroFilterResourceKind.link;
    final nested = kind != AstroFilterResourceKind.external;
    if ((equipmentId != null) != nested ||
        (externalFilterId != null) != (link && creating) ||
        (id != null) == creating ||
        (expectedRevision != null) == creating ||
        (expectedRevision != null && expectedRevision! < 1) ||
        (idempotencyKey != null && !(nested && creating)) ||
        (link && action == AstroFilterAction.update) ||
        ((deleting || link) && (type != null || this.productName != null)) ||
        (creating && !link && (type == null || this.productName == null)) ||
        (action == AstroFilterAction.update && type == null && this.productName == null)) {
      throw const FormatException('Invalid filter mutation.');
    }
    for (final id in [id, equipmentId, externalFilterId, idempotencyKey]) {
      if (id != null && !_uuid.hasMatch(id)) {
        throw const FormatException('Invalid filter mutation UUID.');
      }
    }
  }

  factory AstroFilterMutation.fromJson(Map<String, dynamic> json) {
    final kind = AstroFilterResourceKind.fromFeed(json['resource_type'] as String);
    if (kind == null) throw const FormatException('Unknown filter resource.');
    return AstroFilterMutation(
      kind: kind, action: AstroFilterAction.values.byName(json['action'] as String),
      id: json['resource_id'] as String?, equipmentId: json['equipment_id'] as String?,
      externalFilterId: json['external_filter_id'] as String?,
      expectedRevision: json['expected_revision'] as int?,
      type: json['filter_type'] == null ? null : AstroFilterType.fromWire(json['filter_type']),
      productName: json['product_name'] as String?,
      idempotencyKey: json['idempotency_key'] as String?,
    );
  }

  final AstroFilterResourceKind kind;
  final AstroFilterAction action;
  final String? id;
  final String? equipmentId;
  final String? externalFilterId;
  final int? expectedRevision;
  final AstroFilterType? type;
  final String? productName;
  final String? idempotencyKey;

  bool get nonIdempotentCreate => action == AstroFilterAction.create &&
      kind == AstroFilterResourceKind.external;

  Map<String, Object?> toJson() => {
    'resource_type': kind.feedValue, 'action': action.name,
    if (id != null) 'resource_id': id,
    if (equipmentId != null) 'equipment_id': equipmentId,
    if (externalFilterId != null) 'external_filter_id': externalFilterId,
    if (expectedRevision != null) 'expected_revision': expectedRevision,
    if (type != null) 'filter_type': type!.wireValue,
    if (productName != null) 'product_name': productName,
    if (idempotencyKey != null) 'idempotency_key': idempotencyKey,
  };
}

final _uuid = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive: false);

String parseAstroFilterId(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is String && _uuid.hasMatch(value)) return value.toLowerCase();
  throw FormatException('Invalid $key.');
}

int filterRevision(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is int && value > 0) return value;
  throw FormatException('Invalid $key.');
}

String filterProductName(Object? value) {
  if (value is String && value.trim().isNotEmpty && value.trim().runes.length <= 200) {
    return value.trim();
  }
  throw const FormatException('Invalid filter product name.');
}

DateTime _date(Map<String, dynamic> json, String key) {
  final value = json[key];
  final date = value is String ? DateTime.tryParse(value) : null;
  if (date == null) throw FormatException('Invalid $key.');
  return date;
}
