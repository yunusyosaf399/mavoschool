import 'package:cloud_firestore/cloud_firestore.dart';
import 'syllabus_repository.dart';
import 'school_admin_client.dart';

/// One confidential request per teacher per Pakistan school day.
/// Approved staff IDs are indexed separately for owner-only cover planning.
class TeacherLeaveRepository {
  TeacherLeaveRepository(this.repo);
  final SyllabusRepository repo;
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
    final result=await _client.request('staffLeaveList',{'date':date,'reviewer':reviewer,'pending':pending});
    return (result['rows'] as List? ?? []).whereType<Map>().map((r)=>Map<String,dynamic>.from(r)).toList();
  }
  Future<void> submit(String date,String staffId,String reason)async{
    await _client.request('staffLeaveSubmit',{'date':date,'reason':reason});
  }
  Future<void> decide(String date,String staffId,bool approve,String note)async{
    await _client.request('staffLeaveReview',{'date':date,'staffId':staffId,'decision':approve?'approved':'rejected','note':note});
  }
}
