import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_responsive_layout.dart';
import '../data/school_admin_client.dart';
import '../data/school_portal_client.dart';
import 'message_notifications.dart';

String _text(Object? v)=>v?.toString()??'—';

class ChangeRequestCard extends StatefulWidget {
  const ChangeRequestCard({super.key,required this.role,this.autoRefresh=false,this.onDemand=false});
  final bool autoRefresh,onDemand;
  final String role;
  @override State<ChangeRequestCard> createState()=>_ChangeRequestCardState();
}
class _ChangeRequestCardState extends State<ChangeRequestCard>{
  final _client=SchoolAdminClient();
  late Future<Map<String,dynamic>>? _future=widget.onDemand?null:_client.request('requests');
  Timer? _timer;
  bool _checking=false;
  @override void initState(){super.initState();if(widget.autoRefresh&&!widget.onDemand)_timer=Timer.periodic(const Duration(minutes:5),(_)=>_check());}
  Future<void> _check()async{
    if(!mounted||_checking||!(ModalRoute.of(context)?.isCurrent??true)||WidgetsBinding.instance.lifecycleState==AppLifecycleState.paused)return;
    _checking=true;
    try{final result=await _client.request('requests');if(mounted)setState(()=>_future=Future.value(result));}catch(_){/* retain last successful request status */}finally{_checking=false;}
  }
  @override void dispose(){_timer?.cancel();super.dispose();}
  @override Widget build(BuildContext context)=>Card(child:FutureBuilder<Map<String,dynamic>>(future:_future,builder:(context,s){
    final mine=portalRows(s.data?['mine']),incoming=portalRows(s.data?['incoming']);
    int count(String status)=>mine.where((r)=>portalMap(r['data'])['status']==status).length;
    final reviewed=portalRows(s.data?['reviewed']);
    final subtitle=_future==null?'Open to review requests · no automatic history scan':s.hasError?'Open to check service status':s.connectionState==ConnectionState.waiting&&!s.hasData?'Loading request status…':
      count('pending').toString()+' pending · '+count('applied').toString()+' applied · '+count('rejected').toString()+' rejected · '+incoming.length.toString()+' awaiting review · '+reviewed.length.toString()+' reviewed';
    return ListTile(leading:const Icon(Icons.fact_check_outlined),title:const Text('Change requests'),subtitle:Text(subtitle),
      trailing:widget.autoRefresh?const Icon(Icons.chevron_right):IconButton(tooltip:'Refresh request status',icon:const Icon(Icons.refresh),onPressed:()=>setState(()=>_future=_client.request('requests'))),onTap:()async{
        await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>ChangeRequestsPage(role:widget.role)));
        if(mounted&&!widget.onDemand)setState(()=>_future=_client.request('requests'));
      });
  }));
}

