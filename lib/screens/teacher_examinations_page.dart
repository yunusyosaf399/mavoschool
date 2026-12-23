import 'dart:ui' show PointerDeviceKind;
import '../data/school_tenant_scope.dart';
import '../data/tenant_exam_member.dart';
import '../data/school_repository.dart';
import 'student_avatar.dart';
import 'school_data_admin_page.dart';
import 'school_upload_queue_page.dart';
import '../data/parent_portal_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/school_errors.dart';
import '../data/examination_repository.dart';
import '../data/school_sync_session.dart';
import '../data/attendance_repository.dart';
import '../data/offline_attendance.dart';
import '../data/staff_repository.dart';
import 'exam_creation_wizard.dart';
import 'exam_paper_page.dart';
import 'school_tab_motion.dart';

class TeacherExaminationsPage extends StatefulWidget {
  const TeacherExaminationsPage({super.key, required this.staffId, this.testsOnly = false,this.initialCreatePaper=false,this.member});
  final TenantExamMember? member;
  final bool initialCreatePaper;
  final bool testsOnly;
  final String staffId;
  @override
  State<TeacherExaminationsPage> createState()=>_TeacherExaminationsPageState();
}
class _TeacherExaminationsPageState extends State<TeacherExaminationsPage>{
  late Stream<List<({String id,Map<String,dynamic> data})>> _stream=_records();
  Stream<List<({String id,Map<String,dynamic> data})>> _records()=>widget.member==null?OfflineAttendance.watchTeacherAssessments(widget.staffId,'exam').map((rows)=>rows.map((r)=>(id:r.id,data:r.data)).toList()):widget.member!.list('examTeacherList').then((rows)=>rows.map((r)=>(id:r['id'] as String,data:r)).toList()).asStream();
  void _refresh(){if(mounted&&widget.member!=null)setState(()=>_stream=_records());}
  String get staffId=>widget.staffId;
  bool get testsOnly=>widget.testsOnly;
  bool get initialCreatePaper=>widget.initialCreatePaper;

