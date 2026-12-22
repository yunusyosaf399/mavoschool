import 'package:firebase_auth/firebase_auth.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';
import 'staff_repository.dart';

class TenantTeacherClasswork {
 const TenantTeacherClasswork({required this.schoolId,required this.accountUid});
 final String schoolId,accountUid;
 Future<Map<String,dynamic>> request(String action,[Map<String,dynamic> values=const {}])async{
  if(!SchoolTenantScope.classworkEnabled||!SchoolTenantScope.classworkMemberEnabled||FirebaseAuth.instance.currentUser?.uid!=accountUid)throw StateError('School classwork access unavailable.');
  final result=await SchoolAdminClient().request('classworkMember',{'memberRole':'teacher','memberAction':action,...values},schoolId);
  if(FirebaseAuth.instance.currentUser?.uid!=accountUid)throw StateError('School session changed.');
  return result;
 }
 Future<List<TeacherAssignment>> assignments()async{
  final r=await request('classworkTeacherAssignments');
  return (r['items'] as List).map((a)=>TeacherAssignment(id:a['id'] as String,staffId:a['staffId'] as String,classId:a['classId'] as String,subjectId:a['subjectId'] as String,subject:a['subject'] as String,className:a['className'] as String,active:true)).toList();
 }
 Future<List<({String id,Map<String,dynamic> data})>> items()async{
  final r=await request('classworkTeacherList');
  return (r['items'] as List).map((a)=>(id:a['id'] as String,data:Map<String,dynamic>.from(a as Map))).toList();
 }
 Future<(String,List<Map<String,dynamic>>)> topics(String assignmentId,String date)async{
  final r=await request('classworkTeacherTopics',{'assignmentId':assignmentId,'date':date});
  return (r['year'] as String,(r['topics'] as List).map((a)=>Map<String,dynamic>.from(a as Map)).toList());
 }
}