class ChangeRequestsPage extends StatefulWidget{
  const ChangeRequestsPage({super.key,required this.role});
  final String role;
  @override State<ChangeRequestsPage> createState()=>_ChangeRequestsPageState();
}
class _ChangeRequestsPageState extends State<ChangeRequestsPage>{
  final _client=SchoolAdminClient();
  late Future<Map<String,dynamic>> _future=_client.request('requests');
  bool _busy=false;
  Future<void> _decide(Map<String,dynamic> row,String decision)async{
    final data=portalMap(row['data']);
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(decision=='approve'?'Approve and apply?':'Reject request?'),
      content:Text(_text(data['path'])+'\n'+_text(data['field'])+': '+_text(data['before'])+' → '+(data['operation']=='delete'?'Remove / clear':_text(data['value']))+'\n\nApproval executes immediately if the record is unchanged.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(decision=='approve'?'Approve':'Reject'))]));
    if(ok!=true||!mounted)return;
    setState(()=>_busy=true);
    try{
      final result=await _client.request('decide',{'id':row['path'].toString().split('/').last,'decision':decision});
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Request: '+_text(result['status']))));
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    finally{if(mounted)setState((){_busy=false;_future=_client.request('requests');});}
  }
  Widget _row(Map<String,dynamic> row,{required bool review}){
    final d=portalMap(row['data']);
    return Card(child:ExpansionTile(title:Text(_text(d['field'])+' · '+_text(d['status'])),subtitle:Text(_text(d['requesterName'])+' · '+_text(d['path']),maxLines:2,overflow:TextOverflow.ellipsis),children:[
      Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('Operation: '+_text(d['operation'])),
        Text('Current: '+_text(d['before'])),
        Text('Requested: '+(d['operation']=='delete'?'Remove / clear':_text(d['value']))),
        Text('Reason: '+_text(d['reason'])),
        Text('Created: '+_text(d['createdAt'])),
        if(d['reviewedAt']!=null)Text('Reviewed: '+_text(d['reviewedAt'])),
        if(d['decisionMessage']!=null)Text(_text(d['decisionMessage'])),
        if(review)Wrap(spacing:8,children:[
          FilledButton(onPressed:_busy?null:()=>_decide(row,'approve'),child:const Text('Approve & apply')),
          OutlinedButton(onPressed:_busy?null:()=>_decide(row,'reject'),child:const Text('Reject')),
        ]),
      ])),
    ]));
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Change requests'),actions:[
    IconButton(tooltip:'Refresh requests',onPressed:_busy?null:()=>setState(()=>_future=_client.request('requests')),icon:const Icon(Icons.refresh)),
  ]),body:FutureBuilder<Map<String,dynamic>>(future:_future,builder:(context,s){
    if(s.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
    if(s.hasError)return Center(child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,children:[
      Text(s.error.toString()),const SizedBox(height:12),OutlinedButton(onPressed:()=>setState(()=>_future=_client.request('requests')),child:const Text('Retry loading requests')),
    ])));
    final mine=portalRows(s.data?['mine']),incoming=portalRows(s.data?['incoming']),reviewed=portalRows(s.data?['reviewed']);
    return ListView(padding:const EdgeInsets.all(12),children:[
      if(_busy)const LinearProgressIndicator(),
      if(widget.role=='teacher')FilledButton.icon(onPressed:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolDataExplorer(role:'teacher'))).then((_){if(mounted)setState(()=>_future=_client.request('requests'));}),icon:const Icon(Icons.add),label:const Text('Request academic correction')),
      if(widget.role=='owner'||widget.role=='principal')...[
        Text('Awaiting your review ('+incoming.length.toString()+')',style:Theme.of(context).textTheme.titleMedium),
        if(incoming.isEmpty)const Text('No pending requests.'),
        for(final row in incoming)_row(row,review:true),
        const Divider(),
        Text('Reviewed by me',style:Theme.of(context).textTheme.titleMedium),
        for(final row in reviewed)_row(row,review:false),
        const Divider(),
      ],
      const Text('Pending requests and your submissions are checked on refresh. Reviewed history is limited to 100 records.',style:TextStyle(fontSize:11)),
      Text('My requests ('+mine.length.toString()+')',style:Theme.of(context).textTheme.titleMedium),
      if(mine.isEmpty)const Text('No submitted requests.'),
      for(final row in mine)_row(row,review:false),
    ]);
  }));
}

/// Academic corrections must use a current server value, not a local
/// offline proposal or an old register snapshot.
Future<bool> requestVerifiedScoreCorrection(BuildContext context,{required String path,Object? proposed})async{
  final account=FirebaseAuth.instance.currentUser?.uid;
  try{
    if(account==null)throw StateError('Sign in again.');
    final parts=path.split('/');
    if(parts.length==4&&parts.first=='examinations'&&parts[2]=='marks'){
      const server=GetOptions(source:Source.server);
      final paper=await FirebaseFirestore.instance.collection('examinations').doc(parts[1]).get(server).timeout(const Duration(seconds:15));
      final cycle=paper.data()?['cycleId'];
      if(cycle is String&&cycle.isNotEmpty){
        final term=await FirebaseFirestore.instance.collection('exam_term_cycles').doc(cycle).get(server).timeout(const Duration(seconds:15));
        if(term.data()?['status']!='active')throw StateError('This examination term is closed or unavailable. Declared results cannot be corrected.');
      }
    }
    final row=await FirebaseFirestore.instance.doc(path).get(const GetOptions(source:Source.server))
      .timeout(const Duration(seconds:15));
    if(FirebaseAuth.instance.currentUser?.uid!=account)throw StateError('School account changed.');
    if(!context.mounted)return false;
    final data=row.data();
    if(data==null||data['score'] is! num)throw StateError('No confirmed server mark exists yet. Synchronize new marks before requesting a correction.');
    return await requestSchoolCorrection(context,path:path,data:data,proposed:proposed);
  }catch(e){
    if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration:const Duration(seconds:6),content:Text('Cannot open correction: $e')));
    return false;
  }
}

