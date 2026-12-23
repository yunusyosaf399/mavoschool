import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'examination_repository.dart';
import 'grade_policy.dart';
import 'school_tenant_scope.dart';

enum ExamDocumentKind { marks, attendance, slips }

String examDocText(Object? value) => (value ?? '').toString().trim();
String examDocNumber(num value) => value == value.roundToDouble()
    ? value.toInt().toString() : value.toStringAsFixed(2);
String examDocSession(Map<String,dynamic> paper, String id) {
  final cycle=examDocText(paper['cycleId']), session=examDocText(paper['sessionId']);
  return cycle.isNotEmpty ? cycle : session.isNotEmpty ? session : id;
}

class ExamDocumentPaper {
  const ExamDocumentPaper(this.id,this.data);
  final String id;
  final Map<String,dynamic> data;
  String get session => examDocSession(data,id);
  String get title => examDocText(data['sessionTitle'] ?? data['title']);
  String get classId => examDocText(data['classId']);
  String get className => examDocText(data['className'] ?? data['classId']);
  String get subject => examDocText(data['subject']);
  String get date => examDocText(data['examDate']);
  String get status => examDocText(data['resultStatus'] ?? 'draft');
  bool get available => data['active']==true || status=='released';
  bool get locked => examDocText(data['cycleId']).isNotEmpty;
  String get timing => examTiming(data);
  num get maximum {
    final value=data['maxMarks'];
    if(value is! num || !value.isFinite || value<=0)throw StateError('Paper maximum marks are invalid.');
    return value;
  }
}

class ExamDocumentStudent {
  const ExamDocumentStudent(this.id,this.name,this.roll,this.guardian);
  final String id,name,roll,guardian;
}

List<ExamDocumentStudent> examDocumentRoster(ExamDocumentPaper paper) {
  final raw=gradeMap(paper.data['rosterSnapshot']);
  final ids=examStrings(paper.data['expectedStudentIds']);
  if(ids.isEmpty || ids.length>1000 || ids.toSet().length!=ids.length ||
      raw.length!=ids.length || !raw.keys.toSet().containsAll(ids)) {
    throw StateError('The published examination roster is incomplete or inconsistent.');
  }
  return sortExamDocumentStudents([
    for(final id in ids) ExamDocumentStudent(id,examDocText(gradeMap(raw[id])['fullName']),
      examDocText(gradeMap(raw[id])['rollNo']),examDocText(gradeMap(raw[id])['guardianName'])),
  ]);
}

List<ExamDocumentStudent> sortExamDocumentStudents(List<ExamDocumentStudent> rows) =>
  rows..sort((a,b){
    final x=int.tryParse(a.roll),y=int.tryParse(b.roll);
    if(x!=null&&y!=null&&x!=y)return x.compareTo(y);
    if(x!=null&&y==null)return -1;
    if(x==null&&y!=null)return 1;
    final n=a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return n==0?a.id.compareTo(b.id):n;
  });

int? examDocumentWeight(ExamDocumentPaper paper, GradePolicy? policy) {
  if(policy==null)return null;
  if(paper.data['kind']=='test')return policy.weights['tests'];
  if((policy.weights['term']??0)>0)return policy.weights['term'];
  final key=const {'First Term':'first','Mid Term':'mid','Final Term':'final'}[paper.data['category']];
  return key==null?null:policy.weights[key];
}

class ExamDocumentData {
  const ExamDocumentData({required this.papers,required this.students,
    this.scores=const {},this.remarks=const {},this.policy,this.warnings=const [],
    this.blankMarks=false});
  final List<ExamDocumentPaper> papers;
  final List<ExamDocumentStudent> students;
  final Map<String,num> scores;
  final Map<String,String> remarks;
  final GradePolicy? policy;
  final List<String> warnings;
  final bool blankMarks;
  ExamDocumentPaper get paper=>papers.first;
  String percent(ExamDocumentStudent student) {
    final score=scores[student.id];
    return blankMarks||score==null?'':(score/paper.maximum*100).toStringAsFixed(2)+'%';
  }
  String grade(ExamDocumentStudent student) {
    final score=scores[student.id];
    return blankMarks||score==null||policy==null?'':policy!.grade(score/paper.maximum*100);
  }
  String remark(ExamDocumentStudent student) {
    if(blankMarks)return '';
    if(!scores.containsKey(student.id))return 'Not recorded';
    return remarks[student.id]??'';
  }
}

