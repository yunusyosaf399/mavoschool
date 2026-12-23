import '../data/school_sync_session.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/class_subject_repository.dart';
import '../data/examination_repository.dart';
import '../data/school_errors.dart';
import '../data/school_repository.dart';
import '../data/staff_repository.dart';
import 'exam_creation_wizard.dart';
import 'teacher_examinations_page.dart';
import 'exam_term_overview.dart';
import '../data/academic_print_documents.dart';
import 'school_print_wizard.dart';
import 'grade_policy_page.dart';
import '../data/grade_policy_repository.dart';
import 'classwork_scores_page.dart';
import 'exam_paper_page.dart';
import 'exam_documents_panel.dart';
import 'global_search_page.dart';
import '../data/exam_documents_repository.dart';
import 'school_tab_motion.dart';
import '../data/exam_paper.dart';
import '../data/assessment_marks_status.dart';

class ExaminationsPage extends StatefulWidget {
  const ExaminationsPage({super.key, required this.role,this.initialFilter='term',this.openCreate=false,this.initialTerm,this.initialYear,this.initialDateRange,this.tenant});
  final SchoolTenantScope? tenant;
  final String initialFilter;
  final bool openCreate;
  final String? initialTerm;
  final int? initialYear;
  final DateTimeRange? initialDateRange;
  final String role;
  @override
  State<ExaminationsPage> createState() => _ExaminationsPageState();
}