Future<bool> requestSchoolCorrection(BuildContext context,{required String path,required Map<String,dynamic> data,String? version,Object? proposed})async{
  final parts=path.split('/');
  final isMark=parts.length==4&&((parts.first=='examinations'&&parts[2]=='marks')||(parts.first=='classwork'&&parts[2]=='grade_scores'));
  final isActivityMark=parts.first=='classwork'&&isMark;
  final isAttendance=parts.first=='attendance_days'&&parts.length==4&&parts[2]=='marks';
  final isWork=parts.first=='classwork'&&parts.length==2;
  final candidates=isMark?['score']:isAttendance?['status']:isWork?['instructions','syllabusCoverage','active']:
    parts.length==2&&parts.first=='students'?['fullName','guardianName','guardianPhone','phone','address','presentAddress','permanentAddress']:
    parts.length==2&&parts.first=='staff'?['phone','whatsapp','address','presentAddress','permanentAddress','educationDetails','subjectSpecialization']:<String>[];
  final keys=candidates.where(data.containsKey).toList();
  if(keys.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No supported editable fields. Use the relevant school module.')));return false;}
  final value=TextEditingController(text:_text(proposed??data[keys.first])),reason=TextEditingController();
  String field=keys.first,operation='update';
  if(isWork&&field=='active')operation='delete';
  bool sending=false;
  String? error;
  final result=await showDialog<bool>(context:context,barrierDismissible:false,builder:(ctx)=>StatefulBuilder(builder:(ctx,change){
    final mayDelete=!isActivityMark&&!['fullName','guardianName','guardianPhone','phone','instructions','syllabusCoverage'].contains(field);
    final mayUpdate=!(isWork&&field=='active');
    return PopScope(canPop:!sending,child:AlertDialog(scrollable:true,title:const Text('Request one-field correction'),content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(path,style:const TextStyle(fontSize:12)),
      DropdownButtonFormField<String>(initialValue:field,isExpanded:true,decoration:const InputDecoration(labelText:'Field'),items:[for(final key in keys)DropdownMenuItem(value:key,child:Text(key))],
        onChanged:sending?null:(v){if(v!=null)change((){field=v;value.text=_text(data[field]);operation=isWork&&field=='active'?'delete':'update';error=null;});}),
      Text('Current value: '+_text(data[field])),
      DropdownButtonFormField<String>(key:ValueKey(field),initialValue:operation,decoration:const InputDecoration(labelText:'Operation'),items:[
        if(mayUpdate)const DropdownMenuItem(value:'update',child:Text('Update field')),
        if(mayDelete)DropdownMenuItem(value:'delete',child:Text(isMark?'Remove draft mark':isAttendance?'Clear attendance':isWork?'Archive classwork':'Remove field')),
      ],onChanged:sending?null:(v)=>change(()=>operation=v??'update')),
      if(operation=='update'&&isAttendance)DropdownButtonFormField<String>(
        initialValue:const ['present','absent','late','leave','unmarked'].contains(value.text)?value.text:null,
        decoration:const InputDecoration(labelText:'Proposed attendance'),
        items:[for(final status in const ['present','absent','late','leave','unmarked'])DropdownMenuItem(value:status,child:Text(status))],
        onChanged:sending?null:(v){if(v!=null)change(()=>value.text=v);}),
      if(operation=='update'&&!isAttendance)TextField(controller:value,enabled:!sending,decoration:const InputDecoration(labelText:'Proposed value'),keyboardType:isMark?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,maxLines:isWork?4:1),
      TextField(controller:reason,enabled:!sending,decoration:const InputDecoration(labelText:'Reason for correction (at least 5 characters)'),maxLines:3),
      const SizedBox(height:8),
      const Text('The record will not change until an authorized reviewer approves.',style:TextStyle(fontSize:12)),
      if(sending)const LinearProgressIndicator(),
      if(error!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text(error!,style:TextStyle(color:Theme.of(ctx).colorScheme.error))),
    ]),actions:[TextButton(onPressed:sending?null:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:sending?null:()async{
      if(reason.text.trim().length<5){change(()=>error='Enter a reason of at least five characters.');return;}
      final proposed=isMark?double.tryParse(value.text.trim()):value.text.trim();
      if(isMark&&operation=='update'&&(proposed is! num||!proposed.isFinite||proposed<0)){change(()=>error='Enter a valid nonnegative mark.');return;}
      if(isAttendance&&operation=='update'&&!const ['present','absent','late','leave','unmarked'].contains(proposed)){change(()=>error='Choose an attendance status.');return;}
      change((){sending=true;error=null;});
      try{
        final saved=await SchoolAdminClient().request('submit',{'path':path,'field':field,'operation':operation,'value':operation=='delete'?null:proposed,'reason':reason.text.trim(),if(version!=null)'version':version,'expectedBefore':data[field]});
        if(saved['status']!='pending'||saved['id'] is! String||(saved['id'] as String).isEmpty)throw StateError('The server did not confirm a saved request. Check My requests before retrying.');
        if(ctx.mounted)Navigator.pop(ctx,true);
      }catch(e){if(ctx.mounted)change((){sending=false;error=e.toString();});}
    },child:Text(sending?'Submitting…':'Submit request'))]));
  }));
  value.dispose();reason.dispose();
  if(result==true&&context.mounted){
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Request saved. Awaiting approval in Change requests.')));
  }
  return result==true;
}

