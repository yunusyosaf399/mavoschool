import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_data_admin_page.dart';
import 'package:flutter/material.dart';

import '../data/offline_attendance.dart';
import '../data/offline_upload_diagnostics.dart';

String schoolCacheSize(int bytes){
  if(bytes<1024)return '$bytes B';
  if(bytes<1048576)return '${(bytes/1024).toStringAsFixed(1)} KB';
  return '${(bytes/1048576).toStringAsFixed(2)} MB';
}
String? _account(){
  try{return FirebaseAuth.instance.currentUser?.uid;}catch(_){return null;}
}
Future<OfflineUploadReport> _readReport(String uid)async{
  if(_account()!=uid)throw StateError('Account changed.');
  final jobs=await OfflineAttendance.uploadDiagnostics();
  final usage=await OfflineAttendance.storageUsage();
  if(_account()!=uid)throw StateError('Account changed.');
  return OfflineUploadReport(jobs,usage);
}

/// A measured Android-only storage summary. It never schedules uploads.
class SchoolUploadStorageTile extends StatefulWidget {
  const SchoolUploadStorageTile({super.key});
  @override State<SchoolUploadStorageTile> createState()=>_SchoolUploadStorageTileState();
}
class _SchoolUploadStorageTileState extends State<SchoolUploadStorageTile>{
  late final _uid=_account();
  late Future<OfflineUploadReport> _report=_readReport(_uid!);
  @override Widget build(BuildContext context){
    if(!OfflineAttendance.supported||_uid==null||_account()!=_uid)return const SizedBox.shrink();
    return FutureBuilder<OfflineUploadReport>(future:_report,builder:(context,snapshot){
      final report=snapshot.data;
      return ListTile(leading:const Icon(Icons.cloud_upload_outlined),
        title:const Text('Teacher offline storage & uploads'),
        subtitle:Text(snapshot.hasError?'Unable to read local storage. Open diagnostics to retry.':
          report==null?'Reading encrypted files…':
          'Teacher cache: ${schoolCacheSize(report.teacherCacheBytes)} · Queue: ${schoolCacheSize(report.outboxBytes)}\n'
          '${report.pendingEntries} queued · ${report.blockedEntries} need review${report.unreadableJobs>0?' · ${report.unreadableJobs} unreadable job(s)':''}'),
        trailing:const Icon(Icons.chevron_right),onTap:()async{
          await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolUploadQueuePage()));
          if(mounted&&_account()==_uid)setState(()=>_report=_readReport(_uid));
        });
    });
  }
}

