import 'school_admin_client.dart';
import 'school_tenant_scope.dart';
import 'database_usage.dart';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_sync_session.dart';

/// Small typed model for the school's long-lived class/section catalog.
class SchoolClass {
  const SchoolClass({
    required this.id,
    required this.name,
    required this.section,
    required this.active,
  });

  final String id;
  final String name;
  final String section;
  final bool active;

  String get label => section.isEmpty ? name : '$name – $section';

  factory SchoolClass.fromSnapshot(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data() ?? <String, dynamic>{};
    return SchoolClass(
      id: snapshot.id,
      name: (data['name'] as String?) ?? '',
      section: (data['section'] as String?) ?? '',
      active: data['active'] != false,
    );
  }
}

String studentListName(String name,String guardian){
  final g=guardian.trim();
  return g.isEmpty?name.trim():name.trim()+' | '+g;
}
String studentClassLabel(String id){
  if(id.trim().isEmpty)return 'Class not set';
  return id.split('-').where((part)=>part.isNotEmpty).map((part)=>part.toLowerCase()=='kg'?'KG':part.length==1?part.toUpperCase():part[0].toUpperCase()+part.substring(1)).join(' ');
}

const studentEnrollmentLabels=<String,String>{
  'active':'Active','graduated':'Graduated','withdrawn':'Withdrawn','dismissed':'Dismissed',
  'archived':'Archived (unclassified)','draft':'Admission draft',
};
String studentEnrollmentStatus(String admissionStatus,bool active,String? stored){
  if(admissionStatus=='draft')return 'draft';
  if(stored!=null&&const ['active','graduated','withdrawn','dismissed'].contains(stored))return stored;
  return active?'active':'archived';
}
class StudentRecord {
  const StudentRecord({
    required this.id,
    required this.admissionNo,
    required this.fullName,
    required this.classId,
    required this.guardianName,
    required this.guardianPhone,
    required this.gender,
    required this.rollNo,
    required this.active,
    this.status = 'admitted',
    this.enrollmentStatus,
    this.lastStatusChangeId='',
    this.academicYear='',
    this.photoPath,
  });

  final String id;
  final String admissionNo;
  final String fullName;
  final String classId;
  final String guardianName;
  final String guardianPhone;
  final String gender;
  final String rollNo;
  final bool active;
  final String status;
  final String? enrollmentStatus;
  final String lastStatusChangeId;
  final String academicYear;
  String get lifecycle=>studentEnrollmentStatus(status,active,enrollmentStatus);
  final String? photoPath;
  bool get isDraft => status == 'draft';
  String get listName => studentListName(fullName,guardianName);

  factory StudentRecord.fromSnapshot(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data() ?? <String, dynamic>{};
    return StudentRecord(
      id: snapshot.id,
      admissionNo: (data['admissionNo'] as String?) ?? snapshot.id,
      fullName: (data['fullName'] as String?) ?? '',
      classId: (data['classId'] as String?) ?? '',
      guardianName: (data['guardianName'] as String?) ?? '',
      guardianPhone: (data['guardianPhone'] as String?) ?? '',
      gender: (data['gender'] as String?) ?? 'Not specified',
      rollNo: (data['rollNo'] as String?) ?? '',
      active: data['active'] != false,
      status: (data['status'] as String?) ?? 'admitted',
      enrollmentStatus:data['enrollmentStatus'] as String?,
      lastStatusChangeId:(data['lastStatusChangeId'] as String?)??'',
      academicYear: ((data['details'] is Map && (data['details'] as Map)['academic'] is Map) ? ((data['details'] as Map)['academic'] as Map)['academicYear'] : null)?.toString()??'',
      photoPath: data['photoPath'] as String?,
    );
  }
}

class SchoolSummary {
  const SchoolSummary({required this.students, required this.classes});
  final int students;
  final int classes;
}

