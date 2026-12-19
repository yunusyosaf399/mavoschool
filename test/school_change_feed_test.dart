import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_change_feed.dart';

void main() {
  final now = DateTime.utc(2026, 12, 6, 10);
  const scope = 'verified-owner-scope';
  SchoolFeedHead head(int revision, int count, {int floor = 0,
    String generation = 'g1'}) => SchoolFeedHead.fromMap('Students', {
    'schemaVersion': 1, 'enabled': true, 'mode': 'atomic_v1', 'category': 'Students',
    'generation': generation, 'revision': revision,
    'floor': floor, 'rowCount': count,
  });
  final initial = <Map<String, dynamic>>[
    {'id': 'A', 'fullName': 'Alice', 'active': true},
    {'id': 'B', 'fullName': 'Bob', 'active': true},
  ];
  final checkpoint = SchoolFeedCheckpoint(scope: scope, category: 'Students',
      generation: 'g1', revision: 10, reconciledAt: now);
  Map<String, dynamic> upsert(int revision, String id, String name) => {
    'generation': 'g1', 'revision': revision, 'recordId': id,
    'operation': 'upsert', 'row': {'fullName': name, 'active': true},
  };
  Map<String, dynamic> remove(int revision, String id) => {
    'generation': 'g1', 'revision': revision, 'recordId': id,
    'operation': 'delete',
  };
  SchoolFeedResult apply(SchoolFeedHead h, List<Map<String, dynamic>> changes,
      {SchoolFeedCheckpoint? saved, String? account, DateTime? at}) =>
      applySchoolFeed(scope: account ?? scope, head: h,
          checkpoint: saved ?? checkpoint, previousRows: initial,
          changes: changes, now: at ?? now);

  test('stable full baseline creates a revision-bound projected snapshot', () {
    final result = schoolFeedBaseline(scope: scope, before: head(10, 2),
        after: head(10, 2), rows: initial.reversed, now: now);
    expect(result.rows, initial);
    expect(result.checkpoint.revision, 10);
    expect(result.checkpoint.reconciledAt, now);
    expect(SchoolFeedCheckpoint.restore(result.checkpoint.toMap(), scope,
        'Students')?.revision, 10);
    expect(SchoolFeedCheckpoint.restore(result.checkpoint.toMap(), 'other',
        'Students'), isNull);
    expect(SchoolFeedCheckpoint.restore(result.checkpoint.toMap(), scope,
        'Staff'), isNull);
  });
  test('updates additions and deletions merge without changing original rows', () {
    final result = apply(head(13, 2), [
      upsert(11, 'A', 'Alicia'), remove(12, 'B'), upsert(13, 'C', 'Charlie'),
    ]);
    expect(result.rows, [
      {'id': 'A', 'fullName': 'Alicia', 'active': true},
      {'id': 'C', 'fullName': 'Charlie', 'active': true},
    ]);
    expect(initial[0]['fullName'], 'Alice');
    expect(initial.length, 2);
    expect(result.checkpoint.revision, 13);
    expect(result.checkpoint.reconciledAt, checkpoint.reconciledAt);
  });
  test('unchanged head keeps rows and does not advance full reconciliation age', () {
    final result = apply(head(10, 2), [], at: now.add(const Duration(hours: 2)));
    expect(result.rows, initial);
    expect(result.checkpoint.revision, 10);
    expect(result.checkpoint.reconciledAt, now);
  });
  test('gap duplicate out-of-order or incomplete journal requests full refresh', () {
    for (final changes in [
      [upsert(12, 'A', 'Changed')],
      [upsert(11, 'A', 'Changed'), upsert(11, 'A', 'Again')],
      [upsert(11, 'A', 'Changed')],
    ]) {
      expect(() => apply(head(12, 2), changes),
          throwsA(isA<SchoolFeedResetRequired>()));
    }
    expect(initial[0]['fullName'], 'Alice');
  });
  test('scope generation pruning age and excessive backlog require reset', () {
    expect(() => apply(head(10, 2), [], account: 'other'),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => apply(head(10, 2, generation: 'g2'), []),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => apply(head(11, 2, floor: 11), []),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => apply(head(10, 2), [], at: now.add(const Duration(days: 1))),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => apply(head(10, 2), [], at: now.subtract(const Duration(seconds: 1))),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => apply(head(1011, 2), []),
        throwsA(isA<SchoolFeedResetRequired>()));
  });
  test('partial baseline count mismatch and moving head fail closed', () {
    expect(() => schoolFeedBaseline(scope: scope, before: head(10, 2),
        after: head(11, 2), rows: initial, now: now),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => schoolFeedBaseline(scope: scope, before: head(10, 2),
        after: head(10, 2), rows: initial.take(1), now: now),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => apply(head(11, 2), [remove(11, 'B')]),
        throwsA(isA<SchoolFeedResetRequired>()));
  });
  test('private fields and nonexistent deletions cannot enter projected cache', () {
    final invalid = upsert(11, 'A', 'Changed');
    (invalid['row'] as Map<String, dynamic>)['guardianPhone'] = 'private';
    expect(() => apply(head(11, 2), [invalid]),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => apply(head(11, 2), [remove(11, 'missing')]),
        throwsA(isA<SchoolFeedResetRequired>()));
  });
  test('restore invalidation and non-atomic heads require reconciliation', () {
    final valid = <String,dynamic>{
      'schemaVersion':1,'enabled':true,'mode':'atomic_v1','category':'Students',
      'generation':'g1','revision':10,'floor':0,'rowCount':2,
    };
    for(final invalid in [
      {...valid,'dirty':true},
      {...valid,'rebuildRequired':true},
      {...valid,'mode':'staging_snapshot'},
      {...valid,'enabled':false},
    ]){
      expect(()=>SchoolFeedHead.fromMap('Students',invalid),
        throwsA(isA<SchoolFeedResetRequired>()));
    }
    expect(()=>apply(head(11,2,generation:'restored',floor:11),[]),
      throwsA(isA<SchoolFeedResetRequired>()));
  });
  test('disabled malformed or oversized server head is rejected', () {
    expect(() => SchoolFeedHead.fromMap('Students', null),
        throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => head(10, 1001), throwsA(isA<SchoolFeedResetRequired>()));
    expect(() => head(10, 2, floor: 11),
        throwsA(isA<SchoolFeedResetRequired>()));
  });
}