class SchoolUploadQueuePage extends StatefulWidget {
  const SchoolUploadQueuePage({super.key});
  @override State<SchoolUploadQueuePage> createState()=>_SchoolUploadQueuePageState();
}
class _SchoolUploadQueuePageState extends State<SchoolUploadQueuePage>{
  late final String? _uid;
  OfflineUploadReport? _report;
  Timer? _timer;
  StreamSubscription<User?>? _auth;
  bool _loading=false,_acting=false;
  String? _error;
  String _filter='all';
  bool get _sameAccount=>_uid!=null&&_account()==_uid;
  @override void initState(){
    super.initState();
    _uid=_account();
    _refresh();
    if(_uid!=null){
      _auth=FirebaseAuth.instance.authStateChanges().listen((user){
        if(mounted&&user?.uid!=_uid)setState((){_report=null;_error='School account changed.';});
      });
      _timer=Timer.periodic(const Duration(seconds:8),(_){
        if(mounted&&ModalRoute.of(context)?.isCurrent==true&&!_acting)_refresh();
      });
    }
  }
  @override void dispose(){_timer?.cancel();_auth?.cancel();super.dispose();}
  Future<void> _refresh()async{
    if(!mounted||!_sameAccount||_loading||!OfflineAttendance.supported)return;
    setState((){_loading=true;});
    try{
      final report=await _readReport(_uid!);
      if(mounted&&_sameAccount)setState((){_report=report;_error=null;});
    }catch(_){
      if(mounted)setState((){_report=null;_error='Unable to inspect encrypted uploads. Keep the existing app data.';});
    }finally{
      if(mounted)setState(()=>_loading=false);
    }
  }
  Future<void> _resume()async{
    if(!_sameAccount||_acting)return;
    setState(()=>_acting=true);
    try{
      await OfflineAttendance.resume();
      if(mounted&&_sameAccount)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('Pending jobs have been scheduled. Uploads require server authorization and connectivity.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not schedule pending jobs. Records were retained.')));
    }finally{if(mounted){setState(()=>_acting=false);await _refresh();}}
  }
  Future<void> _retry(OfflineUploadJob job)async{
    if(!_sameAccount||_acting||!job.retryable)return;
    final confirm=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      title:const Text('Retry rejected upload?'),
      content:const Text('Use this after the school corrects server permissions. The same saved entries will be checked again. Existing conflicting marks will not be overwritten.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Retry')),
      ]));
    if(confirm!=true||!mounted||!_sameAccount)return;
    setState(()=>_acting=true);
    try{
      final count=await OfflineAttendance.retryUpload(job.id);
      if(mounted&&_sameAccount)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(
        count==0?'The job is no longer eligible for retry.':'$count entries scheduled for retry. Server confirmation is still required.')));
    }catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not schedule this job. Refresh to check the retained records.')));
    }finally{if(mounted){setState(()=>_acting=false);await _refresh();}}
  }
  Future<void> _recheck(OfflineUploadJob job)async{
    if(!_sameAccount||_acting||!job.attendanceConflict)return;
    setState(()=>_acting=true);
    try{
      final count=await OfflineAttendance.recheckAttendanceConflict(job.id);
      if(mounted&&_sameAccount)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(
        count==0?'This conflict is no longer available.':'Rechecking $count entries. Different server marks will remain protected.')));
    }catch(_){
      if(mounted&&_sameAccount)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not recheck. Local entries were retained.')));
    }finally{if(mounted){setState(()=>_acting=false);await _refresh();}}
  }
  Future<void> _reviewConflict(OfflineUploadJob job)async{
    if(!_sameAccount||_acting||!job.attendanceConflict)return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>_AttendanceConflictPage(job:job,uid:_uid!)));
    if(mounted&&_sameAccount)await _refresh();
  }
  Future<void> _details(OfflineUploadJob job)async{
    if(job.attendanceConflict){await _reviewConflict(job);return;}
    if(!_sameAccount)return;
    if(job.scoreConflict){
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>_ScoreConflictPage(job:job,uid:_uid!)));
      if(mounted&&_sameAccount)await _refresh();
      return;
    }
    final entries=job.entries.entries.toList()..sort((a,b)=>a.key.compareTo(b.key));
    await showDialog<void>(context:context,builder:(dialog)=>AlertDialog(
      title:Text(job.label),
      content:SizedBox(width:460,height:400,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(job.classId.isNotEmpty)Text('Class: ${job.classId}'),
        if(job.date.isNotEmpty)Text('Date: ${job.date}'),
        if(job.assessmentId.isNotEmpty)Text('Assessment: ${job.assessmentId}'),
        if(job.reason.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text(job.reason)),
        const Text('Saved proposed values only. These are not verified server values. Review conflicting records with the school.'),
        const Divider(),
        Expanded(child:entries.isEmpty?const Center(child:Text('No readable entries in this job.')):
          ListView.builder(itemCount:entries.length,itemBuilder:(context,index){
            final e=entries[index];
            return ListTile(dense:true,title:Text(e.key),
              subtitle:Text(job.maximum==null?'Saved: ${e.value}':'Saved: ${e.value} / ${job.maximum}'));
          })),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:const Text('Close'))]));
    if(mounted)await _refresh();
  }
  @override Widget build(BuildContext context){
    final report=_sameAccount?_report:null;
    final jobs=(report?.jobs??const <OfflineUploadJob>[]).where((job)=>
      _filter=='all'||(_filter=='review'&&!job.pending)||(_filter=='pending'&&job.pending)).toList()
      ..sort((a,b)=>(b.createdAt?.millisecondsSinceEpoch??0).compareTo(a.createdAt?.millisecondsSinceEpoch??0));
    return Scaffold(appBar:AppBar(title:const Text('Offline upload queue'),actions:[
      IconButton(tooltip:'Refresh upload diagnostics',onPressed:_loading||_acting?null:_refresh,icon:const Icon(Icons.refresh)),
    ]),body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:840),
      child:ListView(padding:const EdgeInsets.all(14),children:[
        if(!_sameAccount||!OfflineAttendance.supported)
          const Text('The current account has no accessible Android offline queue.')
        else...[
          if(_loading||_acting)const LinearProgressIndicator(),
          if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
          if(report!=null)...[
            Card(child:Column(children:[
              ListTile(leading:const Icon(Icons.cloud_upload_outlined),title:Text('${report.pendingEntries} entries queued'),
                subtitle:const Text('Waiting for connectivity or being processed.')),
              ListTile(leading:const Icon(Icons.warning_amber_outlined),title:Text('${report.blockedEntries} entries need review'),
                subtitle:Text('${report.retryableJobs} rejected job(s) eligible for manual retry.')),
              if(report.unreadableJobs>0)ListTile(leading:const Icon(Icons.error_outline),
                title:Text('${report.unreadableJobs} unreadable or unknown job(s)'),subtitle:const Text('Retained on this device. Contact support.')),
              ListTile(leading:const Icon(Icons.storage_outlined),title:const Text('Encrypted local files'),
                subtitle:Text('Teacher cache: ${schoolCacheSize(report.teacherCacheBytes)} · Outbox: ${schoolCacheSize(report.outboxBytes)}')),
              Padding(padding:const EdgeInsets.all(12),child:FilledButton.tonalIcon(
                onPressed:_acting||report.pendingEntries==0?null:_resume,
                icon:const Icon(Icons.sync),label:const Text('Resume pending uploads'))),
            ])),
            const SizedBox(height:8),
            DropdownButtonFormField<String>(initialValue:_filter,isExpanded:true,
              decoration:const InputDecoration(labelText:'Show',border:OutlineInputBorder()),
              items:const [DropdownMenuItem(value:'all',child:Text('All jobs')),
                DropdownMenuItem(value:'pending',child:Text('Queued')),
                DropdownMenuItem(value:'review',child:Text('Needs review'))],
              onChanged:(v)=>setState(()=>_filter=v??'all')),
            const SizedBox(height:8),
            if(jobs.isEmpty)const ListTile(title:Text('No matching queued jobs')),
            for(final job in jobs)Card(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              ListTile(leading:Icon(job.pending?Icons.schedule:Icons.warning_amber_outlined),
                title:Text('${job.label} · ${job.entries.length} entries'),
                subtitle:Text([job.pending?'Queued':job.blocked?'Needs review':'Unreadable / unknown',
                  if(job.classId.isNotEmpty)job.classId,if(job.date.isNotEmpty)job.date,
                  if(job.assessmentId.isNotEmpty)job.assessmentId,if(job.reason.isNotEmpty)job.reason].join(' · ')),
                onTap:()=>_details(job),trailing:const Icon(Icons.chevron_right)),
              if(job.attendanceConflict)Padding(padding:const EdgeInsets.fromLTRB(12,0,12,10),child:Wrap(spacing:8,runSpacing:4,children:[
                FilledButton.tonalIcon(onPressed:_acting?null:()=>_reviewConflict(job),icon:const Icon(Icons.rule),label:const Text('Review conflict')),
                OutlinedButton.icon(onPressed:_acting?null:()=>_recheck(job),icon:const Icon(Icons.sync),label:const Text('Recheck safely')),
              ])),
              if(job.scoreConflict)Padding(padding:const EdgeInsets.fromLTRB(12,0,12,10),child:
                FilledButton.tonalIcon(onPressed:_acting?null:()=>_details(job),icon:const Icon(Icons.rule),label:const Text('Review marks conflict'))),
              if(job.retryable)Padding(padding:const EdgeInsets.fromLTRB(12,0,12,10),child:OutlinedButton.icon(
                onPressed:_acting?null:()=>_retry(job),icon:const Icon(Icons.refresh),label:const Text('Retry this upload'))),
            ])),
            const Padding(padding:EdgeInsets.all(8),child:Text('Counts describe remaining local entries, not distinct students. Only an explicit, verified keep-server choice removes a conflicting local attendance or score entry. The school’s correction workflow remains required for changes to confirmed records.')),
          ],
        ],
      ]),
    ))));
  }
}