/// Keep admission number as a stable document ID to reject duplicates.
String normalizedAdmissionNo(String value) =>
    value.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');

bool validAdmissionNo(String value) =>
    RegExp(r'^[A-Z0-9-]{1,24}$').hasMatch(normalizedAdmissionNo(value));

String classDocumentId(String name, String section) {
  final key = [name.trim(), section.trim()].where((s) => s.isNotEmpty).join('-');
  return key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
}

class SchoolRepository {
  SchoolRepository({FirebaseFirestore? firestore, SchoolTenantScope? tenant})
      : _db = firestore ?? FirebaseFirestore.instance, _tenant = tenant;
  Future<Map<String,dynamic>> _adminRequest(String action, Map<String,dynamic> values) {
    if (_tenant != null) {
      if (!(<String>['directoryCreateClass','directorySetClassActive',if(SchoolTenantScope.studentExitEnabled)'directorySetStudentStatus']).contains(action)) throw StateError('Tenant administration action is not enabled yet');
      return SchoolAdminClient().request(action, values, _tenant.schoolId);
    }
    return SchoolAdminClient().request(action, values);
  }
  final SchoolTenantScope? _tenant;
  CollectionReference<Map<String,dynamic>> _collection(String name) =>
      _tenant?.collection(name) ?? _db.collection(name);

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _classes =>
      _collection('classes');

  CollectionReference<Map<String, dynamic>> get _students =>
      _collection('students');

  // A single listener performs the initial server read and receives changes.
  // Never publish an unverified disk snapshot or a pending local write:
  // Firestore's cache can contain records from a previous signed-in account.
  Stream<List<T>> _watchVerified<T>(
    Query<Map<String,dynamic>> query,
    T Function(DocumentSnapshot<Map<String,dynamic>>) decode,
  ) async* {
    final shared=_tenant == null ? SchoolSyncSession.instance.watchQuery(query) : null;
    if(shared!=null){
      await for(final docs in shared){
        yield List<T>.unmodifiable(docs.map(decode));
      }
      return;
    }
    // Unsupported queries and accounts without active synchronization keep
    // using the original server-verified listener.
    var verified=false;
    await for(final snapshot in query.snapshots(includeMetadataChanges:true)
        .where((s)=>!s.metadata.isFromCache&&!s.metadata.hasPendingWrites)
        .timeout(const Duration(seconds:15),onTimeout:(sink){
          if(!verified){
            sink.addError(TimeoutException('Unable to verify school records with the server.'));
            sink.close();
          }
        })){
      verified=true;
      yield List<T>.unmodifiable(snapshot.docs.map(decode));
    }
  }

  Stream<List<SchoolClass>> watchClasses() =>
      _watchVerified(_classes.orderBy('sortKey'),SchoolClass.fromSnapshot);

  Stream<List<StudentRecord>> watchStudents() =>
      _watchVerified(_students.orderBy('fullName').limit(1000),StudentRecord.fromSnapshot);

  Future<SchoolSummary> loadSummary() async {
    final totals = await Future.wait([
      _students.count().get(),
      _classes.count().get(),
    ]);
    return SchoolSummary(
      students: totals[0].count ?? 0,
      classes: totals[1].count ?? 0,
    );
  }