  @override
  Widget build(BuildContext context) {
    final single=testsOnly||widget.member!=null;
    return DefaultTabController(length:single?1:2,initialIndex:!single&&initialCreatePaper?1:0,animationDuration:schoolTabDuration,child:Scaffold(
      appBar: AppBar(title: const Text('Examinations & marks',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        actions:[if(widget.member!=null)IconButton(onPressed:_refresh,icon:const Icon(Icons.refresh),tooltip:'Refresh examinations')],
        bottom:single?null:const TabBar(isScrollable:true,tabAlignment:TabAlignment.start,tabs:[Tab(text:'Examinations'),Tab(text:'Create Paper')])),
      floatingActionButton: testsOnly ? Builder(builder:(context)=>AnimatedBuilder(animation:DefaultTabController.of(context),builder:(context,_)=>DefaultTabController.of(context).index!=0?const SizedBox.shrink():FloatingActionButton.extended(
        onPressed: () async {
          try {
            final assignments = widget.member==null?await StaffRepository().watchAssignmentsForStaff(staffId).first.timeout(const Duration(seconds: 20)):await widget.member!.assignments();
            if (!context.mounted) return;
            if (assignments.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No assigned subjects.')));
              return;
            }
            await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) =>
              ExamCreationWizard(role: 'teacher', assignments: assignments, initialKind: 'test',member:widget.member)));
            _refresh();
          } catch (error) {
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(schoolErrorMessage(error))));
          }
        }, icon: const Icon(Icons.add), label: const Text('New class test')))) : null,
      body: ScrollConfiguration(behavior:ScrollConfiguration.of(context).copyWith(dragDevices:{...ScrollConfiguration.of(context).dragDevices,PointerDeviceKind.mouse}),child:TabBarView(physics:const SchoolTabPhysics(),children:[StreamBuilder<List<({String id,Map<String,dynamic> data})>>(
        stream: _stream,
        builder: (context, snapshot) {
          if(widget.member!=null&&FirebaseAuth.instance.currentUser?.uid!=widget.member!.accountUid)return const _ExamMessage(message:'School session changed.',icon:Icons.lock_outline);
          if (snapshot.hasError) return _ExamMessage(
            message: schoolErrorMessage(snapshot.error!),
            icon: Icons.cloud_off_outlined);
          if (!snapshot.hasData) return const _ExamMessage(
            message: 'Loading examinations…',
            icon: Icons.hourglass_top_rounded);
          final exams = snapshot.data!.where((doc) => testsOnly ? doc.data['kind'] == 'test' : doc.data['kind'] != 'test').toList();
          exams.sort((a,b) => (b.data['examDate'] ?? '').toString().compareTo((a.data['examDate'] ?? '').toString()));
          if (exams.isEmpty) return const _ExamMessage(
            message: 'No examinations have been published for your assigned subjects yet.',
            icon: Icons.fact_check_outlined);
          return ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: exams.length,
            itemBuilder: (context, index) {
              final doc = exams[index];
              final data = doc.data;
              return Card(
                margin: const EdgeInsets.only(bottom: 9),
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.fact_check_outlined)),
                  title: Text((data['title'] as String?) ?? 'Examination',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    '${data['className'] ?? data['classId']} • ${data['subject']}\n'
                    'Date: ${data['examDate'] ?? 'Not set'} • ${examTiming(data)}\nMax: ${data['maxMarks']} • ${data['resultStatus'] ?? 'draft'}' + (data['syllabusCoverage'] is String ? '\nSyllabus coverage attached' : ''),
                    style: const TextStyle(fontSize: 11)),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {if(widget.member!=null&&FirebaseAuth.instance.currentUser?.uid!=widget.member!.accountUid)return;
                    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TeacherExamMarksPage(examId:doc.id,exam:data,teacherRequests:widget.member==null,member:widget.member)));
                    _refresh();
                  },
                ),
              );
            },
          );
        },
      ),if(!single)ExamPaperPanel(role:'teacher',staffId:staffId)])),
    ));
  }
}

class TeacherExamMarksPage extends StatefulWidget {
  const TeacherExamMarksPage({
    super.key, required this.examId, required this.exam, this.readOnly = false,this.teacherRequests=false,this.tenant,this.member,
  });
  final TenantExamMember? member;
  final SchoolTenantScope? tenant;
  final String examId;
  final Map<String, dynamic> exam;
  final bool readOnly,teacherRequests;

  @override
  State<TeacherExamMarksPage> createState() => _TeacherExamMarksPageState();
}

class _TeacherExamMarksPageState extends State<TeacherExamMarksPage> {
  final _db = FirebaseFirestore.instance;
  final _controllers = <String, TextEditingController>{};
  final _loadedScores=<String,double>{};
  final _queuedScores=<String,double>{};
  int _blockedScores=0;
  bool _closedTerm=false;
  bool get _offlineTeacher=>widget.member==null&&widget.teacherRequests&&OfflineAttendance.supported;
  late Future<List<_ExamStudent>> _rosterFuture;
  Stream<List<QueryDocumentSnapshot<Map<String,dynamic>>>>? _readOnlyMarks;
  bool get _managed => widget.member!=null||widget.tenant!=null||widget.exam['cycleId'] is String;
  Map<String,dynamic>? _verifiedExam;
  Map<String,dynamic> get _exam=>_verifiedExam??widget.exam;
  CollectionReference<Map<String,dynamic>> _collection(String name){if(widget.member!=null)throw StateError('Member reads require the verified examination service.');return widget.tenant?.collection(name)??_db.collection(name);}
  bool _saving = false;
  String? _error;
  late bool _locked = widget.readOnly || (widget.exam['resultStatus'] ?? 'draft') != 'draft';

  String get _classId => (_exam['classId'] as String?) ?? '';
  double get _maxMarks => (_exam['maxMarks'] as num?)?.toDouble() ?? 0;