class SchoolDataExplorer extends StatefulWidget{
  const SchoolDataExplorer({super.key,required this.role});
  final String role;
  @override State<SchoolDataExplorer> createState()=>_SchoolDataExplorerState();
}
class _SchoolDataExplorerState extends State<SchoolDataExplorer>{
  final _client=SchoolAdminClient();
  List<Map<String,dynamic>> _rows=[];
  List<String> _collections=[];
  String _path='',_cursor='',_mode='',_kind='catalog';
  bool _busy=false;
  String? _error;
  bool get _teacher=>widget.role=='teacher';
  @override void initState(){super.initState();_catalog();}
  Future<void> _run(Future<void> Function() work)async{
    if(_busy)return;
    setState((){_busy=true;_error=null;});
    try{await work();}catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _catalog()=>_run(()async{
    final d=await _client.request(_teacher?'status':'catalog');
    if(!mounted)return;
    setState((){
      _mode=d['mode'].toString();_kind='catalog';_path='';_cursor='';_rows=[];
      _collections=_teacher?['examinations','classwork','attendance']:((d['collections'] as List? ?? []).whereType<String>().toList()..sort());
    });
  });
  Future<void> _browse(String path,{String cursor='',String? kind})=>_run(()async{
    final nextKind=kind??(_teacher?'teacherMarks':'browse');
    final d=await _client.request(nextKind,{'path':path,'cursor':cursor,if(nextKind=='teacherItems')'collection':path});
    if(!mounted)return;
    setState((){_path=path;_kind=nextKind;_rows=portalRows(d['rows']);_cursor=d['cursor']?.toString()??'';});
  });
  Future<void> _attendance()async{
    final date=await showDatePicker(context:context,initialDate:DateTime.now(),firstDate:DateTime(2000),lastDate:DateTime.now());
    if(date==null||!mounted)return;
    await _run(()async{
      final d=await _client.request('teacherAttendance',{'date':date.toIso8601String().substring(0,10)});
      if(mounted)setState((){_path=d['path'].toString();_kind='teacherMarks';_rows=portalRows(d['rows']);_cursor=d['cursor']?.toString()??'';});
    });
  }
  Future<void> _bucket({String cursor=''})=>_run(()async{
    final d=await _client.request('bucket',{'cursor':cursor});
    if(mounted)setState((){_kind='bucket';_path='suffah-school-files';_rows=portalRows(d['rows']);_cursor=d['cursor']?.toString()??'';});
  });
  Future<void> _detail(Map<String,dynamic> row)async{
    final path=row['path'].toString(),data=portalMap(row['data']);
    if(_teacher&&_kind=='teacherItems'&&_path=='examinations'){await _browse(path+'/marks');return;}
    if(_teacher&&_kind=='teacherItems'&&_path=='classwork'){await _browse(path+'/grade_scores');return;}
    List<String> children=[];
    if(!_teacher){
      try{final d=await _client.request('children',{'path':path});children=(d['collections'] as List? ?? []).whereType<String>().toList();}
      catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString())));}
    }
    if(!mounted)return;
    final entries=data.entries.toList()..sort((a,b)=>a.key.compareTo(b.key));
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,title:Text(path),content:SizedBox(width:600,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
      for(final e in entries)ListTile(dense:true,title:Text(e.key),subtitle:SelectableText(_text(e.value))),
      for(final c in children)ListTile(leading:const Icon(Icons.folder_outlined),title:Text(c),onTap:(){Navigator.pop(ctx);_browse(path+'/'+c);}),
    ])),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),
      if(_mode=='production'&&widget.role!='owner')FilledButton(onPressed:()async{
        Navigator.pop(ctx);
        await requestSchoolCorrection(context,path:path,data:data,version:row['version']?.toString());
      },child:const Text('Request correction')),
    ]));
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(_teacher?'Academic corrections':'School data explorer'),actions:[
    IconButton(tooltip:'Collections',onPressed:_busy?null:_catalog,icon:const Icon(Icons.home_outlined)),
  ]),body:SafeArea(child:ListView(padding:const EdgeInsets.all(12),children:[
    const Text('Read-only browser. Submitted corrections require approval. Protected accounts, credentials and controls are not exposed.'),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_kind=='catalog')...[
      if(!_teacher)OutlinedButton.icon(onPressed:_busy?null:()=>_bucket(),icon:const Icon(Icons.cloud_outlined),label:const Text('Cloudflare R2 · suffah-school-files')),
      Text(_teacher?'Your academic records':'Firestore collections',style:Theme.of(context).textTheme.titleMedium),
      for(final c in _collections)Card(child:ListTile(dense:true,leading:const Icon(Icons.folder_outlined),title:Text(c),trailing:const Icon(Icons.chevron_right),onTap:_busy?null:()=>_teacher&&c=='attendance'?_attendance():_browse(c,kind:_teacher?'teacherItems':'browse'))),
    ]else...[
      Row(children:[Expanded(child:Text(_path,style:Theme.of(context).textTheme.titleSmall)),TextButton(onPressed:_busy?null:_catalog,child:const Text('Collections'))]),
      if(_rows.isEmpty&&!_busy)const Text('No records on this page.'),
      if(_rows.isNotEmpty)SchoolHorizontalTable(child:DataTable(
        columnSpacing:16,columns:_kind=='bucket'?const [DataColumn(label:Text('Object key')),DataColumn(label:Text('Bytes')),DataColumn(label:Text('Uploaded'))]:
          const [DataColumn(label:Text('Document')),DataColumn(label:Text('Record')),DataColumn(label:Text('Action'))],
        rows:[for(final row in _rows)DataRow(cells:_kind=='bucket'?[
          DataCell(SelectableText(_text(row['key']))),DataCell(Text(_text(row['size']))),DataCell(Text(_text(row['uploaded']))),
        ]:[
          DataCell(Text(row['path'].toString().split('/').last)),
          DataCell(Text(_text(portalMap(row['data'])['fullName']??portalMap(row['data'])['title']??portalMap(row['data'])['studentId']??''))),
          DataCell(TextButton(onPressed:_busy?null:()=>_detail(row),child:const Text('View'))),
        ])],
      )),
      if(_cursor.isNotEmpty)OutlinedButton(onPressed:_busy?null:()=>_kind=='bucket'?_bucket(cursor:_cursor):_browse(_path,cursor:_cursor,kind:_kind),child:const Text('Next page')),
    ],
  ])));
}

class ITProductionDashboard extends StatelessWidget{
  const ITProductionDashboard({super.key});
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('IT administration'),actions:[
    IconButton(tooltip:'Sign out',onPressed:()=>signOutSchool(),icon:const Icon(Icons.logout)),
  ]),body:ListView(padding:const EdgeInsets.all(16),children:[
    const Card(child:ListTile(leading:Icon(Icons.lock_outline),title:Text('Read-only access'),subtitle:Text('Corrections require approval.'))),
    Card(child:ListTile(leading:const Icon(Icons.storage),title:const Text('Firestore & Cloudflare R2'),subtitle:const Text('Read-only data explorer'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolDataExplorer(role:'it_admin'))))),
    const ChangeRequestCard(role:'it_admin'),
  ]));
}
