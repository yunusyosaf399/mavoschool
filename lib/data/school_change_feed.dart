import 'dart:convert';

/// Versioned change-feed protocol for encrypted read-only directory downloads.
/// A trusted producer must commit source changes, journal events and the head
/// atomically. A client timestamp or a local snapshot is not a server head.
/// Not used by operational queries, transactions or the upload outbox.
const schoolFeedSchema = 1;
const schoolFeedPageSize = 100;
const schoolFeedMaxChanges = 1000;
const schoolFeedReconcileInterval = Duration(hours: 24);
const _maxRevision = 9007199254740991;

const schoolFeedCollections = <String, String>{
  'Classes': 'classes',
  'Students': 'students',
  'Staff': 'staff',
};
const _fields = <String, Set<String>>{
  'Classes': {'name', 'section', 'active'},
  'Students': {'admissionNo', 'fullName', 'classId', 'rollNo', 'status', 'active'},
  'Staff': {'staffNo', 'fullName', 'roleType', 'designation', 'active'},
};

int schoolFeedRowLimit(String category) => category == 'Staff' ? 500 : 1000;
bool _validId(Object? value) => value is String && value.isNotEmpty &&
    value != '.' && value != '..' && !value.contains('/') &&
    utf8.encode(value).length <= 1500;
bool _revision(Object? value) =>
    value is int && value >= 0 && value <= _maxRevision;

class SchoolFeedResetRequired implements Exception {
  const SchoolFeedResetRequired(this.reason);
  final String reason;
  @override
  String toString() => 'Full school reconciliation required: $reason';
}

Never _reset(String reason) => throw SchoolFeedResetRequired(reason);

class SchoolFeedHead {
  const SchoolFeedHead({
    required this.category,
    required this.generation,
    required this.revision,
    required this.floor,
    required this.rowCount,
  });
  final String category, generation;
  final int revision, floor, rowCount;

  factory SchoolFeedHead.fromMap(String category, Map<String, dynamic>? map) {
    if (!schoolFeedCollections.containsKey(category) ||
        map == null || map['schemaVersion'] != schoolFeedSchema ||
        map['enabled'] != true || map['mode'] != 'atomic_v1' ||
        map['dirty'] == true || map['rebuildRequired'] == true ||
        map['category'] != category ||
        !_validId(map['generation']) || !_revision(map['revision']) ||
        !_revision(map['floor']) || !_revision(map['rowCount'])) {
      _reset('Feed unavailable or incompatible');
    }
    final revision = map['revision'] as int;
    final floor = map['floor'] as int;
    final count = map['rowCount'] as int;
    if (floor > revision || count > schoolFeedRowLimit(category)) {
      _reset('Feed outside supported bounds');
    }
    return SchoolFeedHead(
      category: category, generation: map['generation'] as String,
      revision: revision, floor: floor, rowCount: count,
    );
  }

  bool sameVersion(SchoolFeedHead other) =>
      category == other.category && generation == other.generation &&
      revision == other.revision && floor == other.floor &&
      rowCount == other.rowCount;
}

/// The scope is the existing verified account/permission scope, not a role
/// label. Persist with the same encrypted manifest as its projected rows.
class SchoolFeedCheckpoint {
  const SchoolFeedCheckpoint({
    required this.scope,
    required this.category,
    required this.generation,
    required this.revision,
    required this.reconciledAt,
  });
  final String scope, category, generation;
  final int revision;
  final DateTime reconciledAt;

  Map<String, dynamic> toMap() => {
    'schemaVersion': schoolFeedSchema,
    'scope': scope, 'category': category, 'generation': generation,
    'revision': revision,
    'reconciledAt': reconciledAt.millisecondsSinceEpoch,
  };

  static SchoolFeedCheckpoint? restore(Object? raw, String scope,
      String category) {
    if (raw is! Map || raw['schemaVersion'] != schoolFeedSchema ||
        raw['scope'] != scope || raw['category'] != category ||
        !schoolFeedCollections.containsKey(category) ||
        !_validId(raw['generation']) || !_revision(raw['revision']) ||
        raw['reconciledAt'] is! int) return null;
    try {
      return SchoolFeedCheckpoint(
        scope: scope, category: category, generation: raw['generation'] as String,
        revision: raw['revision'] as int,
        reconciledAt: DateTime.fromMillisecondsSinceEpoch(
            raw['reconciledAt'] as int, isUtc: true),
      );
    } catch (_) {
      return null;
    }
  }

  void validate(SchoolFeedHead head, String expectedScope, DateTime now) {
    final age = now.difference(reconciledAt);
    if (scope != expectedScope || category != head.category ||
        generation != head.generation || !_revision(revision) ||
        revision < head.floor || revision > head.revision ||
        age.isNegative || age >= schoolFeedReconcileInterval ||
        head.revision - revision > schoolFeedMaxChanges) {
      _reset('Checkpoint scope, generation, age or journal window changed');
    }
  }
}

