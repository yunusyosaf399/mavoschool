import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_tenant_scope.dart';
import 'syllabus_repository.dart';
import 'school_admin_client.dart';

/// One confidential request per teacher per Pakistan school day.
/// Approved staff IDs are indexed separately for owner-only cover planning.
class TeacherLeaveRepository {
  TeacherLeaveRepository(this._legacy,{this.tenantSchoolId,this.accountUid});
  final SyllabusRepository? _legacy;
  final String? tenantSchoolId,accountUid;
  SyllabusRepository get repo=>_legacy??(throw StateError('Legacy leave paths unavailable for registered schools.'));
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> values)async{
    if(tenantSchoolId!=null&&(!SchoolTenantScope.staffAttendanceEnabled||accountUid==null||FirebaseAuth.instance.currentUser?.uid!=accountUid))throw StateError('School staff access unavailable.');
    final result=await _client.request(action,values,tenantSchoolId);
    if(tenantSchoolId!=null&&FirebaseAuth.instance.currentUser?.uid!=accountUid)throw StateError('School session changed.');
    return result;
  }
  DocumentReference<SyllabusData> day(String date)=>repo.db.collection('teacher_leave_days').doc(date);
  CollectionReference<SyllabusData> requests(String date)=>day(date).collection('requests');
  static String dateKey(DateTime date)=>syllabusDate(date);
  static DateTime schoolToday(){
    final now=DateTime.now().toUtc().add(const Duration(hours:5));
    return DateTime(now.year,now.month,now.day);
  }
  static Set<String> approvedIds(SyllabusData? data)=>
    (data?['approvedStaffIds'] as List? ?? []).whereType<String>().toSet();
  Future<Set<String>> approved(String date)async=>approvedIds((await repo.get(day(date))).data());
  final _client=SchoolAdminClient();
  Future<List<SyllabusData>> list(String date,{required bool reviewer,bool pending=false})async{
    final result=await _request('staffLeaveList',{'date':date,'reviewer':reviewer,'pending':pending});
    return (result['rows'] as List? ?? []).whereType<Map>().map((r)=>Map<String,dynamic>.from(r)).toList();
  }
  Future<void> submit(String date,String staffId,String reason)async{
    await _request('staffLeaveSubmit',{'date':date,'reason':reason});
  }
  Future<void> decide(String date,String staffId,bool approve,String note)async{
    await _request('staffLeaveReview',{'date':date,'staffId':staffId,'decision':approve?'approved':'rejected','note':note});
  }
}