class ExamDocumentsRepository {
  ExamDocumentsRepository({FirebaseFirestore? db,FirebaseAuth? auth,this.tenant})
    :_db=db??FirebaseFirestore.instance,_auth=auth??FirebaseAuth.instance;
  final FirebaseFirestore _db;
  final SchoolTenantScope? tenant;
  CollectionReference<Map<String,dynamic>> _collection(String name)=>tenant?.collection(name)??_db.collection(name);
  final FirebaseAuth _auth;
  static const _server=GetOptions(source:Source.server);
  String _account(String role){
    final uid=_auth.currentUser?.uid;
    if(!canManageExamCentre(role)||uid==null)throw StateError('Examination document access denied.');
    if(tenant!=null&&(role!='owner'||uid!=tenant!.uid||!SchoolTenantScope.examsEnabled||!SchoolTenantScope.examDocumentsEnabled))throw StateError('School examination document access unavailable.');
    return uid;
  }
  void _verify(String uid,SnapshotMetadata metadata){
    if(_auth.currentUser?.uid!=uid||metadata.isFromCache||metadata.hasPendingWrites) {
      throw StateError('School records could not be verified. Sign in and connect to the internet.');
    }
  }
  Future<List<ExamDocumentPaper>> papers(String role)async{
    final uid=_account(role);
    final rows=<ExamDocumentPaper>[];
    final q=_collection('examinations').orderBy(FieldPath.documentId);
    DocumentSnapshot<Map<String,dynamic>>? last;
    while(true){
      final page=await (last==null?q:q.startAfterDocument(last)).limit(250).get(_server)
        .timeout(const Duration(seconds:25));
      _verify(uid,page.metadata);
      rows.addAll(page.docs.map((d)=>ExamDocumentPaper(d.id,d.data())));
      if(rows.length>5000)throw StateError('Examination list exceeds the safe read limit.');
      if(page.docs.length<250)break;
      last=page.docs.last;
    }
    return rows..sort((a,b)=>b.date.compareTo(a.date));
  }
  Future<ExamDocumentPaper> _paper(String uid,String id)async{
    final doc=await _collection('examinations').doc(id).get(_server).timeout(const Duration(seconds:20));
    _verify(uid,doc.metadata);
    final d=doc.data();
    if(d==null)throw StateError('Paper no longer exists.');
    return ExamDocumentPaper(id,d);
  }
  Future<List<ExamDocumentStudent>> _roster(String uid,ExamDocumentPaper paper)async{
    if(tenant!=null||paper.locked)return examDocumentRoster(paper);
    final page=await _collection('class_rosters').doc(paper.classId).collection('students')
      .where('active',isEqualTo:true).limit(1001).get(_server).timeout(const Duration(seconds:20));
    _verify(uid,page.metadata);
    if(page.docs.length>1000)throw StateError('Class roster exceeds the print limit.');
    return sortExamDocumentStudents(page.docs.map((d)=>ExamDocumentStudent(d.id,
      examDocText(d.data()['fullName']),examDocText(d.data()['rollNo']),examDocText(d.data()['guardianName']))).toList());
  }
  Future<void> _validatePublished(String uid,ExamDocumentPaper paper)async{
    if(tenant==null)return;
    if(!paper.available||!['term','test'].contains(paper.data['kind']))throw StateError('Paper is not available for printing.');
    if(paper.locked){final cycle=await _collection('exam_term_cycles').doc(paper.session).get(_server);_verify(uid,cycle.metadata);final d=cycle.data();if(d==null||!examStrings(d['paperIds']).contains(paper.id)||gradeMap(d['excludedDates']).containsKey(paper.date)||gradeMap(d['slots'])[paper.classId+'__'+paper.date]!=paper.id)throw StateError('Resolve the school closure or inconsistent examination schedule before printing.');}
  }
  Future<ExamDocumentData> loadPaper(String role,String id,ExamDocumentKind kind,{bool blankMarks=false})async{
    final uid=_account(role);
    final paper=await _paper(uid,id);
    await _validatePublished(uid,paper);
    if(tenant!=null&&kind==ExamDocumentKind.marks)blankMarks=true;
    final students=await _roster(uid,paper);
    final warnings=<String>[if(tenant==null&&!paper.locked)'Legacy paper / class test: current active class roster, not a historical roster.'];
    final scores=<String,num>{},remarks=<String,String>{};
    GradePolicy? policy;
    if(kind==ExamDocumentKind.marks && blankMarks){
      // Validate the paper without reading any saved results or grade policies.
      if(paper.maximum<=0)throw StateError('Invalid maximum marks.');
    }
    if(kind==ExamDocumentKind.marks && !blankMarks){
      final maximum=paper.maximum;
      final assigned=await _collection('grade_class_policies').doc(paper.classId).get(_server)
        .timeout(const Duration(seconds:20));
      _verify(uid,assigned.metadata);
      if(assigned.exists)policy=GradePolicy.fromData(gradeMap(assigned.data()?['policy']));
      if(policy==null)warnings.add('No class grade policy assigned. Grade and policy weight are left blank.');
      else warnings.add('Grades use the currently assigned class policy on raw paper percentage. Policy component weight is not a separate paper weighting.');
      if(!blankMarks){
        final marks=await _collection('examinations').doc(id).collection('marks').limit(1001)
          .get(_server).timeout(const Duration(seconds:20));
        _verify(uid,marks.metadata);
        if(marks.docs.length>1000)throw StateError('Marks exceed the print limit.');
        final rosterIds=students.map((s)=>s.id).toSet();
        for(final mark in marks.docs){
          final data=mark.data(),score=data['score'];
          if(score is! num||!score.isFinite||score<0||score>maximum)throw StateError('A saved score is invalid. Review paper marks.');
          if(!rosterIds.contains(mark.id)){
            if(paper.locked)throw StateError('Saved marks do not match the published roster.');
            // Preserve a former student's saved mark without inventing their name.
            students.add(ExamDocumentStudent(mark.id,examDocText(data['studentName']).isEmpty?
              'Former student ('+mark.id+')':examDocText(data['studentName']),examDocText(data['rollNo']),''));
            warnings.add('A saved mark belongs to a student outside the current roster; check their historical identity.');
          }
          scores[mark.id]=score;
          final note=examDocText(data['remarks']);
          if(note.isNotEmpty)remarks[mark.id]=note;
        }
        sortExamDocumentStudents(students);
      }
    }
    if(students.isEmpty)throw StateError('No students are available. Synchronize the class roster first.');
    return ExamDocumentData(papers:[paper],students:students,scores:scores,remarks:remarks,
      policy:policy,warnings:warnings.toSet().toList(),blankMarks:blankMarks);
  }
  Future<String?> photoPath(String role,String studentId)async{
    if(tenant==null)throw StateError('Registered school required.');
    final uid=_account(role);final doc=await _collection('students').doc(studentId).get(_server);_verify(uid,doc.metadata);
    final path=examDocText(doc.data()?['photoPath']);
    return path.startsWith('schools/${tenant!.schoolId}/student-photos/$studentId/')?path:null;
  }
  Future<ExamDocumentData> loadSlips(String role,List<String> paperIds)async{
    final uid=_account(role);
    if(paperIds.isEmpty||paperIds.length>16||paperIds.toSet().length!=paperIds.length) {
      throw StateError('Select a class examination with 1–16 scheduled papers.');
    }
    final selected=await _paper(uid,paperIds.first);
    await _validatePublished(uid,selected);
    // Refresh the complete schedule instead of trusting a stale selection.
    final page=await _collection('examinations').where('classId',isEqualTo:selected.classId)
      .limit(5001).get(_server).timeout(const Duration(seconds:25));
    _verify(uid,page.metadata);
    if(page.docs.length>5000)throw StateError('Class examination history exceeds the safe read limit.');
    final papers=page.docs.map((d)=>ExamDocumentPaper(d.id,d.data()))
      .where((p)=>p.session==selected.session&&p.available).toList();
    if(papers.isEmpty||papers.length>16)throw StateError('A roll slip supports 1–16 scheduled papers.');
    if(selected.locked){
      final cycle=await _collection('exam_term_cycles').doc(selected.session).get(_server)
        .timeout(const Duration(seconds:20));
      _verify(uid,cycle.metadata);
      final calendar=cycle.data();
      if(calendar==null)throw StateError('The examination calendar is unavailable.');
      final ids=examStrings(calendar['paperIds']).toSet();
      final excluded=gradeMap(calendar['excludedDates']);
      if(tenant!=null){final planned=gradeMap(calendar['slots']).entries.where((e)=>e.key.startsWith(selected.classId+'__')).map((e)=>e.value).toSet();if(planned.length!=papers.length||papers.any((p)=>!planned.contains(p.id)||gradeMap(calendar['slots'])[p.classId+'__'+p.date]!=p.id))throw StateError('Published class schedule is incomplete.');}
      if(papers.any((p)=>!ids.contains(p.id)||excluded.containsKey(p.date))) {
        throw StateError('Resolve the school closure or reschedule affected papers before printing slips.');
      }
    }
    papers.sort((a,b){final n=a.date.compareTo(b.date);return n==0?a.timing.compareTo(b.timing):n;});
    final first=papers.first;
    // Reject stale selections if a paper was added, removed or archived after
    // the selection screen loaded. Never print an incomplete class schedule.
    final scope=await _collection('examinations').where('classId',isEqualTo:first.classId)
      .limit(5001).get(_server).timeout(const Duration(seconds:25));
    _verify(uid,scope.metadata);
    if(scope.docs.length>5000)throw StateError('Class examination history exceeds the safe read limit.');
    final current=scope.docs.map((d)=>ExamDocumentPaper(d.id,d.data()))
      .where((p)=>p.session==first.session&&p.available).map((p)=>p.id).toSet();
    if(current.length!=paperIds.length||!current.containsAll(paperIds)){
      throw StateError('The published class schedule changed. Refresh the examination list before printing.');
    }
    if(papers.any((p)=>p.classId!=first.classId||p.session!=first.session||!p.available)) {
      throw StateError('The schedule changed. Refresh and select one published class examination.');
    }
    if(papers.any((p)=>p.date.isEmpty||p.data['startMinute'] is! int||p.data['endMinute'] is! int)) {
      throw StateError('Every paper must have a scheduled date and time.');
    }
    final students=await _roster(uid,first);
    if(tenant!=null||first.locked){
      final identities={for(final s in students)s.id:(s.name,s.roll)};
      for(final p in papers){
        final roster=examDocumentRoster(p);
        if(roster.length!=identities.length||roster.any((s)=>identities[s.id]!=(s.name,s.roll))) {
          throw StateError('Paper rosters differ. Review the published examination.');
        }
      }
    }
    if(students.isEmpty)throw StateError('No students available.');
    if(students.any((s)=>s.name.isEmpty||s.roll.isEmpty)||students.map((s)=>s.roll).toSet().length!=students.length) {
      throw StateError('Every student must have a name and a unique roll number. Review the roster.');
    }
    return ExamDocumentData(papers:papers,students:students,warnings:[
      if(tenant==null&&!first.locked)'Current active roster; historical enrollment is not guaranteed.',
    ]);
  }
}
