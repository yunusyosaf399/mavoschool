import 'dart:async';
import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_admin_client.dart';
import '../data/tenant_teacher_classwork.dart';
import '../data/tenant_offline_classwork.dart';
import '../data/tenant_teacher_attendance.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/school_repository.dart';
import '../data/school_errors.dart';
import '../data/grade_policy.dart';
import '../data/attendance_repository.dart';
import '../data/offline_attendance.dart';
import 'student_avatar.dart';
import 'school_data_admin_page.dart';
import 'school_upload_queue_page.dart';
import 'homework_submissions_page.dart';

class ClassworkScoresPage extends StatefulWidget{
  const ClassworkScoresPage({super.key,required this.workId,required this.work,required this.role,this.tenant,this.member,this.offline});
  final TenantOfflineClasswork? offline;
  final TenantTeacherClasswork? member;
  final SchoolTenantScope? tenant;
  final String workId,role;final Map<String,dynamic> work;
  @override State<ClassworkScoresPage> createState()=>_ClassworkScoresPageState();
}
class _ClassworkScoresPageState extends State<ClassworkScoresPage> with WidgetsBindingObserver {
  final _db=FirebaseFirestore.instance;
  final _maximum=TextEditingController(text:'100');
  final _fields=<String,TextEditingController>{};
  final _saved=<String,Map<String,dynamic>>{};
  final _queued=<String,Map<String,dynamic>>{};
  int _blocked=0;
  late final TenantOfflineClasswork? _tenantOffline=widget.offline??(widget.member!=null&&widget.role=='teacher'&&TenantOfflineClasswork.enabled&&OfflineAttendance.supported?TenantOfflineClasswork(member:widget.member!):null);
  bool _downloaded=false,_syncing=false,_syncBlocked=false,_ready=false,_archived=false;
  String? _version;
  Map<String,dynamic>? _verifiedWork;
  Map<String,dynamic> get _work=>_verifiedWork??widget.work;
  Timer? _timer;
  bool get _hasUnsaved=>_fields.entries.any((e){
    final known=(_queued[e.key]??_saved[e.key])?['score'];
    final text=e.value.text.trim();
    return text.isEmpty?known!=null:double.tryParse(text)==null||double.tryParse(text)!=known;
  });
  bool get _memberEditingBlocked=>_tenantOffline!=null&&(!_ready||_archived||_queued.isNotEmpty);
  void _refresh(){
    if(_saving||_syncing||_loading||(_tenantOffline!=null&&_hasUnsaved))return;
    setState(()=>_loading=true);
    unawaited(_load());
  }
  Future<void> _sync({bool manual=false})async{
    final service=_tenantOffline;
    if(service==null||!mounted||_saving||_syncing||_loading||_hasUnsaved||(_syncBlocked&&!manual)||(!manual&&_queued.isEmpty))return;
    setState((){_syncing=true;_error=null;});
    try{
      final count=await service.syncPending(workId:widget.workId);
      if(!mounted)return;
      setState((){_syncBlocked=false;_loading=true;});
      await _load();
      if(mounted&&_ready)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$count queued mark(s) confirmed.')));
    }catch(error){
      if(mounted)setState((){_syncBlocked=!TenantTeacherAttendance.connectivityFailure(error);_error='Unsent marks retained. ${schoolErrorMessage(error)}';});
    }finally{if(mounted)setState(()=>_syncing=false);}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.resumed)unawaited(_sync());
  }
  bool get _offlineTeacher=>widget.member==null&&widget.tenant==null&&widget.role=='teacher'&&OfflineAttendance.supported;
  List<StudentRecord> _roster=[];
  bool _loading=true,_saving=false,_configured=false;
  String? _error;
  String get _classId=>gradeText(_work['classId']);
  CollectionReference<Map<String,dynamic>> _collection(String name){if(widget.member!=null)throw StateError('Member reads require the verified service.');return widget.tenant?.collection(name)??_db.collection(name);}
  CollectionReference<Map<String,dynamic>> get _scores=>_collection('classwork').doc(widget.workId).collection('grade_scores');
  @override void initState(){
    super.initState();
    unawaited(_load());
    if(_tenantOffline!=null){
      WidgetsBinding.instance.addObserver(this);
      _timer=Timer.periodic(const Duration(seconds:30),(_)=>unawaited(_sync()));
    }
  }
  Future<void> _load()async{
    try{
      const server=GetOptions(source:Source.server);
      final account=FirebaseAuth.instance.currentUser?.uid;
      if(account==null||widget.tenant!=null&&account!=widget.tenant!.uid)throw StateError('Sign in again.');
      final List<StudentRecord> roster;
      final Map<String,dynamic> register;
      final jobs=<Map<String,dynamic>>[];
      Map<String,Map<String,dynamic>> tenantPending={};
      if(widget.member!=null){
        final service=_tenantOffline;
        final loaded=service==null?null:await service.registerForDisplay(widget.workId);
        final data=loaded?.register??await widget.member!.request('classworkTeacherRegister',{'workId':widget.workId});
        if(!mounted)return;
        final work=Map<String,dynamic>.from(data['work'] as Map);
        _verifiedWork=work;
        _version=work['offlineVersion'] as String?;
        _archived=work['active']!=true;
        _downloaded=loaded?.offline??false;
        tenantPending=loaded?.pending??{};
        roster=(data['roster'] as List).map((s)=>StudentRecord(id:s['id'] as String,admissionNo:s['admissionNo'] as String,fullName:s['fullName'] as String,classId:_classId,guardianName:s['guardianName'] as String,guardianPhone:'',gender:'',rollNo:s['rollNo'] as String,active:true)).toList();
        register=data;
      }else if(_offlineTeacher){
        roster=await AttendanceRepository().loadSafeRoster(_classId,preferLocal:true);
        register=await OfflineAttendance.academicRegister('classwork',widget.workId,accountUid:account);
        jobs.addAll(await OfflineAttendance.academicPending('classwork',widget.workId));
      }else{
        final rows=await (widget.tenant==null?_db.collection('class_rosters').doc(_classId).collection('students'):_collection('students').where('classId',isEqualTo:_classId)).where('active',isEqualTo:true).limit(1001).get(server);
        final scores=await _scores.limit(1001).get(server);
        final config=await _collection('classwork').doc(widget.workId).collection('grade_settings').doc('current').get(server);
        if(rows.docs.length>1000||scores.docs.length>1000)throw StateError('Roster exceeds safe class limit.');
        roster=rows.docs.map(StudentRecord.fromSnapshot).where((s)=>widget.tenant==null||s.status=='admitted').toList();
        register={'scores':{for(final d in scores.docs)d.id:d.data()},
          'configured':config.exists,'maximum':config.data()?['maximum']};
      }
      if(!mounted)return;
      if(FirebaseAuth.instance.currentUser?.uid!=account)throw StateError('School account changed.');
      final old=_fields.values.toList();
      _fields.clear();_saved.clear();_queued.clear();_blocked=0;
      WidgetsBinding.instance.addPostFrameCallback((_){for(final c in old){c.dispose();}});
      _queued.addAll(tenantPending);
      for(final e in (register['scores'] as Map).entries){
        _saved[e.key as String]=Map<String,dynamic>.from(e.value as Map);
      }
      for(final job in jobs){
        for(final e in (job['marks'] as Map).entries){
          _queued[e.key as String]={'score':e.value,'maximum':job['maximum']};
          if(job['state']=='blocked')_blocked++;
        }
      }
      _roster=roster..sort((a,b)=>a.fullName.compareTo(b.fullName));
      for(final s in _roster)_fields[s.id]=TextEditingController(text:gradeText((_queued[s.id]??_saved[s.id])?['score']));
      _configured=register['configured']==true||_queued.isNotEmpty;
      final max=_queued.values.firstOrNull?['maximum']??register['maximum']??_saved.values.firstOrNull?['maximum'];
      if(max!=null){_maximum.text=gradeText(max);}else if(_tenantOffline!=null){_maximum.text='100';}
      setState((){_loading=false;_error=null;_ready=true;});
    }catch(e){if(mounted)setState((){
      _loading=false;_error=schoolErrorMessage(e);_ready=false;
      if(widget.member!=null){
        final old=_fields.values.toList();
        _fields.clear();_roster=[];_saved.clear();_queued.clear();
        WidgetsBinding.instance.addPostFrameCallback((_){for(final c in old){c.dispose();}});
      }
    });}
  }
  Future<void> _requestScore(String id)async{
    if(_saving||widget.member!=null||widget.role!='teacher')return;
    setState((){_saving=true;_error=null;});
    try{
      final accepted=await requestVerifiedScoreCorrection(context,path:_scores.doc(id).path,
        proposed:_queued[id]?['score']);
      if(accepted&&mounted)setState(()=>_error='Correction submitted. Track approval in Change requests.');
    }finally{if(mounted)setState(()=>_saving=false);}
  }
  Future<void> _save()async{
    if(_saving||_syncing||_loading||_memberEditingBlocked||widget.member!=null&&(!_ready||_archived))return;
    final max=double.tryParse(_maximum.text);
    if(max==null||!max.isFinite||max<=0||max>1000){setState(()=>_error='Enter a maximum between 0 and 1000.');return;}
    final pending=<String,double>{};
    for(final s in _roster){
      if(_saved.containsKey(s.id)||_queued.containsKey(s.id))continue;
      final raw=_fields[s.id]!.text.trim();if(raw.isEmpty)continue;
      final value=double.tryParse(raw);
      if(value==null||!GradeScore(value,max).valid){setState(()=>_error='Invalid marks for '+s.fullName);return;}
      pending[s.id]=value;
    }
    if(pending.isEmpty)return;
    setState((){_saving=true;_error=null;});
    var queuedNow=false;
    try{
      final uid=FirebaseAuth.instance.currentUser!.uid;
      final service=_tenantOffline;
      if(service!=null){
        final count=await service.queue(widget.workId,_version!,max,pending);
        if(!mounted)return;
        if(count>0){
          setState((){
            for(final e in pending.entries){_queued[e.key]={'score':e.value,'maximum':max};}
            _configured=true;_syncBlocked=false;
          });
          queuedNow=true;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('New marks saved on this device. Waiting for server confirmation.')));
        }
        return;
      }
      if(widget.member!=null){
        final entries=pending.entries.toList();
        for(var i=0;i<entries.length;i+=200){await widget.member!.request('classworkSaveScores',{'workId':widget.workId,'maximum':max,'scores':Map<String,double>.fromEntries(entries.skip(i).take(200))});}
        await _load();return;
      }
      if(widget.tenant!=null){
        if(uid!=widget.tenant!.uid||!SchoolTenantScope.classworkEnabled)throw StateError('School classwork access unavailable.');
        final entries=pending.entries.toList();
        for(var i=0;i<entries.length;i+=200){
          if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School session changed.');
          await SchoolAdminClient().request('classworkSaveScores',{'workId':widget.workId,'maximum':max,'scores':Map<String,double>.fromEntries(entries.skip(i).take(200))},widget.tenant!.schoolId);
        }
        await _load();return;
      }
      if(_offlineTeacher){
        await OfflineAttendance.enqueueAcademic('classwork',widget.workId,_classId,max,pending);
        if(!mounted)return;
        setState((){
          for(final e in pending.entries)_queued[e.key]={'score':e.value,'maximum':max};
          _configured=true;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text(
          'New marks saved on device. They will upload automatically when connected.')));
        return;
      }
      final config=_collection('classwork').doc(widget.workId).collection('grade_settings').doc('current');
      await _db.runTransaction((tx)async{final old=await tx.get(config);if(old.exists){if(old.data()?['maximum']!=max)throw StateError('Maximum marks changed. Refresh.');}else{tx.set(config,{'maximum':max,'recordedBy':uid,'recordedAt':FieldValue.serverTimestamp()});}});
      for(final e in pending.entries){
        final ref=_scores.doc(e.key);
        await _db.runTransaction((tx)async{
          final old=await tx.get(ref);
          if(old.exists)throw StateError('Marks were recorded elsewhere. Refresh.');
          tx.set(ref,{'studentId':e.key,'classId':_classId,'score':e.value,'maximum':max,'recordedBy':uid,'recordedAt':FieldValue.serverTimestamp()});
        });
      }
      await _load();
    }catch(e){if(mounted){
      if(_tenantOffline==null)await _load();
      if(mounted)setState(()=>_error=schoolErrorMessage(e));
    }}
    finally{if(mounted){setState(()=>_saving=false);if(queuedNow)unawaited(_sync());}}
  }
  @override void dispose(){_timer?.cancel();WidgetsBinding.instance.removeObserver(this);_maximum.dispose();for(final c in _fields.values)c.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Activity marks'),actions:[
      if(['homework','assignment'].contains(_work['kind']))IconButton(tooltip:'Homework submissions',icon:const Icon(Icons.assignment_turned_in_outlined),
        onPressed:_saving||_syncing||_downloaded?null:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>TeacherHomeworkSubmissionsPage(workId:widget.workId,work:widget.work,tenant:widget.tenant,member:widget.member)))),
      if(widget.member==null&&widget.role=='teacher')IconButton(tooltip:'Change requests',icon:const Icon(Icons.fact_check_outlined),onPressed:_saving?null:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const ChangeRequestsPage(role:'teacher')))),
      IconButton(onPressed:_saving||_syncing||_loading||(_tenantOffline!=null&&_hasUnsaved)?null:_refresh,icon:const Icon(Icons.refresh),tooltip:'Refresh')]),
    body:_loading?const Center(child:CircularProgressIndicator()):widget.member!=null&&!_ready?Center(child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,children:[
      Text(_error??'Register unavailable.',textAlign:TextAlign.center),
      TextButton(onPressed:_refresh,child:const Text('Retry')),
      if(_tenantOffline!=null)TextButton.icon(onPressed:_syncing?null:()=>unawaited(_sync(manual:true)),icon:const Icon(Icons.cloud_sync_outlined),label:const Text('Sync queued marks')),
    ]))):Column(children:[
      Expanded(child:ListView(padding:const EdgeInsets.all(14),children:[
        Text(gradeText(_work['title']),style:Theme.of(context).textTheme.titleLarge),
        Text(gradeText(_work['className'])+' · '+gradeText(_work['subject'])),
        if(_downloaded)const Text('Downloaded register · offline. Submission review requires internet.'),
        if(_archived)const Text('Archived classwork · marks are locked.'),
        const Text('Enter actual obtained marks. Blank is not assessed; enter 0 for an earned zero. Saved marks are locked for teachers; request a correction instead.'),
        TextField(controller:_maximum,enabled:!_saving&&!_syncing&&!_archived&&!_memberEditingBlocked&&!_configured&&_saved.isEmpty,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Maximum marks for this activity')),
        if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        if(_tenantOffline!=null&&_queued.isNotEmpty)...[
          Text(_syncing?'Synchronizing marks…':_syncBlocked?'Queued marks require school review. Unsent marks are retained.':'${_queued.length} mark(s) saved locally, awaiting confirmation.'),
          TextButton.icon(onPressed:_saving||_syncing?null:()=>unawaited(_sync(manual:true)),icon:const Icon(Icons.cloud_sync_outlined),label:const Text('Sync marks')),
        ]else if(_queued.isNotEmpty)...[
          Text(_blocked>0?'$_blocked mark(s) need school review. Refresh to check upload status.':'${_queued.length} mark(s) saved locally, awaiting confirmation. Refresh to check status.'),
          TextButton.icon(onPressed:_saving?null:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const SchoolUploadQueuePage())),icon:const Icon(Icons.cloud_sync_outlined),label:const Text('Review offline uploads')),
        ],
        for(final s in _roster)ListTile(dense:true,leading:widget.member!=null?const CircleAvatar(child:Icon(Icons.person_outline)):StudentAvatar(studentId:s.id,name:s.fullName,photoPath:s.photoPath,tenant:widget.tenant),title:Text(s.listName),subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
          Text(s.id+' · '+s.rollNo),
          if(widget.member==null&&widget.role=='teacher'&&(_saved.containsKey(s.id)||_queued.containsKey(s.id)))
            TextButton.icon(onPressed:_saving?null:()=>_requestScore(s.id),icon:const Icon(Icons.edit_note,size:18),
              label:const Text('Request correction',style:TextStyle(fontSize:11)),style:TextButton.styleFrom(padding:EdgeInsets.zero,visualDensity:VisualDensity.compact)),
        ]),trailing:SizedBox(width:88,child:Row(children:[
          Expanded(child:TextField(controller:_fields[s.id],enabled:!_saving&&!_syncing&&!_archived&&!_memberEditingBlocked&&!_saved.containsKey(s.id)&&!_queued.containsKey(s.id),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(isDense:true,labelText:'Marks'))),
        ]))),
      ])),
      SafeArea(top:false,child:Padding(padding:const EdgeInsets.all(12),child:FilledButton.icon(onPressed:_saving||_syncing||_archived||_memberEditingBlocked||_roster.isEmpty?null:_save,icon:const Icon(Icons.save_outlined),label:Text(_saving?'Saving…':'Save new marks')))),
    ]));
}
