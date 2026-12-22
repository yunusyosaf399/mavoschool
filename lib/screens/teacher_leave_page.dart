import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';
import '../data/teacher_leave_repository.dart';

class TeacherLeavePage extends StatefulWidget {
  const TeacherLeavePage({super.key,this.staffId='',this.reviewer=false,this.initialDate,this.embedded=false,this.tenantSchoolId,this.accountUid});
  final String? tenantSchoolId,accountUid;
  final String staffId;final bool reviewer,embedded;final DateTime? initialDate;
  @override State<TeacherLeavePage> createState()=>_TeacherLeavePageState();
}
class _TeacherLeavePageState extends State<TeacherLeavePage>{
  late final _leave=TeacherLeaveRepository(widget.tenantSchoolId==null?SyllabusRepository():null,tenantSchoolId:widget.tenantSchoolId,accountUid:widget.accountUid);
  late DateTime _date=widget.initialDate??TeacherLeaveRepository.schoolToday();
  List<SyllabusData> _rows=[];
  bool _busy=false,_ready=false;
  late bool _pendingOnly=widget.reviewer&&widget.initialDate==null;
  String? _error;
  String get _key=>TeacherLeaveRepository.dateKey(_date);
  @override void initState(){super.initState();_run(_load);}
  Future<void> _run(Future<void> Function() task)async{
    if(_busy)return;
    setState((){_busy=true;_error=null;});
    try{await task();}catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _load()async{
    setState(()=>_ready=false);
    final date=_key;
    final rows=await _leave.list(date,reviewer:widget.reviewer,pending:_pendingOnly);
    if(mounted)setState((){
      _rows=rows..sort((a,b)=>(a['status']=='pending'?0:1).compareTo(b['status']=='pending'?0:1));
      _ready=true;
    });
  }
  Future<void> _chooseDate()async{
    final date=await showDatePicker(context:context,initialDate:_date,firstDate:DateTime(2000),lastDate:DateTime(2200));
    if(date!=null&&mounted){setState((){_date=date;_pendingOnly=false;});await _run(_load);}
  }
  Future<String?> _note(String title,String label,int max)async{
    final c=TextEditingController();
    final value=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(title),content:TextField(controller:c,maxLength:max,maxLines:4,decoration:InputDecoration(labelText:label)),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('Confirm'))]));
    c.dispose();return value;
  }
  Future<void> _submit()async{
    final reason=await _note('Request leave for $_key','Private reason',1000);
    if(reason==null||!mounted)return;
    await _run(()async{await _leave.submit(_key,widget.staffId,reason);await _load();});
  }
  Future<void> _decide(SyllabusData row,bool approve)async{
    final note=await _note(approve?'Approve staff leave?':'Reject staff leave?','Optional review note',500);
    if(note==null||!mounted)return;
    await _run(()async{await _leave.decide(row['date'] as String,row['staffId'] as String,approve,note);await _load();});
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:widget.embedded?null:AppBar(title:Text(widget.reviewer?'Staff leave requests':'My leave requests'),actions:[
      IconButton(tooltip:'Refresh',onPressed:_busy?null:()=>_run(_load),icon:const Icon(Icons.refresh)),
    ]),
    body:ListView(padding:const EdgeInsets.all(14),children:[
      Row(children:[Expanded(child:OutlinedButton.icon(onPressed:_busy?null:_chooseDate,icon:const Icon(Icons.calendar_today),label:Text(_key))),IconButton(tooltip:'Refresh staff leave',onPressed:_busy?null:()=>_run(_load),icon:const Icon(Icons.refresh))]),
      if(widget.reviewer)Wrap(spacing:8,children:[ChoiceChip(label:const Text('Pending · all dates'),selected:_pendingOnly,onSelected:_busy?null:(_){setState(()=>_pendingOnly=true);_run(_load);}),ChoiceChip(label:const Text('Selected date'),selected:!_pendingOnly,onSelected:_busy?null:(_){setState(()=>_pendingOnly=false);_run(_load);})]),
      Text(widget.reviewer?(widget.tenantSchoolId==null?'Review pending requests or select a school day. Approved leave is picked up by substitutions; review any existing cover assignments after approval.':'Review pending requests or select a school day. Approved leave can be applied in the daily staff attendance register; substitutions are not connected yet.'):'Request leave for a school day. Only you and authorized reviewers can read your reason. One request per date; the owner or principal makes the final decision.'),
      if(_busy)const LinearProgressIndicator(),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_ready)...[
        if(_rows.isEmpty)const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('No matching leave requests.')),
        if(!widget.reviewer&&_rows.isEmpty&&_key.compareTo(TeacherLeaveRepository.dateKey(TeacherLeaveRepository.schoolToday()))>=0)
          FilledButton.icon(onPressed:_busy?null:_submit,icon:const Icon(Icons.add),label:const Text('Request leave')),
        for(final row in _rows)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(widget.reviewer)...[Text(syllabusText(row['staffName']),style:Theme.of(context).textTheme.titleMedium),Text(syllabusText(row['date']))],
          Text(switch(row['status']){'approved'=>'Approved','rejected'=>'Rejected',_=>'Pending'},style:Theme.of(context).textTheme.titleMedium),
          const SizedBox(height:8),Text(syllabusText(row['reason'])),
          if(syllabusText(row['reviewNote']).isNotEmpty)Text('Review: '+syllabusText(row['reviewNote'])),
          if(widget.reviewer&&row['status']=='pending')Wrap(spacing:8,children:[
            FilledButton(onPressed:_busy?null:()=>_decide(row,true),child:const Text('Approve')),
            OutlinedButton(onPressed:_busy?null:()=>_decide(row,false),child:const Text('Reject')),
          ]),
        ]))),
      ],
    ]),
  );
}
