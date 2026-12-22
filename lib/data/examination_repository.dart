import 'parent_portal_repository.dart';
import 'school_tenant_scope.dart';
import 'school_admin_client.dart';
import 'dart:math';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'staff_repository.dart';
import 'class_subject_repository.dart';

const examTerms = ['First Term', 'Mid Term', 'Final Term'];
const classTestTypes = ['Monthly Test', 'Weekly Test', 'Unit Test', 'Quiz', 'Other Test'];
const paperTypes = ['Theory', 'Practical / Lab', 'Oral'];

bool canScheduleFormalExams(String role) =>
    ['owner', 'principal'].contains(role);
bool canManageExamCentre(String role)=>canScheduleFormalExams(role)||role=='examiner';

String examDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

class ExamPaperDraft {
  ExamPaperDraft({required this.assignment, required this.date,
    this.type = 'Theory', this.maxMarks = 100, this.durationMinutes = 60,
    this.instructions = '', this.startMinute = 540, this.syllabusCoverage = ''});
  final TeacherAssignment assignment;
  final DateTime date;
  final String type;
  final double maxMarks;
  final int durationMinutes;
  final int startMinute;
  int get endMinute => startMinute + durationMinutes;
  final String instructions;
  final String syllabusCoverage;

  ExamPaperDraft copyWith({DateTime? date, double? maxMarks, int? durationMinutes,
    String? instructions, int? startMinute, String? syllabusCoverage}) => ExamPaperDraft(assignment: assignment,
    date: date ?? this.date, type: type, maxMarks: maxMarks ?? this.maxMarks,
    durationMinutes: durationMinutes ?? this.durationMinutes,
    instructions: instructions ?? this.instructions, startMinute: startMinute ?? this.startMinute,
    syllabusCoverage: syllabusCoverage ?? this.syllabusCoverage);
}

List<DateTime> examCalendarDays(DateTime start, DateTime end, {bool skipSunday = false, Set<String> excludedDates = const {}}) {
  final last = DateTime(end.year,end.month,end.day);
  return [
    for (var day = DateTime(start.year,start.month,start.day);
      !day.isAfter(last); day = DateTime(day.year,day.month,day.day+1))
      if ((!skipSunday || day.weekday != DateTime.sunday) && !excludedDates.contains(examDateKey(day))) day,
  ];
}

List<DateTime> examDateSlots(List<DateTime> days, int count) {
  if (count == 0) return [];
  if (days.length < count) throw ArgumentError('Choose at least $count available examination days.');
  if (count == 1) return [days.first];
  return [for (var i=0; i<count; i++) days[(i*(days.length-1)/(count-1)).floor()]];
}