  @override
  void initState() {
    super.initState();
    if(widget.readOnly&&widget.member==null){
      final ref=_collection('examinations').doc(widget.examId).collection('marks');
      _readOnlyMarks=widget.tenant==null?SchoolSyncSession.instance.watchExamMarks(ref):ref.snapshots(includeMetadataChanges:true).where((s)=>!s.metadata.isFromCache&&!s.metadata.hasPendingWrites).map((s)=>s.docs);
    }
    _rosterFuture = _loadRoster();
  }

  Future<List<_ExamStudent>> _loadRoster() async {
    final students=<_ExamStudent>[];
    if(widget.member!=null){
      final data=await widget.member!.request('examTeacherRegister',{'examId':widget.examId});
      final paper=Map<String,dynamic>.from(data['paper'] as Map);
      paper['endAt']=Timestamp.fromMillisecondsSinceEpoch(paper['endAtMillis'] as int);
      _verifiedExam=paper;_closedTerm=data['closed']==true;_locked=widget.readOnly||_closedTerm||paper['resultStatus']!='draft'||(paper['schoolClosure']??'').toString().isNotEmpty;
      final roster=paper['rosterSnapshot'] as Map,scores=data['scores'] as Map;
      if(!mounted)return students;
      for(final id in examStrings(paper['expectedStudentIds'])){final r=roster[id] as Map;students.add(_ExamStudent(id,(r['fullName']??'Student').toString(),(r['rollNo']??'').toString(),(r['guardianName']??'').toString()));final value=(scores[id] as Map?)?['score'];if(value is num)_loadedScores[id]=value.toDouble();_controllers[id]=TextEditingController(text:value?.toString()??'');}
      return students;
    }
    if(_managed) {
      final snapshot=widget.exam['rosterSnapshot'] as Map;
      for(final id in examStrings(widget.exam['expectedStudentIds'])) {
        final data=snapshot[id] as Map;
        students.add(_ExamStudent(id,(data['fullName']??'Student').toString(),(data['rollNo']??'').toString(),(data['guardianName']??'').toString()));
      }
    } else {
      final roster=await AttendanceRepository().loadSafeRoster(_classId,preferLocal:_offlineTeacher);
      for(final student in roster){
        students.add(_ExamStudent(student.id,student.fullName,student.rollNo,student.guardianName));
      }
    }
    // Older locked exam rosters lack the guardian name. Enrich only from the
    // currently authorized class roster; never change the historical snapshot.
    if(widget.tenant==null&&students.any((s)=>s.guardianName.isEmpty)){
      try{
        final current=await AttendanceRepository().loadSafeRoster(_classId,preferLocal:_offlineTeacher);
        final names={for(final student in current)student.id:student.guardianName};
        for(var i=0;i<students.length;i++){
          final s=students[i];
          if(s.guardianName.isEmpty&&names.containsKey(s.id))students[i]=_ExamStudent(s.id,s.name,s.rollNo,names[s.id]!);
        }
      }catch(_){}
    }
    // The results viewer subscribes to verified live marks separately.
    // Editable forms always take a fresh server snapshot for conflict checks.
    if(widget.readOnly)return students;
    if(widget.teacherRequests&&_managed){
      try{
        final term=await _db.collection('exam_term_cycles').doc(widget.exam['cycleId'] as String).get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:8));
        _closedTerm=term.data()?['status']!='active';
      }catch(_){/* Offline entry remains available; correction rechecks server. */}
    }
    final account=FirebaseAuth.instance.currentUser?.uid;
    if(account==null)throw StateError('Sign in again.');
    final Map<String,dynamic> saved;
    if(_offlineTeacher){
      saved=Map<String,dynamic>.from((await OfflineAttendance.academicRegister(
        'exam',widget.examId,accountUid:account))['scores'] as Map);
      for(final job in await OfflineAttendance.academicPending('exam',widget.examId)){
        for(final entry in (job['marks'] as Map).entries){
          if(entry.value is num){
            _queuedScores[entry.key as String]=(entry.value as num).toDouble();
            if(job['state']=='blocked')_blockedScores++;
          }
        }
      }
    }else{
      final marks=await _collection('examinations').doc(widget.examId)
        .collection('marks').get(const GetOptions(source:Source.server));
      saved={for(final mark in marks.docs)mark.id:mark.data()};
    }
    if(!mounted)return students;
    if(FirebaseAuth.instance.currentUser?.uid!=account)throw StateError('School account changed.');
    for(final entry in saved.entries){
      final score=(entry.value as Map)['score'];
      if(score is num)_loadedScores[entry.key]=score.toDouble();
    }
    for(final student in students){
      final score=_queuedScores[student.id]??_loadedScores[student.id];
      _controllers[student.id]=TextEditingController(text:score?.toString()??'');
    }
    for(final student in students) {
      _controllers.putIfAbsent(student.id,()=>TextEditingController());
    }
    return students;
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _requestScore(String id)async{
    if(_saving||!widget.teacherRequests||_closedTerm)return;
    final before=_loadedScores[id];
    final proposed=double.tryParse(_controllers[id]?.text.trim()??'');
    setState((){_saving=true;_error=null;});
    try{
      final accepted=await requestVerifiedScoreCorrection(context,
        path:'examinations/'+widget.examId+'/marks/'+id,
        proposed:proposed!=null&&proposed!=before?proposed:null);
      if(!mounted)return;
      if(accepted){
        if(before!=null&&!_queuedScores.containsKey(id))_controllers[id]?.text=before.toString();
        setState(()=>_error='Correction submitted. Open Change requests to track approval. Refresh the register after approval.');
      }
    }finally{if(mounted)setState(()=>_saving=false);}
  }

  Future<void> _save(
    List<_ExamStudent> roster, {bool submit = false}
  ) async {
    if (_saving || _locked) return;
    if(submit&&_queuedScores.isNotEmpty){
      setState(()=>_error='Reopen this register after all queued marks synchronize before submitting results.');
      return;
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() => _error = 'Sign in again to save examination marks.');
      return;
    }
    if(submit && _managed && (_exam['endAt'] as Timestamp).toDate().isAfter(DateTime.now())) {
      setState(()=>_error='The paper has not ended yet. Save draft marks only.'); return;
    }
    final scores = <String,double>{};
    for (final student in roster) {
      final text = _controllers[student.id]?.text.trim() ?? '';
      if (text.isEmpty && !submit) continue;
      final score = double.tryParse(text);
      if (score == null || !score.isFinite || score < 0 || score > _maxMarks) {
        setState(() => _error = submit ? 'Enter valid marks for every student before submitting.' :
          'Marks must be a number from 0 to $_maxMarks.');
        return;
      }
      scores[student.id] = score;
    }
    if (scores.isEmpty) {
      setState(() => _error = 'Enter at least one student mark before saving.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      if(widget.member!=null){
        final entries=scores.entries.where((e)=>_loadedScores[e.key]!=e.value).toList();
        if(entries.any((e)=>_loadedScores.containsKey(e.key)))throw StateError('Saved marks require school-approved correction.');
        for(var i=0;i<entries.length;i+=200){final chunk=entries.skip(i).take(200).toList();await widget.member!.request('examSaveMarks',{'examId':widget.examId,'scores':Map<String,double>.fromEntries(chunk),'expected':{for(final e in chunk)e.key:_loadedScores[e.key]}});for(final e in chunk)_loadedScores[e.key]=e.value;}
        if(submit)await widget.member!.request('examSubmit',{'examId':widget.examId,'expectedScores':scores});
        if(mounted){setState(()=>_locked=submit);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(submit?'Results submitted for review.':'Examination marks saved.')));}return;
      }
      if(widget.tenant!=null){
        final repo=ExaminationRepository(tenant:widget.tenant);
        final entries=scores.entries.where((e)=>_loadedScores[e.key]!=e.value).toList();
        for(var i=0;i<entries.length;i+=200){final chunk=entries.skip(i).take(200).toList();await repo.examRequest('examSaveMarks',{'examId':widget.examId,'scores':Map<String,double>.fromEntries(chunk),'expected':{for(final e in chunk)e.key:_loadedScores[e.key]}});for(final e in chunk)_loadedScores[e.key]=e.value;}
        if(submit)await repo.examRequest('examSubmit',{'examId':widget.examId});
        if(mounted){if(submit)setState(()=>_locked=true);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(submit?'Results submitted for review.':'Examination marks saved.')));}return;
      }
      final ref = _db.collection('examinations').doc(widget.examId);
      if(_offlineTeacher){
        final fresh={for(final entry in scores.entries)
          if(!_loadedScores.containsKey(entry.key)&&!_queuedScores.containsKey(entry.key))entry.key:entry.value};
        if(fresh.isNotEmpty){
          await OfflineAttendance.enqueueAcademic('exam',widget.examId,_classId,_maxMarks,fresh);
          if(!mounted)return;
          setState((){_queuedScores.addAll(fresh);});
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text(
            'New marks saved on device. They will upload automatically when connected.')));
          if(submit){
            setState(()=>_error='Reopen after synchronization to submit official results.');
            return;
          }
        }
        scores.removeWhere((id,_)=>_queuedScores.containsKey(id));
        if(scores.isEmpty||(!submit&&scores.entries.every((e)=>_loadedScores[e.key]==e.value)))return;
        if(submit){
          final actual=await ref.collection('marks').get(const GetOptions(source:Source.server));
          final verified={for(final mark in actual.docs)
            if(mark.data()['score'] is num)mark.id:(mark.data()['score'] as num).toDouble()};
          if(scores.keys.any((id)=>verified[id]!=_loadedScores[id])){
            throw StateError('Marks changed on the server. Reopen this register before submitting.');
          }
        }
      }
      int submittedCorrections=0,unsentCorrections=0;
      // Save only changed scores. A transaction checks the score the user
      // actually saw, so another teacher/admin's concurrent update cannot
      // be silently overwritten by a stale form.
      for(final entry in scores.entries){
        final before=_loadedScores[entry.key];
        if(before==entry.value)continue;
        final markRef=ref.collection('marks').doc(entry.key);
        if(widget.teacherRequests&&before!=null){
          if(!mounted)return;
          final accepted=await requestVerifiedScoreCorrection(context,path:markRef.path,proposed:entry.value);
          if(!mounted)return;
          if(accepted){
            submittedCorrections++;
            _controllers[entry.key]?.text=before.toString();
          }else{
            // A cancelled or failed request must not erase the proposed mark.
            unsentCorrections++;
          }
          continue;
        }
        await _db.runTransaction((tx)async{
          final paper=(await tx.get(ref)).data();
          final current=(await tx.get(markRef)).data()?['score'];
          if(paper==null||paper['active']!=true||(paper['resultStatus']??'draft')!='draft'){
            throw StateError('Results were submitted or the paper was archived. Reopen the marks page.');
          }
          if((current is num?current.toDouble():null)!=before){
            throw StateError('Marks changed for student '+entry.key+'. Reopen the paper to review the latest scores.');
          }
          tx.set(markRef,{
            'examId':widget.examId,'studentId':entry.key,'classId':_classId,
            'score':entry.value,'teacherUid':user.uid,'updatedAt':FieldValue.serverTimestamp(),
          },SetOptions(merge:true));
          if(_managed)tx.update(ref,{'markedStudentIds':FieldValue.arrayUnion([entry.key]),
            'lastMarkedStudentId':entry.key,'updatedAt':FieldValue.serverTimestamp()});
        });
        _loadedScores[entry.key]=entry.value;
      }
      if(submittedCorrections>0||unsentCorrections>0){
        if(mounted)setState(()=>_error='$submittedCorrections correction request(s) submitted; $unsentCorrections not submitted. Review Change requests before submitting results. Unsent proposals remain in the fields.');
        return;
      }
      var parentSyncPending=false;
      if (submit) {
        await ref.update({'resultStatus': 'submitted', 'submittedBy': user.uid,
          'submittedAt': FieldValue.serverTimestamp(), 'updatedAt': FieldValue.serverTimestamp()});
        try{await ParentPortalRepository.syncPaper(_db,widget.examId);}catch(_){parentSyncPending=true;}
      }
      if (mounted) {
        if (submit) setState(() => _locked = true);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          submit ? (parentSyncPending?'Results submitted. Owner: sync parent records.':'Results submitted for review. Marks are locked.') : 'Examination marks saved.')));
      }
    } catch (error) {
      if (mounted) setState(() => _error = schoolErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildReadOnlyResults(List<_ExamStudent> roster) =>
    StreamBuilder<List<QueryDocumentSnapshot<Map<String,dynamic>>>>(
      stream:_readOnlyMarks,
      builder:(context,snapshot){
        if(snapshot.hasError)return _ExamMessage(
          message:schoolErrorMessage(snapshot.error!),icon:Icons.cloud_off_outlined);
        if(!snapshot.hasData)return const _ExamMessage(
          message:'Verifying recorded marks…',icon:Icons.hourglass_top_rounded);
        final scores=<String,num>{
          for(final doc in snapshot.data!)
            if(doc.data()['score'] is num)doc.id:doc.data()['score'] as num,
        };
        return Column(children:[
          Padding(
            padding:const EdgeInsets.fromLTRB(16,12,16,5),
            child:Align(alignment:Alignment.centerLeft,child:Text(
              'Recorded marks out of $_maxMarks',
              style:const TextStyle(fontSize:12,fontWeight:FontWeight.w700)))),
          Expanded(child:ListView.builder(
            padding:const EdgeInsets.all(14),
            itemCount:roster.length,
            itemBuilder:(context,index){
              final student=roster[index];
              final score=scores[student.id];
              return Card(
                margin:const EdgeInsets.only(bottom:7),
                child:ListTile(
                  leading:widget.member!=null?const CircleAvatar(child:Icon(Icons.person_outline)):StudentAvatar(studentId:student.id,name:student.name,tenant:widget.tenant),
                  title:Text(studentListName(student.name,student.guardianName),
                    maxLines:2,overflow:TextOverflow.ellipsis,
                    style:const TextStyle(fontSize:12,fontWeight:FontWeight.w700)),
                  subtitle:Text(student.id+' · '+studentClassLabel(_classId),
                    style:const TextStyle(fontSize:10)),
                  trailing:Text(score==null?'Not recorded':score.toString(),
                    style:const TextStyle(fontSize:12,fontWeight:FontWeight.w700)),
                ),
              );
            },
          )),
        ]);
      },
    );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(
      (widget.exam['title'] as String?) ?? 'Examination marks',
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),actions:[
        if(widget.teacherRequests)IconButton(tooltip:'Change requests',icon:const Icon(Icons.fact_check_outlined),
          onPressed:_saving?null:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const ChangeRequestsPage(role:'teacher')))),
      ]),
    body: FutureBuilder<List<_ExamStudent>>(
      future: _rosterFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _ExamMessage(
          message: schoolErrorMessage(snapshot.error!),
          icon: Icons.cloud_off_outlined);
        if (!snapshot.hasData) return const _ExamMessage(
          message: 'Loading student roll…',
          icon: Icons.hourglass_top_rounded);
        final roster = snapshot.data!;
        if (roster.isEmpty) return const _ExamMessage(
          message: 'No active students are available in this class roster. Ask the owner to open Examinations and sync the student list.',
          icon: Icons.groups_outlined);
        if(widget.member!=null&&FirebaseAuth.instance.currentUser?.uid!=widget.member!.accountUid)return const _ExamMessage(message:'School session changed.',icon:Icons.lock_outline);
        if(widget.readOnly&&widget.member==null)return _buildReadOnlyResults(roster);
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 5),
            child: Align(alignment: Alignment.centerLeft,
              child: Text(_locked ? 'Recorded marks out of $_maxMarks' : 'Enter marks out of $_maxMarks',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
          ),
          if(_queuedScores.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(horizontal:16,vertical:4),
            child:Column(children:[
              Text(_blockedScores>0?'$_blockedScores mark(s) need school review. Other queued marks are not yet confirmed.':
                '${_queuedScores.length} mark(s) saved locally. Reopen after synchronization to submit results.'),
              TextButton.icon(onPressed:_saving?null:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const SchoolUploadQueuePage())),icon:const Icon(Icons.cloud_sync_outlined),label:const Text('Review offline uploads')),
            ])),
          if(_closedTerm)const Padding(padding:EdgeInsets.symmetric(horizontal:16,vertical:4),child:Text('Declared results · closed term. Marks are final.',style:TextStyle(fontSize:12)))
          else if(widget.member!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:16,vertical:4),child:Text((_exam['schoolClosure']??'').toString().isNotEmpty?'School closure: '+_exam['schoolClosure'].toString()+'. Await a new paper date.':'Saved marks are locked. Contact the school owner for corrections.',style:const TextStyle(fontSize:11)))
          else if(widget.teacherRequests)const Padding(padding:EdgeInsets.symmetric(horizontal:16,vertical:4),child:Text('Use Request correction beside a saved mark, even for submitted results. New marks can be saved normally. Corrections require an online connection and school approval.',style:TextStyle(fontSize:11))),
          Expanded(child: ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: roster.length,
            itemBuilder: (context, index) {
              final student = roster[index];
              return Card(
                margin: const EdgeInsets.only(bottom: 7),
                child: ListTile(
                  leading: widget.member!=null?const CircleAvatar(child:Icon(Icons.person_outline)):StudentAvatar(studentId:student.id,name:student.name,tenant:widget.tenant),
                  title: Text(studentListName(student.name,student.guardianName),maxLines:2,overflow:TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  onLongPress:widget.teacherRequests&&!_closedTerm&&(_loadedScores.containsKey(student.id)||_queuedScores.containsKey(student.id))&&!_saving?()=>_requestScore(student.id):null,
                  subtitle: Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
                    Text(student.id+' · '+studentClassLabel(_classId),style:const TextStyle(fontSize:10)),
                    if(widget.teacherRequests&&!_closedTerm&&(_loadedScores.containsKey(student.id)||_queuedScores.containsKey(student.id)))
                      TextButton.icon(onPressed:_saving?null:()=>_requestScore(student.id),
                        style:TextButton.styleFrom(padding:EdgeInsets.zero,visualDensity:VisualDensity.compact),
                        icon:const Icon(Icons.edit_note,size:18),label:const Text('Request correction',style:TextStyle(fontSize:11))),
                  ]),
                  trailing: SizedBox(
                    width: 88,
                    child: TextField(
                      controller: _controllers[roster[index].id],
                      enabled: !_saving && !_locked && !_queuedScores.containsKey(student.id)&&(widget.member==null||!_loadedScores.containsKey(student.id)),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(labelText: 'Marks', isDense: true),
                    ),
                  ),
                ),
              );
            },
          )),
          if (_error != null) Padding(
            padding: const EdgeInsets.all(10),
            child: Text(_error!, style: TextStyle(
              color: Theme.of(context).colorScheme.error, fontSize: 12))),
          if (!_locked) SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 5, 14, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                OutlinedButton.icon(onPressed: _saving ? null : () => _save(roster),
                  icon: const Icon(Icons.save_outlined), label: const Text('Save draft marks')),
                const SizedBox(height: 8),
                FilledButton(onPressed: _saving ? null : () => _save(roster, submit: true),
                  child: Text(_saving ? 'Saving…' : 'Submit subject results')),
              ]),
            ),
          ),
        ]);
      },
    ),
  );
}

class _ExamMessage extends StatelessWidget {
  const _ExamMessage({required this.message, required this.icon});
  final String message;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 38, color: Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12)),
      ]),
    ),
  );
}

class _ExamStudent {
  const _ExamStudent(this.id,this.name,this.rollNo,this.guardianName);
  final String id,name,rollNo,guardianName;
}
