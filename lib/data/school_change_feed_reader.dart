import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_change_feed.dart';
import 'database_usage.dart';

/// Bounded server-only reader for a future trusted directory feed. The
/// caller must verify the account permission scope before invoking it and
/// before committing its result. No client writes or SDK-cache fallbacks.
class SchoolChangeFeedReader {
  SchoolChangeFeedReader({FirebaseFirestore? firestore, FirebaseAuth? auth})
      : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  static const _server = GetOptions(source: Source.server);
  static const _timeout = Duration(seconds: 15);

  void _requireScope(String uid, bool Function() current) {
    if (_auth.currentUser?.uid != uid || !current()) {
      throw const SchoolFeedResetRequired('Account or permission scope changed');
    }
  }

  DocumentReference<Map<String, dynamic>> _head(String category) {
    final collection = schoolFeedCollections[category];
    if (collection == null) {
      throw const SchoolFeedResetRequired('Unsupported directory');
    }
    return _db.collection('school_sync_feeds').doc(collection);
  }

  Future<SchoolFeedHead> _readHead(String category, String uid,
      bool Function() current) async {
    _requireScope(uid, current);
    final snapshot = await _head(category).get(_server).timeout(_timeout);
    _requireScope(uid, current);
    if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites) {
      throw const SchoolFeedResetRequired('Feed head not server verified');
    }
    DatabaseUsage.instance.record('Incremental directory',reads:1,queries:1);
    return SchoolFeedHead.fromMap(category, snapshot.data());
  }

  Future<SchoolFeedResult> readChanges({
    required String category,
    required String uid,
    required String scope,
    required bool Function() current,
    required SchoolFeedCheckpoint checkpoint,
    required List<Map<String, dynamic>> rows,
  }) async {
    final head = await _readHead(category, uid, current);
    checkpoint.validate(head, scope, DateTime.now());
    final changes = <Map<String, dynamic>>[];
    final expected = head.revision - checkpoint.revision;
    final base = _head(category).collection('changes')
        .where('revision', isGreaterThan: checkpoint.revision)
        .where('revision', isLessThanOrEqualTo: head.revision)
        .orderBy('revision');
    QueryDocumentSnapshot<Map<String, dynamic>>? last;
    // Read one extra document at the final boundary to detect duplicates.
    while (expected > 0) {
      final query = last == null ? base : base.startAfterDocument(last);
      final page = await query.limit(schoolFeedPageSize)
          .get(_server).timeout(_timeout);
      _requireScope(uid, current);
      if (page.metadata.isFromCache || page.metadata.hasPendingWrites) {
        throw const SchoolFeedResetRequired('Journal not server verified');
      }
      DatabaseUsage.instance.record('Incremental directory',reads:page.docs.isEmpty?1:page.docs.length,queries:1);
      changes.addAll(page.docs.map((doc) => doc.data()));
      if (changes.length > expected) {
        throw const SchoolFeedResetRequired('Excess journal events');
      }
      if (page.docs.length < schoolFeedPageSize) break;
      last = page.docs.last;
    }
    if (expected > 0) {
      final after = await _readHead(category, uid, current);
      if (!head.sameVersion(after)) {
        throw const SchoolFeedResetRequired('Feed changed during download');
      }
    }
    _requireScope(uid, current);
    return applySchoolFeed(scope: scope, head: head, checkpoint: checkpoint,
        previousRows: rows, changes: changes, now: DateTime.now());
  }

  /// Baseline reads are explicit and bounded. The head must remain unchanged
  /// across the source query; a trusted producer guarantees atomicity.
  Future<SchoolFeedResult> readBaseline({
    required String category,
    required String uid,
    required String scope,
    required bool Function() current,
    required Map<String, dynamic> Function(String id,
        Map<String, dynamic> data) project,
  }) async {
    final before = await _readHead(category, uid, current);
    final source = schoolFeedCollections[category]!;
    final snapshot = await _db.collection(source)
        .limit(schoolFeedRowLimit(category) + 1)
        .get(_server).timeout(_timeout);
    _requireScope(uid, current);
    if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites ||
        snapshot.docs.length > schoolFeedRowLimit(category)) {
      throw const SchoolFeedResetRequired('Source baseline incomplete');
    }
    DatabaseUsage.instance.record('Incremental directory',reads:snapshot.docs.isEmpty?1:snapshot.docs.length,queries:1);
    final rows = snapshot.docs.map((doc) => project(doc.id, doc.data())).toList();
    final after = await _readHead(category, uid, current);
    _requireScope(uid, current);
    return schoolFeedBaseline(scope: scope, before: before, after: after,
        rows: rows, now: DateTime.now());
  }
}