/// One blocked attendance job. Always fetch current server data, never cached
/// marks, before enabling an explicit resolution.
class _AttendanceConflictPage extends StatefulWidget {
  const _AttendanceConflictPage({required this.job,required this.uid});
  final OfflineUploadJob job;
  final String uid;
  @override State<_AttendanceConflictPage> createState()=>_AttendanceConflictPageState();
}
class _AttendanceConflictPageState extends State<_AttendanceConflictPage>{
  late final _entries=Map<String,dynamic>.of(widget.job.entries);
  final _server=<String,String?>{};
  bool _loading=false,_acting=false;
  String? _error;
  bool get _same=>_account()==widget.uid;
  String _path(String id)=>'attendance_days/${widget.job.classId}_${widget.job.date.replaceAll('-','')}/marks/$id';
  @override void initState(){super.initState();_load();}
  Future<void> _load()async{
    if(!_same||_loading||_acting)return;
    setState((){_loading=true;_error=null;_server.clear();});
    try{
      final rows=<String,String?>{};
      for(final id in _entries.keys){
        if(!_same)return;
        final row=await FirebaseFirestore.instance.doc(_path(id)).get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:15));
        final data=row.data();
        final status=data?['status'];
        rows[id]=data!=null&&data['classId']==widget.job.classId&&data['date']==widget.job.date&&data['studentId']==id&&
          const ['present','absent','late','leave','unmarked'].contains(status)?status as String:null;
      }
      if(mounted&&_same)setState(()=>_server.addAll(rows));
    }catch(_){
      if(mounted)setState(()=>_error='Cannot verify current server attendance. Connect to the internet and refresh.');
    }finally{if(mounted)setState(()=>_loading=false);}
  }
  Future<void> _keep(String id,String local,String server)async{
    if(!_same||_acting||_loading)return;
    final confirmed=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      title:const Text('Keep confirmed server attendance?'),
      content:Text('Server: $server. Offline proposal: $local. This removes only this local proposal. No school record is changed.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Keep server value'))]));
    if(confirmed!=true||!mounted||!_same)return;
    setState(()=>_acting=true);
    try{
      final ok=await OfflineAttendance.keepServerAttendance(widget.job.id,id,local,server);
      if(!mounted||!_same)return;
      if(ok){setState((){_entries.remove(id);_server.remove(id);});}
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(ok?'Local conflict resolved; server attendance retained.':'The record changed. Refresh and review again.')));
    }catch(_){
      if(mounted&&_same)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Unable to verify or resolve; the local proposal was retained.')));
    }finally{if(mounted)setState(()=>_acting=false);}
  }
  Future<void> _correct(String id,String local,String server)async{
    if(!_same||_acting||_loading)return;
    setState(()=>_acting=true);
    try{
      final submitted=await requestSchoolCorrection(context,path:_path(id),data:{'status':server},proposed:local);
      if(submitted&&mounted&&_same)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('Proposal retained until approval. Recheck the conflict after the school approves.')));
    }finally{if(mounted)setState(()=>_acting=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Review attendance conflicts'),actions:[
      IconButton(tooltip:'Verify server attendance',onPressed:_loading||_acting?null:_load,icon:const Icon(Icons.refresh)),
    ]),
    body:!_same?const Center(child:Text('School account changed.')):ListView(padding:const EdgeInsets.all(14),children:[
      Text('${widget.job.classId} · ${widget.job.date}',style:Theme.of(context).textTheme.titleMedium),
      const SizedBox(height:8),
      const Text('A different value was already saved at the school. Keep the confirmed server value, or request a correction for approval. Offline uploads never overwrite existing different marks.'),
      if(_loading||_acting)const LinearProgressIndicator(),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_entries.isEmpty)const ListTile(leading:Icon(Icons.check_circle_outline),title:Text('All conflicts in this job resolved')),
      for(final entry in _entries.entries)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(entry.key,style:Theme.of(context).textTheme.titleSmall),
        const SizedBox(height:4),
        Text('Offline proposal: ${entry.value}'),
        Text('Current server: ${_server[entry.key]??'Not verified / missing'}'),
        if(_server[entry.key]!=null&&entry.value is String)Wrap(spacing:8,children:[
          OutlinedButton(onPressed:_loading||_acting?null:()=>_keep(entry.key,entry.value as String,_server[entry.key]!),child:const Text('Keep server')),
          if(_server[entry.key]!=entry.value)FilledButton.tonal(onPressed:_loading||_acting?null:()=>_correct(entry.key,entry.value as String,_server[entry.key]!),child:const Text('Request correction')),
        ]),
      ]))),
    ]),
  );
}


