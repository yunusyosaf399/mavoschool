import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'examination_repository.dart';
import 'staff_repository.dart';
import 'syllabus_repository.dart';
import 'school_user_service.dart';

class AssessmentAuditGroup {
  const AssessmentAuditGroup(this.key,this.kind,this.ids,this.sessions,this.legacy);
  final String key,kind;
  final List<String> ids;
  final Set<String> sessions;
  final bool legacy;
  bool get duplicate=>kind=='term'?sessions.length>1:ids.length>1;
}
class AssessmentAuditResult{
  const AssessmentAuditResult(this.groups,this.unresolved);
  final List<AssessmentAuditGroup> groups;
  final List<String> unresolved;
}
class AssessmentIntegrityRepository{
  AssessmentIntegrityRepository({FirebaseFirestore? db,FirebaseAuth? auth}):db=db??FirebaseFirestore.instance,auth=auth??FirebaseAuth.instance;
  final FirebaseFirestore db;final FirebaseAuth auth;
  void requireOwner(){if(auth.currentUser?.uid!=schoolOwnerUid)throw StateError('Only the owner can audit and reserve historical assessment keys.');}
  Future<List<QueryDocumentSnapshot<SyllabusData>>> _all(CollectionReference<SyllabusData> ref)async{
    final result=<QueryDocumentSnapshot<SyllabusData>>[];
    QueryDocumentSnapshot<SyllabusData>? cursor;
    while(true){
      requireOwner();
      final ordered=ref.orderBy(FieldPath.documentId);
      final docs=(await (cursor==null?ordered:ordered.startAfterDocument(cursor)).limit(250)
        .get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:25))).docs;
      result.addAll(docs);if(docs.length<250)return result;cursor=docs.last;
    }
  }
  Future<AssessmentAuditResult> audit()async{
    requireOwner();
    final lists=await Future.wait([
      _all(db.collection('teacher_assignments')),_all(db.collection('academic_years')),
      _all(db.collection('examinations')),_all(db.collection('classwork')),
    ]);
    final assignments={for(final d in lists[0])d.id:TeacherAssignment.fromSnapshot(d)};
    final years=lists[1];
    final groups=<String,List<(String,String,bool,String)>>{};
    final unresolved=<String>[];
    void add(QueryDocumentSnapshot<SyllabusData> doc,bool paper){
      final d=doc.data();final kind=syllabusText(d['kind']??(paper?'term':'assignment'));
      final id=doc.id;
      try{
        String key,session;bool legacy;
        if(kind=='term'){
          final cycle=syllabusText(d['cycleId']);
          if(cycle.isNotEmpty){key='term__'+cycle;session=cycle;legacy=false;}
          else{
            final term=formalTermCategory(syllabusText(d['category']));
            final date=syllabusText(d['examDate']);
            final matched=years.where((y)=>syllabusText(y.data()['start']).compareTo(date)<=0&&syllabusText(y.data()['end']).compareTo(date)>=0).toList();
            final explicit=d['academicYear'];
            final year=explicit is int?explicit:matched.length==1?academicSessionStart(syllabusText(matched.single.data()['title'])):null;
            if(term==null||year==null||year<2000||year>2100)throw StateError('No unambiguous formal term and academic year');
            key='term__'+termCycleId(year,term);
            session=syllabusText(d['sessionId']);
            if(session.isEmpty)session='unknown-session:'+id;
            legacy=true;
          }
        }else{
          if(!['test','assignment','homework'].contains(kind))throw StateError('Unsupported assessment type');
          final assignment=assignments[syllabusText(d['assignmentId'])];
          final classId=syllabusText(d['classId']);
          final subjectId=syllabusText(d['subjectId']).isNotEmpty?syllabusText(d['subjectId']):assignment?.subjectId??'';
          if(classId.isEmpty||subjectId.isEmpty||assignment==null||assignment.classId!=classId||assignment.subject!=d['subject'])throw StateError('Missing or ambiguous class / subject assignment');
          final normalized=TeacherAssignment(id:assignment.id,staffId:assignment.staffId,classId:classId,subject:assignment.subject,subjectId:subjectId,active:assignment.active);
          final date=syllabusText(d[paper?'examDate':'dueDate']);
          final parsed=DateTime.tryParse(date);
          if(parsed==null||examDateKey(parsed)!=date)throw StateError('Invalid assessment date');
          key=assessmentDocumentId(normalized,kind,date,syllabusText(d[paper?'category':'title']));
          session=id;legacy=id!=key;
        }
        groups.putIfAbsent(key,()=>[]).add((id,session,legacy,kind));
      }catch(e){unresolved.add((paper?'examinations/':'classwork/')+id+': '+e.toString());}
    }
    for(final d in lists[2])add(d,true);
    for(final d in lists[3])add(d,false);
    final results=groups.entries.map((e)=>AssessmentAuditGroup(e.key,e.value.first.$4,
      e.value.map((v)=>v.$1).toList(),e.value.map((v)=>v.$2).toSet(),e.value.any((v)=>v.$3))).toList()
      ..sort((a,b)=>a.key.compareTo(b.key));
    return AssessmentAuditResult(results,unresolved);
  }
  /// Only reserve keys. Never rename, merge or remove papers or marks.
  Future<(int,int,List<String>)> reserve(AssessmentAuditResult result)async{
    requireOwner();int created=0,skipped=0;final errors=<String>[];
    for(final g in result.groups.where((g)=>g.legacy)){
      requireOwner();
      final ref=db.collection('assessment_legacy_keys').doc(g.key);
      try{
        final didCreate=await db.runTransaction<bool>((tx)async{
          if((await tx.get(ref)).exists)return false;
          tx.set(ref,{'kind':g.kind,'sourceIds':g.ids.take(500).toList(),'sourceCount':g.ids.length,
            'duplicate':g.duplicate,'createdBy':auth.currentUser!.uid,'createdAt':FieldValue.serverTimestamp()});
          return true;
        }).timeout(const Duration(seconds:30));
        if(didCreate){created++;}else{skipped++;}
      }catch(e){errors.add(g.key+': '+e.toString());}
    }
    return (created,skipped,errors);
  }
}