List<ExamPaperDraft> generateClassExamSchedule({
  required String classId, required String className,
  required List<ClassSubject> subjects, required List<TeacherAssignment> assignments,
  required List<DateTime> days, Map<String,String> teacherNames = const {},
  String type = 'Theory', double maxMarks = 100, int durationMinutes = 60,
  String instructions = '', int startMinute = 540,
}) {
  final catalog = subjects.where((s)=>s.active && s.classId == classId).toList()
    ..sort((a,b)=>a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  if (catalog.isEmpty) throw ArgumentError('This class has no active subjects.');
  if (catalog.length > 15) throw ArgumentError('A schedule supports up to 15 papers.');
  final slots = examDateSlots(days,catalog.length);
  return [
    for (var i=0; i<catalog.length; i++)
      ExamPaperDraft(assignment: _defaultTeacher(catalog[i],className,assignments,teacherNames),
        date:slots[i],type:type,maxMarks:maxMarks,durationMinutes:durationMinutes,instructions:instructions,startMinute:startMinute),
  ];
}

TeacherAssignment _defaultTeacher(ClassSubject subject, String className,
    List<TeacherAssignment> assignments, Map<String,String> names) {
  final eligible = assignments.where((a)=>a.active && a.classId == subject.classId &&
    a.id.isNotEmpty && a.staffId.isNotEmpty && a.subject == subject.name &&
    (a.subjectId.isEmpty || a.subjectId == subject.id)).toList()
    ..sort((a,b) {
      final compare = (names[a.staffId] ?? a.staffId).compareTo(names[b.staffId] ?? b.staffId);
      return compare != 0 ? compare : a.id.compareTo(b.id);
    });
  return eligible.isNotEmpty ? eligible.first : TeacherAssignment(
    id:'',staffId:'',classId:subject.classId,className:className,
    subject:subject.name,subjectId:subject.id,active:false);
}

List<ExamPaperDraft> redistributeExamPapers(List<ExamPaperDraft> papers,List<DateTime> days) {
  final sorted = [...papers]..sort((a,b)=>a.date.compareTo(b.date));
  final slots = examDateSlots(days,sorted.length);
  return [for(var i=0;i<sorted.length;i++) sorted[i].copyWith(date:slots[i])];
}

List<ExamPaperDraft> shuffleExamPapers(List<ExamPaperDraft> papers,{Random? random}) {
  final sorted = [...papers]..sort((a,b)=>a.date.compareTo(b.date));
  if(sorted.length<2) return sorted;
  final shuffled = [...sorted]..shuffle(random);
  if (List.generate(sorted.length,(i)=>identical(sorted[i],shuffled[i])).every((v)=>v)) {
    shuffled.add(shuffled.removeAt(0));
  }
  return [for(var i=0;i<sorted.length;i++) shuffled[i].copyWith(date:sorted[i].date)];
}


String? validateExamSchedule({
  required String kind, required String category, required String title,
  required DateTime start, required DateTime end,
  required List<ExamPaperDraft> papers,
}) {
  if (title.trim().isEmpty || title.trim().length > 100) return 'Enter an exam title (up to 100 characters).';
  if (end.isBefore(start)) return 'End date must be on or after the start date.';
  if (kind == 'term' ? !examTerms.contains(category) : !classTestTypes.contains(category)) {
    return 'Choose an assessment category.';
  }
  if (papers.isEmpty || papers.length > 15) return 'Add 1–15 papers per schedule.';
  if (kind == 'test' && papers.length != 1) return 'A class test has one subject paper.';
  final seen = <String>{};
  final dates = <String>{};
  for (final paper in papers) {
    final a = paper.assignment;
    if (!a.active || a.id.isEmpty || a.staffId.isEmpty) return 'Assign a teacher to ${a.subject} before publishing.';
    if (a.classId != papers.first.assignment.classId) return 'Choose active assignments for one class.';
    if (paper.date.isBefore(start) || paper.date.isAfter(end)) return 'Every paper date must be inside the exam date range.';
    if (kind == 'term' && !dates.add(examDateKey(paper.date))) return 'Only one paper per class per day is allowed.';
    if (!paperTypes.contains(paper.type) || !paper.maxMarks.isFinite ||
        paper.maxMarks <= 0 || paper.maxMarks > 1000 ||
        paper.durationMinutes < 1 || paper.durationMinutes > 600 || paper.startMinute < 0 || paper.endMinute >= 1440) {
      return 'Check paper type, marks (1–1000) and duration (1–600 minutes).';
    }
    if (!seen.add('${a.subject.toLowerCase()}|${paper.type}')) {
      return 'A subject and paper type cannot be added twice.';
    }
  }
  return null;
}

// School timetable is in Pakistan Standard Time, independent of the device zone.
DateTime schoolExamNow() => DateTime.now().toUtc().add(const Duration(hours:5));
DateTime examInstant(DateTime date,int minute) =>
    DateTime.utc(date.year,date.month,date.day).add(Duration(minutes:minute-300));
String examClock(int minute) =>
    '${(minute~/60).toString().padLeft(2,'0')}:${(minute%60).toString().padLeft(2,'0')}';
String examTiming(Map<String,dynamic> d) => d['startMinute'] is int && d['endMinute'] is int
    ? '${examClock(d['startMinute'] as int)}–${examClock(d['endMinute'] as int)} PKT' : 'Time not set';
String termCycleId(int year,String term) => '${year}_${const {'First Term':'first','Mid Term':'mid','Final Term':'final'}[term]}';
int? academicSessionStart(String title) {
  final match=RegExp(r'^\s*(\d{4})\s*[-–]\s*(\d{4})\s*$').firstMatch(title);
  if(match==null)return null;
  final start=int.parse(match[1]!);
  return start>=2000&&start<=2100&&int.parse(match[2]!)==start+1?start:null;
}
String? formalTermCategory(String name){
  switch(name.trim().toLowerCase()){
    case 'first term':case 'term 1':case 'term one':return 'First Term';
    case 'mid term':case 'midterm':case 'second term':case 'term 2':return 'Mid Term';
    case 'final term':case 'third term':case 'term 3':return 'Final Term';
    default:return null;
  }
}
String assessmentDocumentId(TeacherAssignment assignment,String kind,String date,String label){
  final subject=assignment.subjectId;
  final key=label.trim().toLowerCase();
  if(subject.isEmpty)throw StateError('Sync the teacher subject assignment before creating assessments.');
  if(key.isEmpty||key.length>100||key.contains('/')||assignment.classId.contains('/')||subject.contains('/')){
    throw ArgumentError('Use a non-empty assessment title or category without slash characters (up to 100 characters).');
  }
  return 'unique__'+assignment.classId+'__'+subject+'__'+kind+'__'+date+'__'+key;
}
(String,String)? scheduledExamDates(Iterable<String> days){
  final dates=days.where((d)=>DateTime.tryParse(d)!=null).toList()..sort();
  return dates.isEmpty?null:(dates.first,dates.last);
}
bool sameExamDraftValue(Object? a,Object? b){
  if(a is Map&&b is Map){
    return a.length==b.length&&a.keys.every((key)=>b.containsKey(key)&&sameExamDraftValue(a[key],b[key]));
  }
  if(a is List&&b is List){
    if(a.length!=b.length)return false;
    for(var i=0;i<a.length;i++){if(!sameExamDraftValue(a[i],b[i]))return false;}
    return true;
  }
  return a==b;
}
Map<String,Map<String,dynamic>> examDraftSheets(Map<String,dynamic>? draft){
  final out=<String,Map<String,dynamic>>{};
  final raw=draft?['classSchedules'];
  if(raw is Map){
    for(final e in raw.entries){if(e.value is Map)out[e.key.toString()]=Map<String,dynamic>.from(e.value as Map);}
  }else{
    final id=draft?['classId'];
    if(id is String&&id.isNotEmpty)out[id]={'papers':draft?['papers']??[],'pendingDates':draft?['pendingDates']??[]};
  }
  return out;
}
String examSlot(String classId,String date) => '${classId}__$date';
List<String> examStrings(dynamic value) => value is List ? value.whereType<String>().toList() : <String>[];
Map<String,String> examStringMap(dynamic value) => value is Map
    ? value.map((k,v)=>MapEntry(k.toString(),v.toString())) : <String,String>{};

bool termReadyToClose(Map<String,dynamic> cycle) {
  final papers=examStrings(cycle['paperIds']).toSet();
  final released=examStrings(cycle['releasedPaperIds']).toSet();
  final planned=examStrings(cycle['plannedClassIds']).toSet();
  final scheduled=examStrings(cycle['classIds']).toSet();
  return cycle['status']=='active' && papers.isNotEmpty && planned.isNotEmpty &&
    papers.length==released.length && released.containsAll(papers) &&
    scheduled.containsAll(planned);
}

class ExaminationRepository {
  ExaminationRepository({FirebaseFirestore? firestore, FirebaseAuth? auth,this.tenant})
      : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;
  final FirebaseFirestore _db;
  final SchoolTenantScope? tenant;
  FirebaseFirestore get db=>tenant==null?_db:throw StateError('Legacy examination database unavailable for registered schools.');
  final FirebaseAuth _auth;
  bool parentSyncPending=false;
  CollectionReference<Map<String,dynamic>> collection(String name)=>tenant?.collection(name)??_db.collection(name);
  static String? examVersion(Timestamp? t){if(t==null)return null;final second=DateTime.fromMillisecondsSinceEpoch(t.seconds*1000,isUtc:true).toIso8601String().split('.').first;return '$second.${t.nanoseconds.toString().padLeft(9,'0')}Z';}
  Future<Map<String,dynamic>> examRequest(String action,Map<String,dynamic> body)async{
    final t=tenant!;
    if(!SchoolTenantScope.examsEnabled||_auth.currentUser?.uid!=t.uid)throw StateError('School examination access unavailable.');
    final result=await SchoolAdminClient().request(action,body,t.schoolId);
    if(_auth.currentUser?.uid!=t.uid)throw StateError('School session changed.');return result;
  }
  Future<void> syncParentPaper(String id)async{
    try{await ParentPortalRepository.syncPaper(db,id);}catch(_){parentSyncPending=true;}
  }
  Future<void> _syncParentCycle(String id)async{
    try{await ParentPortalRepository.syncCycle(db,id);}catch(_){parentSyncPending=true;}
  }

  DocumentReference<Map<String,dynamic>> get termControl => collection('exam_term_control').doc('current');
  CollectionReference<Map<String,dynamic>> get terms => collection('exam_term_cycles');

  CollectionReference<Map<String,dynamic>> get termDrafts => collection('exam_term_drafts');

  Future<List<Map<String,dynamic>>> loadTermDrafts()async{
    final snapshot=await termDrafts.get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:20));
    return snapshot.docs.map((d)=>{...d.data(),'id':d.id}).toList()
      ..sort((a,b)=>(a['academicYear'] as int).compareTo(b['academicYear'] as int));
  }

  Future<Map<String,dynamic>> saveTermDraft({required int year,required String term,
      required Map<String,dynamic> data,Timestamp? expectedUpdate})async{
    if(!examTerms.contains(term)||year<2000||year>2100)throw ArgumentError('Invalid examination term.');
    final uid=_auth.currentUser?.uid??(throw StateError('Sign in again.'));
    final id=termCycleId(year,term),ref=termDrafts.doc(termCycleId(year,term));
    if(tenant!=null){final saved=await examRequest('examSaveDraft',{'year':year,'category':term,'value':data,'expectedUpdatedAt':examVersion(expectedUpdate)});return {...data,'id':id,'updatedAt':Timestamp(saved['seconds'] as int,saved['nanoseconds'] as int)};}
    final editId=termDrafts.doc().id;
    await db.runTransaction((tx)async{
      final existing=await tx.get(ref);
      final cycle=await tx.get(terms.doc(id));
      final sheets=examDraftSheets(data);
      if(sheets.length>100||utf8.encode(jsonEncode(data)).length>700000)throw StateError('Draft is too large. Reduce coverage text or publish completed class sheets first.');
      if(cycle.exists){
        final c=cycle.data()!;
        if(c['status']!='active')throw StateError('This term is already closed.');
        final remaining=examStrings(c['plannedClassIds']).toSet().difference(examStrings(c['classIds']).toSet());
        if(!remaining.containsAll(sheets.keys))throw StateError('A class is already scheduled or outside this term. Refresh.');
        if(c['startDate']!=data['startDate']||c['endDate']!=data['endDate'])throw StateError('Use the active examination window.');
      }
      if(existing.exists&&existing.data()?['updatedAt']!=expectedUpdate)throw StateError('A draft already exists or changed. Reopen it before editing.');
      if(!existing.exists&&expectedUpdate!=null)throw StateError('The draft was removed or published. Reopen the examination.');
      tx.set(ref,{...data,'academicYear':year,'category':term,'editId':editId,'updatedBy':uid,'updatedAt':FieldValue.serverTimestamp()});
    });
    final saved=await ref.get(const GetOptions(source:Source.server));
    if(saved.data()?['editId']!=editId)throw StateError('Draft was saved but changed again. Reopen it before editing.');
    return {...saved.data()!,'id':id};
  }

  Future<void> discardTermDraft(String id,Timestamp? expected)async{
    if(tenant!=null){final parts=id.split('_');final year=int.tryParse(parts.first);final term=const {'first':'First Term','mid':'Mid Term','final':'Final Term'}[parts.last];if(year==null||term==null)throw ArgumentError('Invalid term');await examRequest('examDiscardDraft',{'year':year,'category':term,'expectedUpdatedAt':examVersion(expected)});return;}
    final ref=termDrafts.doc(id);
    await db.runTransaction((tx)async{
      final old=await tx.get(ref);
      if(!old.exists||old.data()?['updatedAt']!=expected)throw StateError('Draft changed. Refresh before discarding.');
      tx.delete(ref);
    }).timeout(const Duration(seconds:30));
  }
  Future<Map<String,dynamic>?> loadActiveTerm() async {
    final control=await termControl.get(const GetOptions(source:Source.server));
    final id=control.data()?['cycleId'];
    if(id is! String || id.isEmpty) return null;
    final cycle=await terms.doc(id).get(const GetOptions(source:Source.server));
    if(!cycle.exists) throw StateError('The examination control record is incomplete.');
    final data=cycle.data()!;
    return data['status']=='active'?{...data,'id':cycle.id}:null;
  }

  Future<void> publishSchedule({required String role, required String kind,
    required String category, required String title, required DateTime start,
    required DateTime end, required List<ExamPaperDraft> papers,
    int? academicYear, String? activeCycleId, List<String> plannedClassIds = const [],
    Map<String,String> excludedDates = const {}, bool skipSunday = false, Timestamp? draftUpdatedAt}) async {
    if (kind != 'term' && kind != 'test') throw ArgumentError('Unsupported assessment type.');
    if (kind == 'term' && !canScheduleFormalExams(role)) throw StateError('Only exam administrators can schedule term examinations.');
    final error = validateExamSchedule(kind: kind, category: category, title: title,
      start: start, end: end, papers: papers);
    if (error != null) throw ArgumentError(error);
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sign in again.');
    if(tenant!=null){
      var year=academicYear??start.year;
      if(kind=='test'){final years=await collection('academic_years').get(const GetOptions(source:Source.server));final matches=years.docs.where((r){final d=r.data();return d['status']=='active'&&(d['start'] as String).compareTo(examDateKey(start))<=0&&(d['end'] as String).compareTo(examDateKey(end))>=0;}).toList();if(matches.length!=1)throw StateError('Choose a date in the active academic year.');year=academicSessionStart(matches.single.data()['title'] as String)??year;}
      await examRequest('examPublish',{'kind':kind,'category':category,'title':title,'year':year,'startDate':examDateKey(start),'endDate':examDateKey(end),'activeCycleId':activeCycleId,'plannedClassIds':plannedClassIds,'excludedDates':excludedDates,'skipSunday':skipSunday,'expectedUpdatedAt':examVersion(draftUpdatedAt),'papers':[for(final p in papers){'assignmentId':p.assignment.id,'date':examDateKey(p.date),'type':p.type,'maxMarks':p.maxMarks,'durationMinutes':p.durationMinutes,'startMinute':p.startMinute,'instructions':p.instructions,'syllabusCoverage':p.syllabusCoverage}]});return;
    }
    final exams = db.collection('examinations');
    final sessionId = exams.doc().id;
    final refs = kind=='test'
      ? [for(final p in papers)exams.doc(assessmentDocumentId(p.assignment,'test',examDateKey(p.date),category))]
      : List.generate(papers.length, (_) => exams.doc());
    Map<String,dynamic> fields(ExamPaperDraft paper) {
      final a=paper.assignment;
      return {
        'sessionId':sessionId,'kind':kind,'category':category,
        'sessionTitle':title.trim(),'title':'${title.trim()} – ${a.subject}',
        'startDate':examDateKey(start),'endDate':examDateKey(end),
        'examDate':examDateKey(paper.date),'paperType':paper.type,
        'startMinute':paper.startMinute,'endMinute':paper.endMinute,
        'endAt':Timestamp.fromDate(examInstant(paper.date,paper.endMinute)),
        'durationMinutes':paper.durationMinutes,'instructions':paper.instructions.trim(),
        if(paper.syllabusCoverage.isNotEmpty)'syllabusCoverage':paper.syllabusCoverage,
        'assignmentId':a.id,'staffId':a.staffId,'classId':a.classId,
        'className':a.className,'subject':a.subject,
        if(kind=='test')'subjectId':a.subjectId,
        'maxMarks':paper.maxMarks,'active':true,'resultStatus':'draft',
        'createdBy':user.uid,'createdAt':FieldValue.serverTimestamp(),
        'updatedAt':FieldValue.serverTimestamp(),
      };
    }
    if(kind=='test') {
      // Check visible legacy records as well as the deterministic new ID.
      final p=papers.single;
      final query=canManageExamCentre(role)?exams.where('classId',isEqualTo:p.assignment.classId):exams.where('staffId',isEqualTo:p.assignment.staffId).where('active',isEqualTo:true);
      final prior=await query.get(const GetOptions(source:Source.server));
      if(prior.docs.any((d)=>d.data()['kind']=='test'&&d.data()['classId']==p.assignment.classId&&d.data()['subject']==p.assignment.subject&&d.data()['category']==category&&d.data()['examDate']==examDateKey(p.date)))throw StateError('This subject already has this type of test on that date. Open the existing test.');
      final batch=db.batch();
      for(var i=0;i<papers.length;i++) {batch.set(refs[i],fields(papers[i]));}
      await batch.commit();
      for(final ref in refs){await syncParentPaper(ref.id);}
      return;
    }
    final year=academicYear ?? start.year;
    if(year<2000 || year>2100) throw ArgumentError('Choose a valid academic year.');
    // If a syllabus session is registered, the exam must use that same
    // starting-year identity. A session is optional for legacy workflows.
    if(activeCycleId==null){
      try{
        final sessions=await db.collection('academic_years').get(const GetOptions(source:Source.server));
        final first=examDateKey(start),last=examDateKey(end);
        final matches=sessions.docs.where((d){
          final v=d.data();
          return (v['start']??'').toString().compareTo(first)<=0&&(v['end']??'').toString().compareTo(last)>=0;
        }).toList();
        if(matches.length>1)throw StateError('The examination window matches multiple academic years. Correct the overlapping year dates.');
        if(matches.length==1){
          final data=matches.single.data();
          if(data['status']=='archived')throw StateError('This academic year is archived.');
          final linked=academicSessionStart((data['title']??'').toString());
          if(linked!=null&&linked!=year)throw StateError('Choose the academic year matching the examination calendar.');
        }
      }on FirebaseException catch(e){if(e.code!='permission-denied')rethrow;}
    }
    final id=termCycleId(year,category);
    if(activeCycleId!=null && activeCycleId!=id) throw StateError('Select the current active examination.');
    final cycleRef=terms.doc(id);
    final classId=papers.first.assignment.classId;
    final planned=plannedClassIds.toSet().toList()..sort();
    if(activeCycleId==null && !planned.contains(classId)) throw StateError('Choose an active planned class.');
    // Existing pre-cycle exams are preserved. Finish their active papers before opening a new cycle.
    if(activeCycleId==null) {
      final existing=await exams.where('active',isEqualTo:true).get(const GetOptions(source:Source.server));
      if(existing.docs.any((d)=>d.data()['kind']!='test' && d.data()['cycleId']==null && d.data()['resultStatus']!='released')) {
        throw StateError('Finish and release the existing legacy examination papers before opening a new term.');
      }
    }
    final roster=await db.collection('class_rosters').doc(classId).collection('students')
      .where('active',isEqualTo:true).get(const GetOptions(source:Source.server));
    final students=<String,dynamic>{for(final doc in roster.docs) doc.id:{
      'fullName':(doc.data()['fullName']??'Student').toString(),
      'guardianName':(doc.data()['guardianName']??'').toString(),
      'rollNo':(doc.data()['rollNo']??'').toString(),
    }};
    if(students.isEmpty || students.length>1000) throw StateError('Sync the active student roster before scheduling this class (1–1000 students).');
    final paperIds=refs.map((r)=>r.id).toList();
    await db.runTransaction((tx) async {
      final control=await tx.get(termControl);
      final currentId=control.data()?['cycleId'];
      final existing=await tx.get(cycleRef);
      final old=existing.data();
      final draft=await tx.get(termDrafts.doc(id));
      if(draft.exists&&draft.data()?['updatedAt']!=draftUpdatedAt)throw StateError('A shared draft already exists or changed. Resume it before publishing.');
      if(draftUpdatedAt!=null&&!draft.exists)throw StateError('The draft changed or was published. Reopen the examination.');
      Map<String,dynamic>? previous;
      if(currentId is String && currentId!=id) previous=(await tx.get(terms.doc(currentId))).data();
      if(activeCycleId==null) {
        if(old!=null) throw StateError('$category for $year–${year+1} already exists. Open the existing examination.');
        if(currentId!=null && (previous==null || previous['status']!='closed')) {
          throw StateError('An examination is still active. Complete and close it before creating another.');
        }
      } else {
        if(currentId!=id || old==null || old['status']!='active') throw StateError('The examination is no longer active.');
        if(!examStrings(old['plannedClassIds']).contains(classId)) throw StateError('This class was not included in the examination plan.');
        if(examStrings(old['classIds']).contains(classId)) throw StateError('This class already has a published date sheet.');
      }
      final off=old==null?excludedDates:examStringMap(old['excludedDates']);
      final skip=old==null?skipSunday:old['skipSunday']==true;
      final allowedStart=old==null?examDateKey(start):(old['startDate'] as String);
      final allowedEnd=old==null?examDateKey(end):(old['endDate'] as String);
      for(final p in papers) {
        final day=examDateKey(p.date);
        if(day.compareTo(allowedStart)<0 || day.compareTo(allowedEnd)>0 || off.containsKey(day) ||
          (skip && p.date.weekday==DateTime.sunday)) throw StateError('Paper date $day is outside the active examination calendar.');
      }
      final slots=examStringMap(old?['slots']);
      for(var i=0;i<papers.length;i++) {
        final slot=examSlot(classId,examDateKey(papers[i].date));
        if(slots.containsKey(slot)) throw StateError('The class already has a paper on this date.');
        slots[slot]=refs[i].id;
      }
      if(old==null) {
        tx.set(cycleRef,{
          'academicYear':year,'category':category,'title':title.trim(),'status':'active',
          'startDate':allowedStart,'endDate':allowedEnd,'excludedDates':off,'skipSunday':skip,
          'plannedClassIds':planned,'classIds':[classId],'paperIds':paperIds,
          'releasedPaperIds':<String>[],'slots':slots,'lastClassId':classId,
          'createdBy':user.uid,'createdAt':FieldValue.serverTimestamp(),'updatedAt':FieldValue.serverTimestamp(),
        });
        tx.set(termControl,{'cycleId':id,'updatedAt':FieldValue.serverTimestamp()});

      } else {
        tx.update(cycleRef,{'classIds':FieldValue.arrayUnion([classId]),
          'paperIds':FieldValue.arrayUnion(paperIds),'slots':slots,'lastClassId':classId,
          'updatedAt':FieldValue.serverTimestamp()});
      }
      if(draft.exists){
        final rest=examDraftSheets(draft.data())..remove(classId);
        if(rest.isEmpty){tx.delete(termDrafts.doc(id));}
        else{tx.update(termDrafts.doc(id),{'classSchedules':rest,'classId':'','papers':<dynamic>[],'pendingDates':<String>[],
          'editId':refs.first.id,'updatedBy':user.uid,'updatedAt':FieldValue.serverTimestamp()});}
      }
      for(var i=0;i<papers.length;i++) {
        tx.set(refs[i],{...fields(papers[i]),'cycleId':id,'expectedStudentIds':students.keys.toList(),
          'rosterSnapshot':students,'markedStudentIds':<String>[]});
      }
    });
    for(final ref in refs){await syncParentPaper(ref.id);}
    await _syncParentCycle(id);
  }

  Future<void> setTermResult(String examId,{required bool release}) async {
    if(tenant!=null){await examRequest('examSetResult',{'examId':examId,'release':release});return;}
    final paperRef=db.collection('examinations').doc(examId);
    await db.runTransaction((tx) async {
      final paper=(await tx.get(paperRef)).data();
      if(paper==null) throw StateError('Paper not found.');
      final id=paper['cycleId'];
      if(id is! String) {
        tx.update(paperRef,{'resultStatus':release?'released':'draft','updatedAt':FieldValue.serverTimestamp()});
        return;
      }
      final ref=terms.doc(id);
      final cycle=(await tx.get(ref)).data();
      if(cycle==null || cycle['status']!='active') throw StateError('This examination is closed.');
      final expected=examStrings(paper['expectedStudentIds']);
      final marked=examStrings(paper['markedStudentIds']);
      if(release && (paper['resultStatus']!='submitted' || expected.isEmpty || !marked.toSet().containsAll(expected))) {
        throw StateError('All student marks must be submitted before releasing results.');
      }
      if(release && (cycle['excludedDates'] as Map).containsKey(paper['examDate'])) throw StateError('Reschedule the paper from the school closure date first.');
      if(release && (paper['endAt'] as Timestamp).toDate().isAfter(DateTime.now())) throw StateError('The paper has not ended yet.');
      tx.update(paperRef,{'resultStatus':release?'released':'draft','updatedAt':FieldValue.serverTimestamp()});
      tx.update(ref,{'releasedPaperIds':release?FieldValue.arrayUnion([examId]):FieldValue.arrayRemove([examId]),
        'lastPaperId':examId,'updatedAt':FieldValue.serverTimestamp()});
    });
    await syncParentPaper(examId);
  }

  Future<void> closeTerm(String id) async {
    if(tenant!=null){await examRequest('examClose',{'cycleId':id});return;}
    final user=_auth.currentUser;
    if(user==null) throw StateError('Sign in again.');
    await db.runTransaction((tx) async {
      final ref=terms.doc(id);
      final cycle=(await tx.get(ref)).data();
      if(cycle==null || !termReadyToClose(cycle)) throw StateError('Schedule every planned class and release every paper result before closing.');
      tx.update(ref,{'status':'closed','closedBy':user.uid,'closedAt':FieldValue.serverTimestamp(),
        'updatedAt':FieldValue.serverTimestamp()});
    });
    await _syncParentCycle(id);
  }

  Future<void> markSchoolClosure(String id,String date,String reason,{Timestamp? expectedUpdate}) async {
    if(tenant!=null){await examRequest('examClosure',{'cycleId':id,'date':date,'reason':reason,'remove':false,'expectedUpdatedAt':examVersion(expectedUpdate)});return;}
    if(reason.trim().isEmpty || reason.length>200) throw ArgumentError('Enter a reason (up to 200 characters).');
    final affected=await db.collection('examinations').where('cycleId',isEqualTo:id)
      .get(const GetOptions(source:Source.server));
    if(affected.docs.any((doc) { final p=doc.data(); return p['examDate']==date &&
      (p['resultStatus']!='draft' || examStrings(p['markedStudentIds']).isNotEmpty); })) {
      throw StateError('A paper on this date already has recorded marks or released results. Choose another closure date.');
    }
    await db.runTransaction((tx) async {
      final ref=terms.doc(id);
      final cycle=(await tx.get(ref)).data();
      if(cycle==null || cycle['status']!='active') throw StateError('The examination is closed.');
      final off=examStringMap(cycle['excludedDates']);
      off[date]=reason.trim();
      tx.update(ref,{'excludedDates':off,'updatedAt':FieldValue.serverTimestamp()});
    });
    await _syncParentCycle(id);
  }

  Future<void> removeSchoolClosure(String id,String date,{Timestamp? expectedUpdate}) async {
    if(tenant!=null){await examRequest('examClosure',{'cycleId':id,'date':date,'remove':true,'expectedUpdatedAt':examVersion(expectedUpdate)});return;}
    await db.runTransaction((tx) async {
      final ref=terms.doc(id);
      final cycle=(await tx.get(ref)).data();
      if(cycle==null || cycle['status']!='active') throw StateError('The examination is closed.');
      final off=examStringMap(cycle['excludedDates']);
      off.remove(date);
      tx.update(ref,{'excludedDates':off,'updatedAt':FieldValue.serverTimestamp()});
    });
    await _syncParentCycle(id);
  }

  Future<void> reschedulePaper(String examId,DateTime newDate,int startMinute,int endMinute,String reason,{Timestamp? expectedUpdate}) async {
    if(tenant!=null){await examRequest('examReschedule',{'examId':examId,'date':examDateKey(newDate),'startMinute':startMinute,'endMinute':endMinute,'reason':reason,'expectedUpdatedAt':examVersion(expectedUpdate)});return;}
    final user=_auth.currentUser;
    if(user==null) throw StateError('Sign in again.');
    if(reason.trim().isEmpty || reason.length>200 || startMinute<0 || endMinute>=1440 ||
       endMinute<=startMinute || endMinute-startMinute>600) throw ArgumentError('Enter a reason and valid paper times.');
    await db.runTransaction((tx) async {
      final ref=db.collection('examinations').doc(examId);
      final paper=(await tx.get(ref)).data();
      if(paper==null || paper['cycleId'] is! String) throw StateError('Only active term-cycle papers can be rescheduled.');
      final cycleRef=terms.doc(paper['cycleId'] as String);
      final cycle=(await tx.get(cycleRef)).data();
      if(cycle==null || cycle['status']!='active' || paper['resultStatus']!='draft' ||
        examStrings(paper['markedStudentIds']).isNotEmpty) throw StateError('Only unmarked draft papers can be rescheduled.');
      final day=examDateKey(newDate);
      if(day.compareTo(cycle['startDate'] as String)<0 || (cycle['excludedDates'] as Map).containsKey(day) ||
        (cycle['skipSunday']==true && newDate.weekday==DateTime.sunday)) throw StateError('Choose an available examination day.');
      if(!examInstant(newDate,endMinute).isAfter(DateTime.now())) throw StateError('Choose a future examination time.');
      final slots=examStringMap(cycle['slots']);
      final oldSlot=examSlot(paper['classId'] as String,paper['examDate'] as String);
      final newSlot=examSlot(paper['classId'] as String,day);
      if(slots.containsKey(newSlot) && slots[newSlot]!=examId) throw StateError('This class already has a paper on that date.');
      slots.remove(oldSlot); slots[newSlot]=examId;
      final end=(cycle['endDate'] as String).compareTo(day)<0?day:cycle['endDate'];
      final history=List<dynamic>.from(paper['rescheduleHistory'] as List? ?? []);
      history.add({'previousDate':paper['examDate'],'previousStartMinute':paper['startMinute'],
        'previousEndMinute':paper['endMinute'],'newDate':day,'newStartMinute':startMinute,
        'newEndMinute':endMinute,'reason':reason.trim(),'by':user.uid,'at':Timestamp.now()});
      tx.update(ref,{'examDate':day,'startMinute':startMinute,'endMinute':endMinute,
        'durationMinutes':endMinute-startMinute,'endAt':Timestamp.fromDate(examInstant(newDate,endMinute)),
        'endDate':end,'rescheduleReason':reason.trim(),'rescheduleHistory':history,
        'updatedAt':FieldValue.serverTimestamp()});
      tx.update(cycleRef,{'slots':slots,'endDate':end,'lastPaperId':examId,'updatedAt':FieldValue.serverTimestamp()});
    });
    await syncParentPaper(examId);
  }

  Future<void> createAssignment({required TeacherAssignment assignment,
    required String title, required String instructions, required DateTime dueDate, String syllabusCoverage='',String kind='assignment',String role='owner'}) async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sign in again.');
    if (title.trim().isEmpty || title.trim().length > 100) throw ArgumentError('Enter an assignment title.');
    if(!['assignment','homework','activity'].contains(kind))throw ArgumentError('Invalid classwork type.');
    if(tenant!=null){
      if(!SchoolTenantScope.classworkEnabled||user.uid!=tenant!.uid)throw StateError('School classwork access unavailable.');
      await SchoolAdminClient().request('classworkCreate',{'assignmentId':assignment.id,'title':title,'instructions':instructions,'dueDate':examDateKey(dueDate),'syllabusCoverage':syllabusCoverage,'kind':kind},tenant!.schoolId);
      if(_auth.currentUser?.uid!=tenant!.uid)throw StateError('School session changed.');
      return;
    }
    final collection=db.collection('classwork');
    final key=assessmentDocumentId(assignment,kind,examDateKey(dueDate),title);
    final query=role=='teacher'?collection.where('staffId',isEqualTo:assignment.staffId):collection.where('classId',isEqualTo:assignment.classId);
    final prior=await query.get(const GetOptions(source:Source.server));
    if(prior.docs.any((d)=>d.data()['kind']==kind&&d.data()['classId']==assignment.classId&&d.data()['subject']==assignment.subject&&d.data()['dueDate']==examDateKey(dueDate)&&d.data()['title'].toString().trim().toLowerCase()==title.trim().toLowerCase()))throw StateError('This classwork already exists. Open the existing record.');
    await collection.doc(key).set({
      'kind': kind, 'title': title.trim(), 'instructions': instructions.trim(),
      'subjectId':assignment.subjectId,
      if(syllabusCoverage.isNotEmpty)'syllabusCoverage':syllabusCoverage,
      'dueDate': examDateKey(dueDate), 'assignmentId': assignment.id,
      'staffId': assignment.staffId, 'teacherUid': user.uid,
      'classId': assignment.classId, 'className': assignment.className,
      'subject': assignment.subject, 'active': true,
      'createdAt': FieldValue.serverTimestamp(), 'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // Only owner/principal may copy a teacher name into the limited directory.
  // Examiner never reads full staff profiles.
  Future<int> syncTeacherNames() async {
    final staff = await db.collection('staff').get(const GetOptions(source: Source.server));
    var batch = db.batch();
    var pending = 0;
    var total = 0;
    for (final doc in staff.docs) {
      final data = doc.data();
      if (data['roleType'] != 'teacher') continue;
      batch.set(db.collection('exam_teacher_directory').doc(doc.id), {
        'name': (data['fullName'] ?? doc.id).toString(),
        'active': data['active'] == true,
      });
      total++;
      if (++pending == 10) {
        await batch.commit();
        batch = db.batch(); pending = 0;
      }
    }
    if (pending > 0) await batch.commit();
    return total;
  }
}