class SchoolFeedResult {
  const SchoolFeedResult(this.rows, this.checkpoint);
  final List<Map<String, dynamic>> rows;
  final SchoolFeedCheckpoint checkpoint;
}

Map<String, dynamic> _validatedRow(String category, String id,
    Map<String, dynamic> fields) {
  final allowed = _fields[category];
  if (allowed == null || !_validId(id) ||
      fields.keys.any((key) => !allowed.contains(key))) {
    _reset('Invalid projected record');
  }
  for (final value in fields.values) {
    if (value is! String && value is! bool &&
        !(value is num && value.isFinite)) {
      _reset('Invalid projected value');
    }
  }
  return Map.unmodifiable({'id': id, ...fields});
}

Map<String, Map<String, dynamic>> _indexedRows(String category,
    Iterable<Map<String, dynamic>> rows) {
  final indexed = <String, Map<String, dynamic>>{};
  for (final row in rows) {
    final id = row['id'];
    if (id is! String || indexed.containsKey(id) ||
        indexed.length >= schoolFeedRowLimit(category)) {
      _reset('Invalid baseline or duplicate record');
    }
    final fields = Map<String, dynamic>.of(row)..remove('id');
    indexed[id] = _validatedRow(category, id, fields);
  }
  return indexed;
}

List<Map<String, dynamic>> _ordered(
    String category, Map<String, Map<String, dynamic>> indexed) {
  String name(Map<String, dynamic> row) => category == 'Classes'
      ? '${row['name'] ?? ''} ${row['section'] ?? ''}'.toLowerCase()
      : (row['fullName'] ?? '').toString().toLowerCase();
  final rows = indexed.values.toList()..sort((a, b) {
    final byName = name(a).compareTo(name(b));
    return byName != 0 ? byName : (a['id'] as String).compareTo(b['id'] as String);
  });
  return List.unmodifiable(rows);
}

/// A complete baseline is only valid if the trusted head is unchanged on
/// both sides of the authoritative source query. Never accept a capped list
/// or a partially downloaded baseline.
SchoolFeedResult schoolFeedBaseline({
  required String scope,
  required SchoolFeedHead before,
  required SchoolFeedHead after,
  required Iterable<Map<String, dynamic>> rows,
  required DateTime now,
}) {
  if (!before.sameVersion(after)) _reset('Source changed during baseline');
  final indexed = _indexedRows(before.category, rows);
  if (indexed.length != before.rowCount) _reset('Baseline row count mismatch');
  return SchoolFeedResult(_ordered(before.category, indexed),
      SchoolFeedCheckpoint(scope: scope, category: before.category,
          generation: before.generation, revision: before.revision,
          reconciledAt: now.toUtc()));
}

/// Each event has a unique, contiguous server revision. A delete is a
/// tombstone, not a missing row inferred from a timestamp query.
/// Nothing is applied to the caller's old rows on failure.
SchoolFeedResult applySchoolFeed({
  required String scope,
  required SchoolFeedHead head,
  required SchoolFeedCheckpoint checkpoint,
  required Iterable<Map<String, dynamic>> previousRows,
  required Iterable<Map<String, dynamic>> changes,
  required DateTime now,
}) {
  checkpoint.validate(head, scope, now);
  final indexed = _indexedRows(head.category, previousRows);
  var revision = checkpoint.revision;
  for (final change in changes) {
    if (revision >= head.revision || change['revision'] != revision + 1 ||
        change['generation'] != head.generation ||
        !_validId(change['recordId'])) {
      _reset('Missing, duplicate or out-of-order journal event');
    }
    final id = change['recordId'] as String;
    switch (change['operation']) {
      case 'delete':
        if (change['row'] != null || indexed.remove(id) == null) {
          _reset('Invalid deletion event');
        }
        break;
      case 'upsert':
        final raw = change['row'];
        if (raw is! Map<String, dynamic>) _reset('Missing projected row');
        indexed[id] = _validatedRow(head.category, id, raw);
        if (indexed.length > schoolFeedRowLimit(head.category)) {
          _reset('Directory exceeds download bound');
        }
        break;
      default:
        _reset('Unsupported journal operation');
    }
    revision++;
  }
  if (revision != head.revision || indexed.length != head.rowCount) {
    _reset('Incomplete journal or row count mismatch');
  }
  return SchoolFeedResult(_ordered(head.category, indexed),
      SchoolFeedCheckpoint(scope: scope, category: head.category,
          generation: head.generation, revision: revision,
          reconciledAt: checkpoint.reconciledAt));
}
