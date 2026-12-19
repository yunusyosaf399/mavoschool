import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

String? homeworkAnswerProblem(String answer){
  final text=answer.trim();
  if(text.isEmpty)return 'Enter the completed work.';
  if(text.length>12000)return 'Answers are limited to 12000 characters.';
  return null;
}
class HomeworkSubmissionRepository{
  HomeworkSubmissionRepository({FirebaseFirestore? db,FirebaseAuth? auth}):db=db??FirebaseFirestore.instance,auth=auth??FirebaseAuth.instance;
  final FirebaseFirestore db;final FirebaseAuth auth;
  static const server=GetOptions(source:Source.server);
  String get uid=>auth.currentUser?.uid??(throw StateError('Sign in again.'));
  CollectionReference<Map<String,dynamic>> submissions(String work)=>db.collection('classwork').doc(work).collection('submissions');
  Future<Map<String,dynamic>?> load(String work,String student)async{
    final account=uid;
    final row=await submissions(work).doc(student).get(server).timeout(const Duration(seconds:15));
    if(uid!=account)throw StateError('School account changed.');
    return row.data();
  }
  Future<Map<String,dynamic>?> grade(String work,String student)async{
    final account=uid;
    final row=await db.collection('classwork').doc(work).collection('grade_scores').doc(student).get(server).timeout(const Duration(seconds:15));
    if(uid!=account)throw StateError('School account changed.');
    return row.data();
  }
  Future<void> submit(String work,String student,String classId,String answer)async{
    final problem=homeworkAnswerProblem(answer);
    if(problem!=null)throw ArgumentError(problem);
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
    final account=uid,ref=submissions(work).doc(student);
    await db.runTransaction((tx)async{
      final old=await tx.get(ref);
      if(uid!=account||old.data()?['status']!='submitted')throw StateError('Submission changed. Refresh.');
      tx.update(ref,{'status':'reviewed','feedback':text,'reviewedBy':account,'reviewedAt':FieldValue.serverTimestamp()});
    }).timeout(const Duration(seconds:30));
  }
}