class _ScoreConflictPage extends StatefulWidget {
  const _ScoreConflictPage({required this.job,required this.uid});
  final OfflineUploadJob job;
  final String uid;
  @override State<_ScoreConflictPage> createState()=>_ScoreConflictPageState();
}
class _ScoreConflictPageState extends State<_ScoreConflictPage>{
  late final _entries=Map<String,dynamic>.of(widget.job.entries);
  final _server=<String,num>{};
  bool _busy=false;
  String? _error;
  bool get _same=>_account()==widget.uid;
  String _path(String id)=>widget.job.kind=='exam'
    ?'examinations/${widget.job.assessmentId}/marks/$id'
    :'classwork/${widget.job.assessmentId}/grade_scores/$id';
  @override void initState(){super.initState();_load();}
  Future<void> _load()async{
    if(!_same||_busy)return;
    setState((){_busy=true;_error=null;_server.clear();});
    try{
      final rows=<String,num>{};
      for(final id in _entries.keys){
        if(!_same)return;
        final row=await FirebaseFirestore.instance.doc(_path(id)).get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:15));
        final data=row.data(),score=row.data()?['score'];
        if(data!=null&&data['studentId']==id&&data['classId']==widget.job.classId&&score is num&&score.isFinite)rows[id]=score;
      }
      if(mounted&&_same)setState(()=>_server.addAll(rows));
    }catch(_){if(mounted)setState(()=>_error='Cannot verify server marks. Connect and refresh; local proposals are retained.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _keep(String id,num local,num server)async{
    if(!_same||_busy)return;
    final ok=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      title:const Text('Keep verified server mark?'),
      content:Text('Offline: $local. Server: $server. This removes only the local proposal; it does not edit the database.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Keep server'))]));
    if(ok!=true||!mounted||!_same)return;
    setState(()=>_busy=true);
    try{
      final accepted=await OfflineAttendance.keepServerScore(widget.job.id,id,local,server);
      if(!mounted||!_same)return;
      if(accepted){setState((){_entries.remove(id);_server.remove(id);});}
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(accepted?'Local conflict resolved.':'Server mark or job changed. Refresh and review again.')));
    }catch(_){if(mounted&&_same)setState(()=>_error='Cannot resolve this entry. The local proposal was retained.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _correct(String id,num local)async{
    if(!_same||_busy)return;
    setState(()=>_busy=true);
    try{
      final accepted=await requestVerifiedScoreCorrection(context,path:_path(id),proposed:local);
      if(accepted&&mounted&&_same)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Request submitted. After approval, refresh and keep the verified server mark to clear this local conflict.')));
    }finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Review marks conflicts'),actions:[
    IconButton(onPressed:_busy?null:_load,icon:const Icon(Icons.refresh),tooltip:'Refresh verified marks'),
  ]),body:!_same?const Center(child:Text('School account changed.')):ListView(padding:const EdgeInsets.all(14),children:[
    Text(widget.job.label,style:Theme.of(context).textTheme.titleLarge),
    Text(widget.job.assessmentId),
    const Text('Compare offline proposals with verified school marks. Request approval for a different score. After approval, refresh and keep the confirmed server mark to clear the local proposal. Missing or inaccessible marks remain protected.'),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_entries.isEmpty)const ListTile(leading:Icon(Icons.check_circle_outline),title:Text('All conflicts in this job resolved')),
    for(final entry in _entries.entries)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(entry.key,style:Theme.of(context).textTheme.titleSmall),
      Text('Offline proposal: ${entry.value}'),
      Text('Current server: ${_server[entry.key]??'Not verified / missing'}'),
      if(entry.value is num&&_server.containsKey(entry.key))Wrap(spacing:8,children:[
        OutlinedButton(onPressed:_busy?null:()=>_keep(entry.key,entry.value as num,_server[entry.key]!),child:const Text('Keep server')),
        if(entry.value!=_server[entry.key])FilledButton.tonal(onPressed:_busy?null:()=>_correct(entry.key,entry.value as num),child:const Text('Request correction')),
      ]),
    ]))),
  ]));
}
