import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_tenant_scope.dart';
import 'school_admin_client.dart';

String? homeworkAnswerProblem(String answer){
  final text=answer.trim();
  if(text.isEmpty)return 'Enter the completed work.';
  if(text.length>12000)return 'Answers are limited to 12000 characters.';
  return null;
}
class HomeworkSubmissionRepository{
  HomeworkSubmissionRepository({FirebaseFirestore? db,FirebaseAuth? auth,this.tenant,this.memberSchoolId,this.accountUid}):db=db??FirebaseFirestore.instance,auth=auth??FirebaseAuth.instance;
  final FirebaseFirestore db;final FirebaseAuth auth;
  final SchoolTenantScope? tenant;
  final String? memberSchoolId,accountUid;
  CollectionReference<Map<String,dynamic>> _collection(String name){if(memberSchoolId!=null)throw StateError('Member reads require the verified service.');return tenant?.collection(name)??db.collection(name);}
  Future<Map<String,dynamic>> _member(String action,Map<String,dynamic> values)async{
    if(memberSchoolId==null||accountUid!=uid||!SchoolTenantScope.classworkEnabled||!SchoolTenantScope.classworkMemberEnabled)throw StateError('School classwork access unavailable.');
    final result=await SchoolAdminClient().request('classworkMember',{'memberRole':'parent','memberAction':action,...values},memberSchoolId);
    if(accountUid!=uid)throw StateError('School session changed.');return result;
  }
  Future<List<Map<String,dynamic>>> children()async{final result=await _member('classworkParentChildren',{});return (result['children'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();}
  Future<List<Map<String,dynamic>>> publishedWork(String student)async{final result=await _member('classworkParentList',{'studentId':student});return (result['items'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();}
  Future<Map<String,dynamic>> detail(String work,String student)=>_member('classworkParentDetail',{'workId':work,'studentId':student});
  static const server=GetOptions(source:Source.server);
  String get uid=>auth.currentUser?.uid??(throw StateError('Sign in again.'));
  CollectionReference<Map<String,dynamic>> submissions(String work)=>_collection('classwork').doc(work).collection('submissions');
  Future<Map<String,dynamic>?> load(String work,String student)async{
    if(memberSchoolId!=null){final d=await detail(work,student);return d['submission'] is Map?Map<String,dynamic>.from(d['submission'] as Map):null;}
    final account=uid;
    final row=await submissions(work).doc(student).get(server).timeout(const Duration(seconds:15));
    if(uid!=account)throw StateError('School account changed.');
    return row.data();
  }
  Future<Map<String,dynamic>?> grade(String work,String student)async{
    if(memberSchoolId!=null){final d=await detail(work,student);return d['grade'] is Map?Map<String,dynamic>.from(d['grade'] as Map):null;}
    final account=uid;
    final row=await _collection('classwork').doc(work).collection('grade_scores').doc(student).get(server).timeout(const Duration(seconds:15));
    if(uid!=account)throw StateError('School account changed.');
    return row.data();
  }
  Future<void> submit(String work,String student,String classId,String answer)async{
    final problem=homeworkAnswerProblem(answer);
    if(problem!=null)throw ArgumentError(problem);
    if(memberSchoolId!=null){await _member('classworkParentSubmit',{'workId':work,'studentId':student,'answer':answer.trim()});return;}
    if(tenant!=null)throw StateError('Only a verified linked parent may submit.');
    final account=uid,ref=submissions(work).doc(student);
    await db.runTransaction((tx)async{
      final old=await tx.get(ref);
      if(uid!=account)throw StateError('School account changed.');
      if(old.exists)throw StateError('Work already submitted. Refresh to see the saved answer.');
      tx.set(ref,{'studentId':student,'classId':classId,'answer':answer.trim(),'status':'submitted',
        'submittedBy':account,'submittedAt':FieldValue.serverTimestamp()});
    }).timeout(const Duration(seconds:30));
  }
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> list(String work)async{
    final account=uid;
    final rows=await submissions(work).limit(1001).get(server).timeout(const Duration(seconds:20));
    if(uid!=account)throw StateError('School account changed.');
    if(rows.docs.length>1000)throw StateError('Submission register exceeds the safe class limit.');
    return rows.docs;
  }
  Future<void> review(String work,String student,String feedback)async{
    final text=feedback.trim();
    if(text.isEmpty||text.length>3000)throw ArgumentError('Enter feedback up to 3000 characters.');
    if(tenant!=null){if(uid!=tenant!.uid||!SchoolTenantScope.classworkEnabled)throw StateError('School classwork access unavailable.');await SchoolAdminClient().request('classworkReview',{'workId':work,'studentId':student,'feedback':text},tenant!.schoolId);return;}
    final account=uid,ref=submissions(work).doc(student);
    await db.runTransaction((tx)async{
      final old=await tx.get(ref);
      if(uid!=account||old.data()?['status']!='submitted')throw StateError('Submission changed. Refresh.');
      tx.update(ref,{'status':'reviewed','feedback':text,'reviewedBy':account,'reviewedAt':FieldValue.serverTimestamp()});
    }).timeout(const Duration(seconds:30));
  }
}
