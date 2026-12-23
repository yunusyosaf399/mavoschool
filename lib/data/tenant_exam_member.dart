import 'package:firebase_auth/firebase_auth.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';
import 'staff_repository.dart';

class TenantExamMember {
 const TenantExamMember({required this.schoolId,required this.accountUid,required this.role});
 final String schoolId,accountUid,role;
 Future<Map<String,dynamic>> request(String action,[Map<String,dynamic> values=const {}])async{
  if(!SchoolTenantScope.examsEnabled||!SchoolTenantScope.examMemberEnabled||FirebaseAuth.instance.currentUser?.uid!=accountUid)throw StateError('School examination access unavailable.');
  final result=await SchoolAdminClient().request('examMember',{'memberRole':role,'memberAction':action,...values},schoolId);
  if(FirebaseAuth.instance.currentUser?.uid!=accountUid)throw StateError('School session changed.');
  return result;
 }
 Future<List<Map<String,dynamic>>> list(String action,[Map<String,dynamic> data=const {},String key='items'])async{
  final r=await request(action,data);return (r[key] as List).map((a)=>Map<String,dynamic>.from(a as Map)).toList();
 }
 Future<List<TeacherAssignment>> assignments()async=>(await list('examTeacherAssignments')).map((a)=>TeacherAssignment(id:a['id'] as String,staffId:a['staffId'] as String,classId:a['classId'] as String,subjectId:a['subjectId'] as String,subject:a['subject'] as String,className:a['className'] as String,active:true)).toList();
 Future<(String,List<Map<String,dynamic>>)> topics(String assignmentId,String date)async{
  final r=await request('examTeacherTopics',{'assignmentId':assignmentId,'date':date});
  return (r['year'] as String,(r['topics'] as List).map((a)=>Map<String,dynamic>.from(a as Map)).toList());
 }
}
