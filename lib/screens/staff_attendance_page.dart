import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/school_tenant_scope.dart';
import 'teacher_leave_page.dart';
import '../data/school_admin_client.dart';
import '../data/teacher_leave_repository.dart';
import '../data/school_errors.dart';
import 'leave_management_page.dart';
import 'staff_attendance_analytics_page.dart';

class StaffAttendancePage extends StatefulWidget{
  const StaffAttendancePage({super.key,this.initialTab=0,this.tenant});
  final SchoolTenantScope? tenant;
  final int initialTab;
  @override State<StaffAttendancePage> createState()=>_StaffAttendancePageState();
}
class _StaffAttendancePageState extends State<StaffAttendancePage> with SingleTickerProviderStateMixin{
  late final _tabs=TabController(length:2,vsync:this,initialIndex:widget.initialTab.clamp(0,1).toInt());
  late int _selected=widget.initialTab.clamp(0,1).toInt();
  late bool _registerOpened=_selected==0;
  @override void initState(){super.initState();_tabs.addListener(_changed);}
  void _changed(){if(mounted&&_selected!=_tabs.index)setState((){_selected=_tabs.index;if(_selected==0)_registerOpened=true;});}
  @override void dispose(){_tabs.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Staff attendance'),
    bottom:TabBar(controller:_tabs,tabs:const [Tab(text:'Daily register'),Tab(text:'Reports & analytics')])),
    body:IndexedStack(index:_selected,children:[
      if(_registerOpened)_StaffDailyRegister(tenant:widget.tenant)else const SizedBox.shrink(),
      if(_selected==1)StaffAttendanceAnalyticsPage(tenant:widget.tenant)else const SizedBox.shrink(),
    ]));
}
class _StaffDailyRegister extends StatefulWidget{
  const _StaffDailyRegister({this.tenant});
  final SchoolTenantScope? tenant;
  @override State<_StaffDailyRegister> createState()=>_StaffDailyRegisterState();
}
class _StaffDailyRegisterState extends State<_StaffDailyRegister>{
  final _client=SchoolAdminClient();
  bool get _same=>widget.tenant==null||FirebaseAuth.instance.currentUser?.uid==widget.tenant!.uid;
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> values)async{
    final tenant=widget.tenant;
    if(tenant!=null&&(!_same||!SchoolTenantScope.staffAttendanceEnabled))throw StateError('School staff attendance access unavailable.');
    final result=await _client.request(action,values,tenant?.schoolId);
    if(!_same)throw StateError('School session changed.');
    return result;
  }
  DateTime _date=TeacherLeaveRepository.schoolToday();
  List<Map<String,dynamic>> _rows=[];
  final _edits=<String,String>{};
  String _search='',_error='';
  bool _busy=false,_ready=false;
  int _revision=0;
  static const _statuses=['present','absent','late','leave','unmarked'];
  String get _day=>TeacherLeaveRepository.dateKey(_date);
  String _status(Map<String,dynamic> row)=>_edits[row['id']]??row['status'] as String;
  @override void initState(){super.initState();_load();}
  Future<void> _load()async{
    if(_busy)return;
    setState((){_busy=true;_ready=false;_error='';});
    try{
      final r=await _request('staffAttendanceLoad',{'date':_day});
      if(!mounted)return;
      setState((){
        _rows=(r['rows'] as List).map((v)=>Map<String,dynamic>.from(v as Map)).toList()..sort((a,b)=>(a['name'] as String).compareTo(b['name'] as String));
        _revision=r['revision'] as int;_edits.clear();_ready=true;
      });
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<bool> _discard()async{
    if(_edits.isEmpty)return true;
    return await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Discard unsaved staff attendance?'),actions:[
      TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Keep editing')),
      FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Discard')),
    ]))==true;
  }
  Future<void> _refresh()async{if(await _discard()&&mounted)await _load();}
  Future<void> _pick()async{
    if(!await _discard()||!mounted)return;
    final date=await showDatePicker(context:context,initialDate:_date,firstDate:DateTime(2000),lastDate:TeacherLeaveRepository.schoolToday());
    if(date!=null&&mounted){setState(()=>_date=date);await _load();}
  }
  void _edit(Map<String,dynamic> row,String status){
    setState((){final id=row['id'] as String;if(row['status']==status){_edits.remove(id);}else{_edits[id]=status;}});
  }
  Future<void> _save()async{
    if(_busy||!_ready||_edits.isEmpty)return;
    setState((){_busy=true;_error='';});
    try{
      // Save bounded batches. Each response advances the expected revision.
      while(_edits.isNotEmpty){
        final batch=_edits.entries.take(200).toList();
        final r=await _request('staffAttendanceSave',{'date':_day,'revision':_revision,'marks':[for(final e in batch){'id':e.key,'status':e.value}]});
        if(!mounted)return;
        setState((){
          _revision=r['revision'] as int;
          for(final e in batch){_rows.firstWhere((row)=>row['id']==e.key)['status']=e.value;_edits.remove(e.key);}
        });
      }
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Staff attendance saved.')));
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(14),children:[
    Row(children:[Expanded(child:OutlinedButton.icon(onPressed:_busy?null:_pick,icon:const Icon(Icons.calendar_today),label:Text(_day))),
      const SizedBox(width:8),FilledButton(onPressed:_busy||!_ready||_edits.isEmpty?null:_save,child:Text('Save (${_edits.length})')),
      IconButton(tooltip:'Leave requests',onPressed:_busy?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>widget.tenant==null?const LeaveManagementPage(initialTab:1):TeacherLeavePage(reviewer:true,tenantSchoolId:widget.tenant!.schoolId,accountUid:widget.tenant!.uid))),icon:const Icon(Icons.event_available)),
      IconButton(tooltip:'Refresh',onPressed:_busy?null:_refresh,icon:const Icon(Icons.refresh)),
    ]),
    const SizedBox(height:8),
    TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search staff name, number or role',isDense:true),onChanged:(v)=>setState(()=>_search=v.trim().toLowerCase())),
    const SizedBox(height:8),
    Wrap(spacing:6,runSpacing:4,children:[for(final s in _statuses)Chip(label:Text('${s[0].toUpperCase()+s.substring(1)}: ${_rows.where((r)=>_status(r)==s).length}'))]),
    if(_busy)const LinearProgressIndicator(),
    if(_error.isNotEmpty)Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_ready)...[
      Wrap(spacing:8,children:[
        TextButton.icon(onPressed:_busy?null:(){for(final r in _rows.where((r)=>r['active']==true&&_status(r)=='unmarked'&&r['approvedLeave']!=true)){_edit(r,'present');}},icon:const Icon(Icons.done_all),label:const Text('Mark remaining present')),
        TextButton.icon(onPressed:_busy?null:(){for(final r in _rows.where((r)=>r['active']==true&&r['approvedLeave']==true&&_status(r)=='unmarked')){_edit(r,'leave');}},icon:const Icon(Icons.event_available),label:const Text('Apply approved leave')),
      ]),
      const Text('Approved leave is a suggestion, not an automatic attendance change. Unmarked is not absent.'),
      for(final r in _rows.where((r)=>'${r['name']} ${r['staffNo']} ${r['role']}'.toLowerCase().contains(_search)))Card(child:Padding(padding:const EdgeInsets.all(10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(r['name'] as String,style:Theme.of(context).textTheme.titleMedium),
        Text('${r['staffNo']} · ${r['role']}${r['active']==true?'':' · Inactive (history)'}${r['approvedLeave']==true?' · Approved leave':''}'),
        Wrap(spacing:6,runSpacing:2,children:[for(final s in _statuses)ChoiceChip(label:Text(s[0].toUpperCase()+s.substring(1)),selected:_status(r)==s,onSelected:_busy||r['active']!=true?null:(_)=>_edit(r,s))]),
      ]))),
      if(_rows.isEmpty)const Text('No active staff records.'),
    ],
  ]);
}