  /// Explicit server read to distinguish offline/permission failures from
  /// an empty class list. Nothing is written during this check.
  Future<void> verifyFirestoreConnection() async {
    await _classes
        .limit(1)
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 15));
  }

  Future<void> createClass({required String name, String section = ''}) async {
    final cleanName = name.trim();
    final cleanSection = section.trim().toUpperCase();
    final id = classDocumentId(cleanName, cleanSection);
    if (cleanName.isEmpty || id.isEmpty) {
      throw ArgumentError('Enter a valid class name.');
    }
    if(_tenant != null || SchoolAdminClient.atomicDirectoryWrites){
      await _adminRequest('directoryCreateClass',{'name':cleanName,'section':cleanSection});
      return;
    }
    final ref = _classes.doc(id);
    await _db.runTransaction((transaction) async {
      final existing = await transaction.get(ref);
      if (existing.exists) {
        throw StateError('This class and section already exist.');
      }
      transaction.set(ref, {
        'name': cleanName,
        'section': cleanSection,
        'sortKey': [cleanName, cleanSection].join(' ').toLowerCase(),
        'active': true,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
    DatabaseUsage.instance.record('Class management',reads:1,writes:1);
  }

  Future<void> setClassActive(String id, bool active) async {
    if(_tenant != null || SchoolAdminClient.atomicDirectoryWrites){
      await _adminRequest('directorySetClassActive',{'id':id,'active':active});
      return;
    }
    await _classes.doc(id).update({
      'active': active,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    DatabaseUsage.instance.record('Class management',writes:1);
  }

  DocumentReference<Map<String, dynamic>> _rosterRef(
    String classId, String studentId,
  ) => _collection('class_rosters').doc(classId)
      .collection('students').doc(studentId);

  Map<String, dynamic> _rosterFields({
    required String studentId,
    required String fullName,
    String guardianName='',
    required String rollNo,
    required String classId,
    required bool active,
  }) => {
    'studentId': studentId,
    'fullName': fullName,
    'guardianName': guardianName,
    'rollNo': rollNo,
    'classId': classId,
    'active': active,
    'updatedAt': FieldValue.serverTimestamp(),
  };

  /// One-time owner migration for existing students. Only the safe roster
  /// projection is copied; guardian/contact/health fields are never exposed.
  Future<int> syncClassRosters() async {
    final marker = _collection('system_migrations').doc('class_rosters_v1');
    final markerSnapshot = await marker.get(
      const GetOptions(source: Source.server),
    );
    if (markerSnapshot.data()?['completed'] == true) {
      return (markerSnapshot.data()?['count'] as num?)?.toInt() ?? 0;
    }
    final snapshot = await _students.limit(1000)
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 25));
    var written = 0;
    const batchSize = 5;
    for (var start = 0; start < snapshot.docs.length; start += batchSize) {
      final batch = _db.batch();
      final chunk = snapshot.docs.skip(start).take(batchSize);
      for (final doc in chunk) {
        final data = doc.data();
        final classId = (data['classId'] as String?) ?? '';
        if (classId.isEmpty || classId.contains('/')) continue;
        final status = (data['status'] as String?) ?? 'admitted';
        batch.set(_rosterRef(classId, doc.id), _rosterFields(
          studentId: doc.id,
          fullName: (data['fullName'] as String?) ?? '',
          guardianName: (data['guardianName'] as String?) ?? '',
          rollNo: (data['rollNo'] as String?) ?? '',
          classId: classId,
          active: data['active'] != false && status != 'draft',
        ), SetOptions(merge: true));
        written++;
      }
      await batch.commit();
    }
    await marker.set({
      'completed': true,
      'count': written,
      'completedAt': FieldValue.serverTimestamp(),
    });
    return written;
  }

  Future<void> saveStudent({
    String? existingId,
    required String admissionNo,
    required String fullName,
    required String classId,
    required String guardianName,
    required String guardianPhone,
    required String gender,
    required String rollNo,
  }) async {
    final normalized = normalizedAdmissionNo(admissionNo);
    if (!validAdmissionNo(normalized)) {
      throw ArgumentError('Admission number must use letters, digits or hyphens.');
    }
    final name = fullName.trim();
    if (name.isEmpty || classId.isEmpty || classId.contains('/')) {
      throw ArgumentError('Student name and class are required.');
    }
    final fields = <String, dynamic>{
      'fullName': name,
      'searchName': name.toLowerCase(),
      'classId': classId,
      'guardianName': guardianName.trim(),
      'guardianPhone': guardianPhone.trim(),
      'gender': gender,
      'rollNo': rollNo.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    if(SchoolAdminClient.atomicDirectoryWrites){
      if(existingId==null)throw StateError('Use the admission wizard to reserve a new student registration and roll number.');
      await _adminRequest('directoryUpdateLegacyStudent',{
        'id':existingId,'fields':{
          'admissionNo':normalized,'fullName':name,'classId':classId,
          'guardianName':guardianName,'guardianPhone':guardianPhone,
          'gender':gender,'rollNo':rollNo,
        },
      });
      return;
    }

    if (existingId != null) {
      final studentRef = _students.doc(existingId);
      final oldSnapshot = await studentRef.get(
        const GetOptions(source: Source.server),
      );
      if (!oldSnapshot.exists) throw StateError('Student record not found.');
      final oldClassId = (oldSnapshot.data()?['classId'] as String?) ?? '';
      if(oldClassId!=classId)throw StateError('Use Students → Promotion to change a student’s class.');
      final batch = _db.batch();
      batch.update(studentRef, fields);
      batch.set(_rosterRef(classId, existingId), _rosterFields(
        studentId: existingId,
        fullName: name,
        guardianName: guardianName.trim(),
        rollNo: rollNo.trim(),
        classId: classId,
        active: oldSnapshot.data()?['active'] != false,
      ), SetOptions(merge: true));
      await batch.commit();
      return;
    }

    final studentRef = _students.doc(normalized);
    await _db.runTransaction((transaction) async {
      final existing = await transaction.get(studentRef);
      if (existing.exists) {
        throw StateError('This admission number is already used.');
      }
      transaction.set(studentRef, {
        ...fields,
        'admissionNo': normalized,
        'active': true,
        'status': 'admitted',
        'parentUids': <String>[],
        'createdAt': FieldValue.serverTimestamp(),
      });
      transaction.set(_rosterRef(classId, normalized), _rosterFields(
        studentId: normalized,
        fullName: name,
        guardianName: guardianName.trim(),
        rollNo: rollNo.trim(),
        classId: classId,
        active: true,
      ));
    });
  }

  Future<void> changeStudentStatus(String id,{required String status,required String expectedStatus,
    required String expectedChangeId,required String reason,required String operationId})async{
    await _adminRequest('directorySetStudentStatus',{
      'id':id,'status':status,'expectedStatus':expectedStatus,'expectedChangeId':expectedChangeId,
      'reason':reason.trim(),'operationId':operationId,
    });
  }
  String newStudentStatusOperation(String id)=>_students.doc(id).collection('status_history').doc().id;
  Future<List<Map<String,dynamic>>> studentStatusHistory(String id)async{
    final result=await _students.doc(id).collection('status_history').orderBy('changedAt',descending:true)
      .limit(100).get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:20));
    return result.docs.map((d)=>d.data()).toList();
  }

  Future<void> setStudentActive(String id, bool active) async {
    if(SchoolAdminClient.atomicDirectoryWrites){
      await _adminRequest('directorySetStudentActive',{'id':id,'active':active});
      return;
    }
    final studentRef = _students.doc(id);
    final snapshot = await studentRef.get(
      const GetOptions(source: Source.server),
    );
    if (!snapshot.exists) throw StateError('Student record not found.');
    final classId = (snapshot.data()?['classId'] as String?) ?? '';
    final batch = _db.batch();
    batch.update(studentRef, {
      'active': active,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    if (classId.isNotEmpty) {
      final data = snapshot.data() ?? <String, dynamic>{};
      batch.set(_rosterRef(classId, id), _rosterFields(
        studentId: id,
        fullName: (data['fullName'] as String?) ?? '',
        guardianName: (data['guardianName'] as String?) ?? '',
        rollNo: (data['rollNo'] as String?) ?? '',
        classId: classId,
        active: active,
      ), SetOptions(merge: true));
    }
    await batch.commit();
  }
}
