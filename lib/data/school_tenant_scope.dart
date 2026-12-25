import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// Explicit scope for the original repositories. Never falls back to root
/// collections. Firestore rules and server endpoints must enforce access.
class SchoolTenantScope {
  SchoolTenantScope._(this.schoolId, this.uid, this._db);
  static const studentExitEnabled=bool.fromEnvironment('TENANT_STUDENT_EXIT_UI');
  static const certificateEnabled=bool.fromEnvironment('TENANT_CERTIFICATE_UI');
  static const attendanceEnabled=bool.fromEnvironment('TENANT_ATTENDANCE_UI');
  static const staffAttendanceEnabled=bool.fromEnvironment('TENANT_STAFF_ATTENDANCE_UI');
  static const teacherLeaveEnabled=bool.fromEnvironment('TENANT_TEACHER_LEAVE_UI');
  static const academicEnabled=bool.fromEnvironment('TENANT_ACADEMIC_UI');
  static const timetableEnabled=bool.fromEnvironment('TENANT_TIMETABLE_UI');
  static const classworkEnabled=bool.fromEnvironment('TENANT_CLASSWORK_UI');
  static const classworkMemberEnabled=bool.fromEnvironment('TENANT_CLASSWORK_MEMBER_UI');
  static const examsEnabled=bool.fromEnvironment('TENANT_EXAMS_UI');
  static const examMemberEnabled=bool.fromEnvironment('TENANT_EXAM_MEMBER_UI');
  static const dmcEnabled=bool.fromEnvironment('TENANT_DMC_UI');
  static const examDocumentsEnabled=bool.fromEnvironment('TENANT_EXAM_DOCUMENTS_UI');
  static const examAuthoringEnabled=bool.fromEnvironment('TENANT_EXAM_AUTHORING_UI');
  static const performanceEnabled=bool.fromEnvironment('TENANT_PERFORMANCE_UI');
  static const financeEnabled=bool.fromEnvironment('TENANT_FINANCE_UI');
  static const financeMemberEnabled=bool.fromEnvironment('TENANT_FINANCE_MEMBER_UI');
  static const feeAdjustmentsEnabled=bool.fromEnvironment('TENANT_FEE_ADJUSTMENTS_UI');
  static const quickPayEnabled=bool.fromEnvironment('TENANT_QUICK_PAY_UI');
  static const salaryEnabled=bool.fromEnvironment('TENANT_SALARY_UI');
  static const expensesEnabled=bool.fromEnvironment('TENANT_EXPENSES_UI');
  static const cashbookEnabled=bool.fromEnvironment('TENANT_CASHBOOK_UI');
  static const financeAuditEnabled=bool.fromEnvironment('TENANT_FINANCE_AUDIT_UI');
  static const financeSchedulerEnabled=bool.fromEnvironment('TENANT_FINANCE_SCHEDULER_UI');
  static const financeReportsEnabled=bool.fromEnvironment('TENANT_FINANCE_REPORTS_UI');
  final String schoolId;
  final String uid;
  final FirebaseFirestore _db;

  static Future<SchoolTenantScope> verifyOwner({
    required String schoolId,
    FirebaseFirestore? firestore,
  }) async {
    if (schoolId.isEmpty || schoolId.contains('/')) {
      throw ArgumentError.value(schoolId, 'schoolId');
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sign in required');
    await user.reload();
    final current = FirebaseAuth.instance.currentUser;
    if (current == null || current.uid != user.uid || !current.emailVerified) {
      throw StateError('Verified account required');
    }
    await current.getIdToken(true);
    final db = firestore ?? FirebaseFirestore.instance;
    const server = GetOptions(source: Source.server);
    final school = db.collection('schools').doc(schoolId);
    final link = await db.collection('school_links').doc(user.uid).get(server);
    final member = await school.collection('members').doc(user.uid).get(server);
    final record = await school.get(server);
    if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
        link.data()?['schoolId'] != schoolId ||
        member.data()?['role'] != 'owner' ||
        member.data()?['active'] != true ||
        record.data()?['status'] != 'active') {
      throw StateError('School access unavailable');
    }
    return SchoolTenantScope._(schoolId, user.uid, db);
  }

  Future<Map<String,dynamic>> registeredIdentity()async{
    if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School session changed');
    final s=await _db.collection('schools').doc(schoolId).get(const GetOptions(source:Source.server));
    if(FirebaseAuth.instance.currentUser?.uid!=uid||s.data()?['status']!='active'||s.metadata.isFromCache)throw StateError('School identity unavailable');
    return s.data()!;
  }
  CollectionReference<Map<String,dynamic>> collection(String name) {
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('School session changed');
    }
    if (name.isEmpty || name.contains('/')) {
      throw ArgumentError.value(name, 'name');
    }
    return _db.collection('schools').doc(schoolId).collection(name);
  }
}