class _ExaminationsPageState extends State<ExaminationsPage> with SingleTickerProviderStateMixin {
  late final _repo = ExaminationRepository(tenant:widget.tenant);
  late final _db = _repo.db;
  // Retained tabs remain mounted simultaneously. Each StreamBuilder needs
  // its own subscription, even though the synchronization service shares the
  // underlying Firestore listener and immediately replays verified records.
  final _tabStreams=<String,Stream<List<QueryDocumentSnapshot<Map<String,dynamic>>>>>{};
  Stream<List<QueryDocumentSnapshot<Map<String,dynamic>>>> _recordsForTab(String filter)=>
    _tabStreams.putIfAbsent(filter,(){
      final tenant=widget.tenant;
      if(tenant!=null){
        final isWork=['assignment','homework','activity'].contains(filter);
        if(isWork?!SchoolTenantScope.classworkEnabled:!SchoolTenantScope.examsEnabled)throw StateError('Assessment module unavailable.');
        return tenant.collection(isWork?'classwork':'examinations').where('kind',isEqualTo:filter).snapshots(includeMetadataChanges:true).where((s)=>!s.metadata.isFromCache&&!s.metadata.hasPendingWrites&&FirebaseAuth.instance.currentUser?.uid==tenant.uid).map((s)=>s.docs);
      }
      return SchoolSyncSession.instance.watchReadOnly(_db.collection(filter=='assignment'||filter=='homework'?'classwork':'examinations'));
    });
  // One aggregate count per visible assessment per refresh, shared between
  // collapsed cards and expanded details. Never fetch full mark documents.
  final _markCounts=<String,Future<int>>{};
  bool get _showMarkStatus=>widget.role=='owner';
  Future<int> _markCount(DocumentReference<Map<String,dynamic>> ref,String collection)=>
    _markCounts.putIfAbsent(ref.path+'/'+collection,()async{
      final uid=FirebaseAuth.instance.currentUser?.uid;
      if(uid==null)throw StateError('Sign in again.');
      final result=await ref.collection(collection).count().get();
      if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School account changed.');
      final count=result.count;
      if(count==null)throw StateError('Marks count unavailable.');
      return count;
    });
  void _refreshMarkStatus(){
    if(mounted)setState(()=>_markCounts.clear());
  }
  void _invalidateMarkStatus(DocumentReference<Map<String,dynamic>> ref,String collection){
    if(mounted)setState(()=>_markCounts.remove(ref.path+'/'+collection));
  }
  Widget _marksLabel(AssessmentMarksStatus status){
    final theme=Theme.of(context);
    final locked=status.locked;
    final color=locked?theme.colorScheme.primary:theme.colorScheme.onSurfaceVariant;
    return Row(mainAxisSize:MainAxisSize.min,children:[
      Icon(locked?Icons.lock_outline:status.saved?Icons.save_outlined:Icons.info_outline,size:15,color:color),
      const SizedBox(width:5),
      Flexible(child:Text(status.label,style:theme.textTheme.bodySmall?.copyWith(color:color,fontWeight:locked?FontWeight.w600:FontWeight.normal))),
    ]);
  }
  Widget _markStatus(QueryDocumentSnapshot<Map<String,dynamic>> doc,{required bool classwork}){
    final d=doc.data(),result=d['resultStatus'];
    if(!classwork&&(result=='submitted'||result=='released')){
      return _marksLabel(assessmentMarksStatus(classwork:false,resultStatus:result));
    }
    return FutureBuilder<int>(future:_markCount(doc.reference,classwork?'grade_scores':'marks'),builder:(context,snapshot){
      if(snapshot.connectionState!=ConnectionState.done)return _marksLabel(const AssessmentMarksStatus('Checking saved marks…'));
      if(snapshot.hasError)return _marksLabel(const AssessmentMarksStatus('Marks status unavailable · refresh'));
      return _marksLabel(assessmentMarksStatus(classwork:classwork,resultStatus:result,count:snapshot.data));
    });
  }
  bool _busy = false;
  late String _filter = widget.tenant!=null?(_tabItems.any((t)=>t.$1==widget.initialFilter)?widget.initialFilter:_tabItems.first.$1):const ['term','test','assignment','homework','dmc','policy','paper','marks_sheet','exam_attendance','roll_slips'].contains(widget.initialFilter) && (widget.initialFilter!='paper'||canCreateExamPaper(widget.role))?widget.initialFilter:'term';
  late final _tabItems=widget.tenant!=null?[if(SchoolTenantScope.examsEnabled)...const [('term','Term Exams'),('test','Class Tests')],if(SchoolTenantScope.classworkEnabled)...const [('assignment','Assignments'),('homework','Homework'),('activity','Activities')],if(SchoolTenantScope.examsEnabled&&SchoolTenantScope.dmcEnabled)...const [('dmc','DMC'),('policy','Grade Policy')],if(SchoolTenantScope.examsEnabled&&SchoolTenantScope.examDocumentsEnabled)...const [('marks_sheet','Marks Sheet'),('exam_attendance','Exam Attendance'),('roll_slips','Roll No. Slips')],if(SchoolTenantScope.examsEnabled&&SchoolTenantScope.examAuthoringEnabled)const ('paper','Create Paper')]:[
    for(final item in const [('term','Term Exams'),('test','Class Tests'),('assignment','Assignments'),('homework','Homework'),('dmc','DMC'),('policy','Grade Policy'),('paper','Create Paper'),('marks_sheet','Marks Sheet'),('exam_attendance','Exam Attendance'),('roll_slips','Roll No. Slips')])
      if(item.$1!='paper'||canCreateExamPaper(widget.role))item,
  ];
  late final TabController _tabs;
  final _visitedTabs=<String>{};
  @override
  void initState(){
    super.initState();
    _tabs=TabController(length:_tabItems.length,vsync:this,initialIndex:_tabItems.indexWhere((item)=>item.$1==_filter),animationDuration:schoolTabDuration);
    _visitedTabs.add(_filter);
    _tabs.addListener(_syncTabs);
    if(widget.openCreate&&const ['term','test','assignment'].contains(_filter)&&canManageExamCentre(widget.role))WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)_create();});
  }
  void _syncTabs(){
    final next=_tabItems[_tabs.index].$1;
    if(mounted&&_filter!=next)setState((){_visitedTabs.add(next);_filter=next;});
  }
  void _searchExamTabs(){
    if(_busy||widget.role!='examiner')return;
    const aliases={
      'marks_sheet':'marksheet blank mark sheet manual marking register teacher weightage pdf print',
      'exam_attendance':'exam attendance sheet register invigilator presence absent signature pdf print',
      'roll_slips':'roll number slip roll no slip rollno admit card student photo pdf print',
    };
    Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>GlobalSearchPage(
      targets:[
        for(var i=0;i<_tabItems.length;i++)
          SchoolNavigationTarget('exams.'+_tabItems[i].$1,_tabItems[i].$2,'Examinations','Tabs',
            ()=>_changeTab(i),keywords:aliases[_tabItems[i].$1]??'examination'),
      ],
    )));
  }
  void _changeTab(int index){
    if(index>=0&&index<_tabs.length&&!_busy)_tabs.animateTo(index,curve:schoolTabCurve);
  }
  @override
  void dispose(){_tabs.removeListener(_syncTabs);_tabs.dispose();super.dispose();}
  bool get _admissionsAdmin => widget.role == 'owner' || widget.role == 'principal';

  void _message(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _sync() async {
    if (!_admissionsAdmin || _busy) return;
    setState(() => _busy = true);
    try {
      final links = await StaffRepository().syncTeacherClassLinks();
      final count = await SchoolRepository().syncClassRosters();
      final names = await _repo.syncTeacherNames();
      _message('Synced $count students, $links class links and $names teacher names.');
    } catch (error) { _message(schoolErrorMessage(error)); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _create({bool addClass = false, Map<String,dynamic>? draft}) async {
    if (_busy) return;
    final filter=_filter;
    setState(() => _busy = true);
    try {
      if(widget.tenant!=null){
        final tenant=widget.tenant!;
        final isWork=['assignment','homework','activity'].contains(filter);
        if((isWork?!SchoolTenantScope.classworkEnabled:!SchoolTenantScope.examsEnabled)||widget.role!='owner'||FirebaseAuth.instance.currentUser?.uid!=tenant.uid)throw StateError('Assessment access unavailable.');
        final cycle=filter=='term'?await _repo.loadActiveTerm():null;
        if(cycle!=null&&!addClass&&draft==null)throw StateError('Close the active examination or add a class to its date sheet.');
        if(addClass&&cycle==null)throw StateError('No active examination.');
        if(cycle!=null&&draft==null){final saved=await _repo.termDrafts.doc(cycle['id'] as String).get(const GetOptions(source:Source.server));if(saved.exists)draft={...saved.data()!,'id':saved.id};}
        final assignmentDocs=await tenant.collection('teacher_assignments').get(const GetOptions(source:Source.server));
        final classDocs=await tenant.collection('classes').get(const GetOptions(source:Source.server));
        final staffDocs=await tenant.collection('staff').get(const GetOptions(source:Source.server));
        final classes=classDocs.docs.map(SchoolClass.fromSnapshot).where((c)=>c.active).toList();
        final classNames={for(final c in classes)c.id:c.label};
        final names={for(final d in staffDocs.docs)if(d.data()['active']==true&&d.data()['roleType']=='teacher')d.id:(d.data()['fullName']??d.id).toString()};
        final catalog=<String,List<ClassSubject>>{};
        await Future.wait(classes.map((c)async{final docs=await tenant.collection('classes').doc(c.id).collection('subjects').get(const GetOptions(source:Source.server));catalog[c.id]=docs.docs.map(ClassSubject.fromSnapshot).where((s)=>s.active).toList();}));
        final assignments=assignmentDocs.docs.map(TeacherAssignment.fromSnapshot).where((a)=>a.active&&names.containsKey(a.staffId)&&classNames.containsKey(a.classId)&&(catalog[a.classId]?.any((s)=>s.id==a.subjectId)??false)).toList();
        if(assignments.isEmpty)throw StateError('Create an active class subject and teacher assignment first.');
        if(!mounted||FirebaseAuth.instance.currentUser?.uid!=tenant.uid)return;
        setState(()=>_busy=false);
        final saved=await Navigator.of(context).push<bool>(MaterialPageRoute(builder:(_)=>ExamCreationWizard(role:widget.role,assignments:assignments,teacherNames:names,classNames:classNames,classSubjects:catalog,initialKind:filter,tenant:tenant,activeCycle:cycle,initialDraft:draft,initialTerm:filter=='term'&&cycle==null?widget.initialTerm:null,initialYear:filter=='term'&&cycle==null?widget.initialYear:null,initialDateRange:filter=='term'&&cycle==null?widget.initialDateRange:null)));
        if(saved==true&&mounted)_message('Assessment published.');
        return;
      }
      if(filter=='term' && !canScheduleFormalExams(widget.role)) {_message('Only the owner or principal can create formal examinations.');return;}
      final cycle = filter == 'term' ? await _repo.loadActiveTerm() : null;
      final presetId=widget.initialTerm!=null&&widget.initialYear!=null?termCycleId(widget.initialYear!,widget.initialTerm!):null;
      if(filter=='term'&&presetId!=null&&draft==null&&!addClass){
        final existing=await _repo.terms.doc(presetId).get(const GetOptions(source:Source.server));
        if(existing.exists){
          if(cycle?['id']==presetId){addClass=true;}else{_message('This term is already scheduled. Its existing papers are listed in Examinations.');return;}
        }else{
          final saved=await _repo.termDrafts.doc(presetId).get(const GetOptions(source:Source.server));
          if(saved.exists)draft={...saved.data()!,'id':saved.id};
        }
      }
      if(filter=='term'&&draft!=null&&cycle?['id']==draft['id'])addClass=true;
      if(filter=='term'&&addClass&&cycle!=null&&draft==null){
        final saved=await _repo.termDrafts.doc(cycle['id'].toString()).get(const GetOptions(source:Source.server));
        if(saved.exists)draft={...saved.data()!,'id':saved.id};
      }
      if (filter == 'term' && cycle != null && !addClass) {
        _message('An examination is active. Close it before creating another, or add a class to its date sheet.'); return;
      }
      if (addClass && cycle == null) { _message('No active examination.'); return; }
      final assignments = await StaffRepository().watchAssignments().first.timeout(const Duration(seconds: 20));
      final nameDocs = await _db.collection('exam_teacher_directory').get();
      final names = <String,String>{for (final doc in nameDocs.docs)
        doc.id: (doc.data()['name'] ?? doc.id).toString()};
      if (_admissionsAdmin) {
        final staff = await StaffRepository().watchStaff().first.timeout(const Duration(seconds: 20));
        for (final person in staff) { if (person.isTeacher && person.active) names[person.id] = person.fullName; }
      }
      final classDocs = await _db.collection('classes').get(const GetOptions(source: Source.server));
      final classes = classDocs.docs.map(SchoolClass.fromSnapshot).where((c)=>c.active).toList();
      final classNames = {for(final c in classes) c.id:c.label};
      final inactiveTeachers = nameDocs.docs.where((d)=>d.data()['active']==false).map((d)=>d.id).toSet();
      final active = assignments.where((a)=>a.active && classNames.containsKey(a.classId)
        && !inactiveTeachers.contains(a.staffId)).toList();
      if(classes.isEmpty) { _message('Create an active class first.'); return; }
      final catalog = <String,List<ClassSubject>>{};
      await Future.wait(classes.map((c) async {
        final docs = await _db.collection('classes').doc(c.id).collection('subjects')
          .get(const GetOptions(source: Source.server));
        catalog[c.id] = docs.docs.map(ClassSubject.fromSnapshot).where((s)=>s.active).toList();
      }));
      if (!mounted) return;
      setState(() => _busy = false);
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => ExamCreationWizard(role: widget.role, assignments: active,
          teacherNames: names, classSubjects: catalog, classNames: classNames, activeCycle:cycle,
          initialTerm:filter=='term'&&cycle==null?widget.initialTerm:null,initialYear:filter=='term'&&cycle==null?widget.initialYear:null,
          initialDateRange:filter=='term'&&cycle==null?widget.initialDateRange:null,initialDraft:draft,
          initialKind: filter == 'assignment' ? 'assignment' : filter == 'test' ? 'test' : 'term')));
      if (saved == true) _message('Assessment published.');
    } catch (error) { _message(schoolErrorMessage(error)); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _resumeDraft()async{
    if(_busy)return;
    setState(()=>_busy=true);
    try{
      final drafts=await _repo.loadTermDrafts();
      if(!mounted)return;
      if(drafts.isEmpty){_message('No saved examination drafts.');return;}
      final choice=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>SimpleDialog(
        title:const Text('Resume examination draft'),children:[
          for(final d in drafts)SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,d),child:ListTile(
            title:Text(d['title'].toString()),subtitle:Text(d['academicYear'].toString()+' · '+d['category'].toString()+' · '+examDraftSheets(d).length.toString()+' prepared classes'))),
        ]));
      if(!mounted||choice==null)return;
      setState(()=>_busy=false);
      await _create(draft:choice);
    }catch(e){_message(schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _setPaper(QueryDocumentSnapshot<Map<String,dynamic>> doc, String action) async {
    try {
      if (action == 'results' || action == 'enterMarks') {
        await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
          TeacherExamMarksPage(examId: doc.id, exam: doc.data(), readOnly: action!='enterMarks',tenant:widget.tenant)));
        if(_showMarkStatus)_invalidateMarkStatus(doc.reference,'marks');
        return;
      }
      if (action == 'reschedule') { await _reschedule(doc); return; }
      final confirmed = await showDialog<bool>(context: context, builder: (context) =>
        AlertDialog(title: Text(action == 'release' ? 'Release subject results?' : 'Confirm change'),
          content: Text(action == 'release' ? 'Review the marks first. This releases this subject result internally.' :
            'Update the status of this paper?'),
          actions: [TextButton(onPressed: () => Navigator.pop(context,false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context,true), child: const Text('Confirm'))]));
      if (confirmed != true) return;
      if (action == 'release' || action == 'reopen') {
        await _repo.setTermResult(doc.id,release:action=='release');
        _message(_repo.parentSyncPending?'Paper updated. Owner: sync parent records.':'Paper updated.'); return;
      }
      if(widget.tenant!=null){
        if(!['archive','restore'].contains(action))throw StateError('Unsupported school examination action.');
        await _repo.examRequest('examSetActive',{'examId':doc.id,'active':action=='restore','expectedUpdatedAt':ExaminationRepository.examVersion(doc.data()['updatedAt'] as Timestamp?)});
        _message('Paper updated.');return;
      }
      await doc.reference.update({
        if (action == 'archive' || action == 'restore') 'active': action == 'restore',
        if (action == 'release' || action == 'reopen') 'resultStatus': action == 'release' ? 'released' : 'draft',
        'updatedAt': FieldValue.serverTimestamp(),
      });
      await _repo.syncParentPaper(doc.id);
      _message(_repo.parentSyncPending?'Paper updated. Owner: sync parent records.':'Paper updated.');
    } catch (error) { _message(schoolErrorMessage(error)); }
  }

  Future<void> _closeTerm(String id) async {
    final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Declare and close examination?'),
      content:const Text('Every planned class and paper must be complete. Closing permanently locks this annual term and permits a new examination.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Declare & close'))]));
    if(confirmed!=true)return;
    try {await _repo.closeTerm(id);_message(_repo.parentSyncPending?'Examination closed. Owner: sync parent records.':'Examination declared and closed.');}
    catch(error){_message(schoolErrorMessage(error));}
  }

  Future<void> _holiday(String id) async {
    try {
      final cycle=await _repo.loadActiveTerm();
      if(!mounted || cycle==null || cycle['id']!=id)return;
      final off=examStringMap(cycle['excludedDates']);
      final entries=off.entries.toList()..sort((a,b)=>a.key.compareTo(b.key));
      final choice=await showDialog<String>(context:context,builder:(context)=>AlertDialog(
        title:const Text('School holidays & closures'),
        content:SizedBox(width:480,child:SingleChildScrollView(child:Column(
          mainAxisSize:MainAxisSize.min,children:[
            if(entries.isEmpty) const Text('No excluded dates.'),
            for(final entry in entries) ListTile(
              title:Text(entry.key),subtitle:Text(entry.value),
              trailing:IconButton(tooltip:'Remove closure',icon:const Icon(Icons.delete_outline),
                onPressed:()=>Navigator.pop(context,entry.key))),
          ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(context,'add'),child:const Text('Add closure'))]));
      if(choice==null || !mounted)return;
      if(choice!='add') {
        final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
          title:const Text('Remove excluded date?'),
          content:Text('$choice will become available again. Previously rescheduled papers stay on their new dates.'),
          actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
            FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Remove'))]));
        if(confirmed==true) {
          await _repo.removeSchoolClosure(id,choice,expectedUpdate:cycle['updatedAt'] as Timestamp?);
          _message('Closure removed.');
        }
        return;
      }
      final now=schoolExamNow();
      final today=DateTime(now.year,now.month,now.day);
      final day=await showDatePicker(context:context,initialDate:today,firstDate:today,lastDate:DateTime(2100));
      if(day==null || !mounted)return;
      final reason=await showDialog<String>(context:context,builder:(_)=>const _ReasonDialog(title:'School holiday / closure',label:'Reason (Eid, disaster, public holiday, etc.)'));
      if(reason==null)return;
      await _repo.markSchoolClosure(id,examDateKey(day),reason,expectedUpdate:cycle['updatedAt'] as Timestamp?);
      _message('Closure saved. Reschedule any affected papers using their menu.');
    } catch(error){_message(schoolErrorMessage(error));}
  }

  Future<void> _reschedule(QueryDocumentSnapshot<Map<String,dynamic>> doc) async {
    final cycle=await _repo.loadActiveTerm();
    if(!mounted || cycle==null || cycle['id']!=doc.data()['cycleId']) {
      _message('This examination is not active.');return;
    }
    final now=schoolExamNow();
    final today=DateTime(now.year,now.month,now.day);
    final d=doc.data();
    final old=DateTime.tryParse(d['examDate'].toString()) ?? today;
    final first=old.isAfter(today)?old:today;
    final off=examStringMap(cycle['excludedDates']);
    final slots=examStringMap(cycle['slots']);
    bool available(DateTime date) {
      final key=examDateKey(date);
      final occupied=slots[examSlot(d['classId'].toString(),key)];
      return !off.containsKey(key) && (cycle['skipSunday']!=true || date.weekday!=DateTime.sunday)
        && (occupied==null || occupied==doc.id);
    }
    var initial=first;
    while(!available(initial) && initial.isBefore(DateTime(2100))) {initial=DateTime(initial.year,initial.month,initial.day+1);}
    if(!available(initial)) {_message('No available dates.');return;}
    final date=await showDatePicker(context:context,initialDate:initial,firstDate:first,
      lastDate:DateTime(2100),selectableDayPredicate:available);
    if(date==null || !mounted)return;
    final start=d['startMinute'] as int? ?? 540;
    final end=d['endMinute'] as int? ?? 600;
    final timing=await showDialog<_RescheduleDetails>(context:context,builder:(_)=>_RescheduleDialog(start:start,end:end));
    if(timing==null)return;
    try {
      await _repo.reschedulePaper(doc.id,date,timing.start,timing.end,timing.reason,expectedUpdate:d['updatedAt'] as Timestamp?);
      _message(_repo.parentSyncPending?'Paper rescheduled. Owner: sync parent records.':'Paper rescheduled to ${examDateKey(date)}.');
    } catch(error){_message(schoolErrorMessage(error));}
  }

  Widget _paper(QueryDocumentSnapshot<Map<String,dynamic>> doc) {
    final d = doc.data();
    final status = d['resultStatus'] ?? 'draft';
    final active = d['active'] == true;
    final managed = d['cycleId'] is String;
    final showStatus=_showMarkStatus&&d['kind']=='test';
    return ListTile(
      title: Text('${d['className'] ?? d['classId']} • ${d['subject'] ?? 'Subject'} • ${d['paperType'] ?? 'Theory'}'),
      subtitle: Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[Text('${d['examDate'] ?? 'No date'} • ${examTiming(d)} • ${d['maxMarks']} marks\n'
        'Results: $status${active ? '' : ' • Archived'}${d['rescheduleReason'] == null ? '' : '\nRescheduled: ${d['rescheduleReason']}'}'),if(showStatus)_markStatus(doc,classwork:false)]),
      trailing: PopupMenuButton<String>(onSelected: (v) => _setPaper(doc,v),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'results', child: Text('Review marks')),
          if(active&&status=='draft')const PopupMenuItem(value:'enterMarks',child:Text('Enter / update marks')),
          if (active && status == 'submitted') const PopupMenuItem(value: 'release', child: Text('Release results')),
          if (active && status != 'draft') const PopupMenuItem(value: 'reopen', child: Text('Reopen marks')),
          if (managed && active && status=='draft' && examStrings(d['markedStudentIds']).isEmpty)
            const PopupMenuItem(value:'reschedule',child:Text('Reschedule paper')),
          if (!managed) PopupMenuItem(value: active ? 'archive' : 'restore', child: Text(active ? 'Archive paper' : 'Restore paper')),
        ]),
    );
  }

  Future<void> _printDateSheet(List<QueryDocumentSnapshot<Map<String,dynamic>>> group)async{
    if(_busy)return;
    setState(()=>_busy=true);
    try{
      RegisteredPrintIdentity? branding;Uint8List? logo;
      final tenant=widget.tenant;
      if(tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(verified.uid!=tenant.uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
      final bytes=await AcademicPrintDocuments.dateSheet(group.map((d)=>d.data()).where((p)=>p['active']==true||p['resultStatus']=='released').toList(),branding:branding,registeredLogo:logo);
      if(mounted)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Examination date sheet')));
    }catch(e){_message(schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Widget _paperList(String filter) => StreamBuilder<List<QueryDocumentSnapshot<Map<String,dynamic>>>>(
    stream: _recordsForTab(filter),
    builder: (context,snapshot) {
      if (snapshot.hasError) return Center(child: Text(schoolErrorMessage(snapshot.error!)));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final groups = <String,List<QueryDocumentSnapshot<Map<String,dynamic>>>>{};
      for (final doc in snapshot.data!) {
        final d = doc.data();
        final kind = d['kind'] ?? 'term';
        if (kind != filter) continue;
        groups.putIfAbsent((d['cycleId'] ?? d['sessionId'] ?? doc.id).toString(), () => []).add(doc);
      }
      final ordered = groups.values.toList()..sort((a,b) =>
        (b.first.data()['startDate'] ?? b.first.data()['examDate'] ?? '').toString().compareTo(
        (a.first.data()['startDate'] ?? a.first.data()['examDate'] ?? '').toString()));
      if (ordered.isEmpty) return const Center(child: Text('No assessments in this section yet.'));
      return ListView.builder(padding: const EdgeInsets.fromLTRB(14,8,14,90),
        itemCount: ordered.length, itemBuilder: (context,index) {
          final group = ordered[index]..sort((a,b) => (a.data()['examDate'] ?? '').toString().compareTo((b.data()['examDate'] ?? '').toString()));
          final d = group.first.data();
          final actual=scheduledExamDates(group.map((p)=>(p.data()['examDate']??'').toString()));
          return Card(child: ExpansionTile(
            key: PageStorageKey(group.first.data()['cycleId'] ?? group.first.data()['sessionId'] ?? group.first.id),
            leading: const Icon(Icons.event_note_outlined),
            title: Text((d['sessionTitle'] ?? d['title'] ?? 'Examination').toString()),
            subtitle: Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[Text('${d['cycleId'] == null ? d['className'] ?? d['classId'] : 'School-wide term'} • ${group.length} papers\n' +
              (actual==null?'No scheduled dates':actual.$1+' – '+actual.$2)),
              if(_showMarkStatus&&filter=='test')for(final paper in group)_markStatus(paper,classwork:false)]),
            children: [Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:_busy?null:()=>_printDateSheet(group),icon:const Icon(Icons.print_outlined),label:const Text('Print date sheet'))),for (final doc in group) _paper(doc)],
          ));
        });
    },
  );

  Widget _workList(String filter) => StreamBuilder<List<QueryDocumentSnapshot<Map<String,dynamic>>>>(
    stream: _recordsForTab(filter), builder: (context,snapshot) {
      if (snapshot.hasError) return Center(child: Text(schoolErrorMessage(snapshot.error!)));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final docs = snapshot.data!.where((doc) => doc.data()['kind'] == filter && doc.data()['active'] != false).toList();
      docs.sort((a,b) => (b.data()['dueDate'] ?? '').toString().compareTo((a.data()['dueDate'] ?? '').toString()));
      if (docs.isEmpty) return const Center(child: Text('No classwork recorded yet.'));
      return ListView.builder(padding: const EdgeInsets.fromLTRB(14,8,14,90), itemCount: docs.length,
        itemBuilder: (context,i) {
          final doc=docs[i];
          final d = doc.data();
          return Card(child: ExpansionTile(
            key:PageStorageKey('work-'+doc.id),
            leading: const Icon(Icons.assignment_outlined),
            title: Text((d['title'] ?? 'Classwork').toString()),
            subtitle: Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[Text('${d['className'] ?? d['classId']} • ${d['subject']} • Due ${d['dueDate']}'),if(_showMarkStatus)_markStatus(doc,classwork:true)]),
            children: [Padding(padding: const EdgeInsets.all(14), child: Text((d['instructions'] ?? '').toString())),OutlinedButton.icon(onPressed:()async{await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>ClassworkScoresPage(workId:doc.id,work:d,role:widget.role,tenant:widget.tenant)));if(_showMarkStatus)_invalidateMarkStatus(doc.reference,'grade_scores');},icon:const Icon(Icons.fact_check_outlined),label:const Text('Record / view student marks'))],
          ));
        });
    });

  @override
  Widget build(BuildContext context) {
    if (!canManageExamCentre(widget.role)) return const Scaffold(body: Center(child: Text('Access denied.')));
    return Scaffold(
      appBar: AppBar(title: Text(widget.tenant==null||SchoolTenantScope.examsEnabled?'Examinations':'Classwork & homework'),
        actions: [
          IconButton(tooltip:'Previous examination tab',onPressed:_busy||_tabs.index==0?null:()=>_changeTab(_tabs.index-1),icon:const Icon(Icons.chevron_left)),
          IconButton(tooltip:'Next examination tab',onPressed:_busy||_tabs.index==_tabs.length-1?null:()=>_changeTab(_tabs.index+1),icon:const Icon(Icons.chevron_right)),
          if (widget.tenant==null&&_admissionsAdmin) IconButton(tooltip: 'Sync student rosters & teachers', onPressed: _busy ? null : _sync,
            icon: const Icon(Icons.sync)),
          if(widget.role=='examiner')IconButton(tooltip:'Global search',onPressed:_busy?null:_searchExamTabs,icon:const Icon(Icons.search)),
          if (widget.role == 'examiner') IconButton(tooltip: 'Sign out',
            onPressed: () => FirebaseAuth.instance.signOut(), icon: const Icon(Icons.logout)),
        ],
        bottom:TabBar(controller:_tabs,isScrollable:true,tabAlignment:TabAlignment.start,
          tabs:[for(final item in _tabItems)Tab(text:item.$2)])),
      floatingActionButton: (['dmc','policy','paper','marks_sheet','exam_attendance','roll_slips'].contains(_filter)||widget.tenant==null&&_filter=='homework' || (_filter=='term' && !canScheduleFormalExams(widget.role))) ? null : FloatingActionButton.extended(
        onPressed: _busy ? null : () => _create(), icon: const Icon(Icons.add), label: const Text('Create assessment')),
      body: SafeArea(child: Column(children:[
        if(_busy)const LinearProgressIndicator(),
        Expanded(child:SchoolRetainedTabs(index:_tabItems.indexWhere((item)=>item.$1==_filter),
          onSwipe:_busy?null:_changeTab,
          children:[for(final item in _tabItems)
            if(_visitedTabs.contains(item.$1))_tabContent(item.$1)else const SizedBox.shrink()],
        )),
      ])),
    );
  }
  Widget _tabContent(String filter){
    if(widget.tenant!=null&&filter=='paper')return ExamPaperPanel(role:widget.role,tenant:widget.tenant);
    if(widget.tenant!=null&&['marks_sheet','exam_attendance','roll_slips'].contains(filter))return ExamDocumentsPanel(key:ValueKey(filter),role:widget.role,kind:filter=='marks_sheet'?ExamDocumentKind.marks:filter=='exam_attendance'?ExamDocumentKind.attendance:ExamDocumentKind.slips,tenant:widget.tenant);
    if(widget.tenant!=null&&filter=='dmc')return DmcPanel(role:widget.role,repository:GradePolicyRepository(tenant:widget.tenant));
    if(widget.tenant!=null&&filter=='policy')return GradePolicyPanel(role:widget.role,repository:GradePolicyRepository(tenant:widget.tenant));
    if(widget.tenant!=null){final isWork=['assignment','homework','activity'].contains(filter);return Column(children:[
      Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:_refreshMarkStatus,icon:const Icon(Icons.refresh),label:const Text('Refresh marks status'))),
      if(filter=='term')TextButton.icon(onPressed:_busy?null:_resumeDraft,icon:const Icon(Icons.edit_calendar),label:const Text('Resume saved term draft')),
      if(filter=='term')ExamTermOverview(tenant:widget.tenant,onAddClass:_busy?null:()=>_create(addClass:true),onClose:_closeTerm,onHoliday:_holiday,compact:true),
      Expanded(child:isWork?_workList(filter):_paperList(filter))]);}
    if(filter=='marks_sheet')return ExamDocumentsPanel(key:const ValueKey('marks-sheet'),role:widget.role,kind:ExamDocumentKind.marks);
    if(filter=='exam_attendance')return ExamDocumentsPanel(key:const ValueKey('exam-attendance'),role:widget.role,kind:ExamDocumentKind.attendance);
    if(filter=='roll_slips')return ExamDocumentsPanel(key:const ValueKey('roll-slips'),role:widget.role,kind:ExamDocumentKind.slips);
    if(filter=='paper')return ExamPaperPanel(role:widget.role);
    if(filter=='dmc')return DmcPanel(role:widget.role);
    if(filter=='policy')return GradePolicyPanel(role:widget.role);
    return Column(children:[
      if(_showMarkStatus&&['test','homework','assignment'].contains(filter))Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:_refreshMarkStatus,icon:const Icon(Icons.refresh,size:18),label:const Text('Refresh marks status'))),
      if(_admissionsAdmin&&filter=='term')const Padding(padding:EdgeInsets.symmetric(horizontal:16,vertical:4),
        child:Text('After changing school rosters or teacher names, use the sync button before scheduling.',style:TextStyle(fontSize:12))),
      if(filter=='term'&&canScheduleFormalExams(widget.role))Align(alignment:Alignment.centerLeft,
        child:TextButton.icon(onPressed:_busy?null:_resumeDraft,icon:const Icon(Icons.edit_calendar),label:const Text('Resume saved term draft'))),
      if(filter=='term')ExamTermOverview(onAddClass:_busy||!canScheduleFormalExams(widget.role)?null:()=>_create(addClass:true),
        onClose:_closeTerm,onHoliday:_holiday,compact:true),
      Expanded(child:filter=='assignment'||filter=='homework'?_workList(filter):_paperList(filter)),
    ]);
  }
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title,required this.label});
  final String title,label;
  @override
  State<_ReasonDialog> createState()=>_ReasonDialogState();
}
class _ReasonDialogState extends State<_ReasonDialog> {
  final _reason=TextEditingController();
  @override
  void dispose(){_reason.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>AlertDialog(title:Text(widget.title),
    content:TextField(controller:_reason,maxLength:200,autofocus:true,onChanged:(_)=>setState((){}),
      decoration:InputDecoration(labelText:widget.label)),
    actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_reason.text.trim().isEmpty?null:()=>Navigator.pop(context,_reason.text.trim()),child:const Text('Save'))]);
}
class _RescheduleDetails {
  const _RescheduleDetails(this.start,this.end,this.reason);
  final int start,end;
  final String reason;
}
class _RescheduleDialog extends StatefulWidget {
  const _RescheduleDialog({required this.start,required this.end});
  final int start,end;
  @override
  State<_RescheduleDialog> createState()=>_RescheduleDialogState();
}
class _RescheduleDialogState extends State<_RescheduleDialog> {
  late int _start=widget.start,_end=widget.end;
  final _reason=TextEditingController();
  @override
  void dispose(){_reason.dispose();super.dispose();}
  Future<void> _pick(bool start) async {
    final minute=start?_start:_end;
    final t=await showTimePicker(context:context,initialTime:TimeOfDay(hour:minute~/60,minute:minute%60));
    if(t!=null && mounted)setState((){if(start){_start=t.hour*60+t.minute;}else{_end=t.hour*60+t.minute;}});
  }
  @override
  Widget build(BuildContext context)=>AlertDialog(scrollable:true,title:const Text('Reschedule paper'),
    content:Column(mainAxisSize:MainAxisSize.min,children:[
      ListTile(title:const Text('Start time (PKT)'),subtitle:Text(examClock(_start)),onTap:()=>_pick(true)),
      ListTile(title:const Text('End time (PKT)'),subtitle:Text(examClock(_end)),onTap:()=>_pick(false)),
      TextField(controller:_reason,maxLength:200,onChanged:(_)=>setState((){}),
        decoration:const InputDecoration(labelText:'Reason for rescheduling')),
    ]),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_reason.text.trim().isEmpty || _end<=_start || _end-_start>600?null:
        ()=>Navigator.pop(context,_RescheduleDetails(_start,_end,_reason.text.trim())),child:const Text('Confirm reschedule'))]);
}
