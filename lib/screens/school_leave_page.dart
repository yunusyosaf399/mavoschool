import 'dart:math';
import 'package:flutter/material.dart';
import '../data/school_admin_client.dart';

typedef LeaveRequestCall=Future<Map<String,dynamic>> Function(String,Map<String,dynamic>);
DateTime leaveSchoolToday(){
  final now=DateTime.now().toUtc().add(const Duration(hours:5));
  return DateTime(now.year,now.month,now.day);
}
String leaveDate(DateTime date)=>date.toIso8601String().substring(0,10);
String _requestId(){
  final random=Random.secure();
  return List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
}
String leaveStatus(dynamic status)=>switch(status){'approved'=>'Approved','rejected'=>'Rejected',_=>'Pending'};
class SchoolLeavePage extends StatefulWidget{
  const SchoolLeavePage({super.key,this.studentId='',this.studentName='',this.reviewer=false,this.request,this.embedded=false});
  final String studentId,studentName;
  final bool reviewer,embedded;
  final LeaveRequestCall? request;
  @override State<SchoolLeavePage> createState()=>_SchoolLeavePageState();
}
class _SchoolLeavePageState extends State<SchoolLeavePage>{
  final client=SchoolAdminClient();
  final rows=<Map<String,dynamic>>[];
  bool loading=false;
  String filter='all',cursor='';
  String? error;
  Future<Map<String,dynamic>> _call(String action,Map<String,dynamic> data)=>
    widget.request?.call(action,data)??client.request(action,data);
  @override void initState(){super.initState();if(widget.reviewer)filter='pending';_load();}
  Future<void> _load({bool more=false})async{
    if(loading)return;
    setState((){loading=true;error=null;if(!more){rows.clear();cursor='';}});
    try{
      // Parent pages can contain other linked children's requests. Continue
      // until at least one matching row, or until the result is exhausted.
      var next=cursor;
      for(var i=0;i<20;i++){
        final data=await _call('leaveList',{'studentId':widget.studentId,'status':filter,'cursor':next});
        if(!mounted)return;
        final received=(data['rows'] as List? ?? []).whereType<Map>().map((v)=>Map<String,dynamic>.from(v)).toList();
        final after=data['cursor']?.toString()??'';
        setState((){rows.addAll(received);cursor=after;});
        if(received.isNotEmpty||after.isEmpty)break;
        if(after==next)throw StateError('The leave history cursor did not advance.');
        next=after;
      }
    }catch(e){if(mounted)setState(()=>error=e.toString());}
    finally{if(mounted)setState(()=>loading=false);}
  }
  Future<void> _new()async{
    final result=await showDialog<bool>(context:context,barrierDismissible:false,builder:(_)=>_LeaveForm(studentId:widget.studentId,studentName:widget.studentName,request:_call));
    if(result==true&&mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Leave request submitted. Staff alerts are queued.')));await _load();}
  }
  Future<void> _review(Map<String,dynamic> row,String decision)async{
    final result=await showDialog<bool>(context:context,barrierDismissible:false,builder:(_)=>_ReviewForm(row:row,decision:decision,request:_call));
    if(result==true&&mounted){ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Leave request '+decision+'. Parent alert queued.')));await _load();}
  }
  Color _statusColor(BuildContext context,String status)=>switch(status){
    'approved'=>Colors.green.shade700,'rejected'=>Theme.of(context).colorScheme.error,_=>Theme.of(context).colorScheme.tertiary,
  };
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:widget.embedded?null:AppBar(title:Text(widget.reviewer?'Student leave requests':'Leave requests'),actions:[
      IconButton(tooltip:'Refresh leave requests',onPressed:loading?null:()=>_load(),icon:const Icon(Icons.refresh)),
    ]),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:850),child:RefreshIndicator(
      onRefresh:()=>_load(),child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
      Text(widget.reviewer?'Review student leave requests':widget.studentName,style:Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height:8),
      Text(widget.reviewer?'Only the owner or principal may decide requests. Approval does not automatically change the attendance register.':'Request leave for your selected child. Your reason is private to authorized school reviewers; other staff receive only a general alert.'),
      if(!widget.reviewer)...[
        const SizedBox(height:12),Align(alignment:Alignment.centerLeft,child:FilledButton.icon(onPressed:loading||widget.studentId.isEmpty?null:_new,
          icon:const Icon(Icons.add),label:const Text('Request leave'))),
      ],
      const SizedBox(height:12),
      Wrap(spacing:8,runSpacing:4,children:[
        for(final v in ['all','pending','approved','rejected'])ChoiceChip(label:Text(v=='all'?'All':leaveStatus(v)),selected:filter==v,
          onSelected:loading?null:(_){setState(()=>filter=v);_load();}),
      ]),
      if(loading)const LinearProgressIndicator(),
      if(error!=null)Padding(padding:const EdgeInsets.all(12),child:Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      if(!loading&&error==null&&rows.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Center(child:Text('No matching leave requests.'))),
      for(final row in rows)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[Expanded(child:Text((row['studentName']??'Student').toString(),style:Theme.of(context).textTheme.titleMedium)),
          Text(leaveStatus(row['status']),style:TextStyle(color:_statusColor(context,(row['status']??'').toString()),fontWeight:FontWeight.bold))]),
        Text((row['className']??'').toString()),
        const SizedBox(height:8),
        Text((row['fromDate']??'').toString()+' to '+(row['toDate']??'').toString(),style:const TextStyle(fontWeight:FontWeight.w600)),
        const SizedBox(height:4),Text('Reason: '+(row['reason']??'').toString()),
        if((row['reviewNote']??'').toString().isNotEmpty)Text('Review note: '+row['reviewNote'].toString()),
        if((row['reviewedAt']??'').toString().isNotEmpty)Text('Reviewed: '+row['reviewedAt'].toString().split('T').first),
        if(widget.reviewer&&row['status']=='pending')...[
          const SizedBox(height:8),
          Wrap(spacing:8,children:[
            OutlinedButton(onPressed:loading?null:()=>_review(row,'rejected'),child:const Text('Reject')),
            FilledButton(onPressed:loading?null:()=>_review(row,'approved'),child:const Text('Approve')),
          ]),
        ],
      ]))),
      if(cursor.isNotEmpty)TextButton(onPressed:loading?null:()=>_load(more:true),child:const Text('Load more requests')),
      const SizedBox(height:80),
    ])))),
  );
}
class _LeaveForm extends StatefulWidget{
 const _LeaveForm({required this.studentId,required this.studentName,required this.request});
 final String studentId,studentName;
 final LeaveRequestCall request;
 @override State<_LeaveForm> createState()=>_LeaveFormState();
}
class _LeaveFormState extends State<_LeaveForm>{
 final _reason=TextEditingController(),_form=GlobalKey<FormState>();
 final _id=_requestId();
 late DateTime from=leaveSchoolToday(),to=from;
 bool busy=false;
 String? error;
 @override void dispose(){_reason.dispose();super.dispose();}
 Future<void> _date(bool end)async{
  final today=leaveSchoolToday();
  final value=await showDatePicker(context:context,initialDate:end?to:from,firstDate:end?from:today,
    lastDate:end?from.add(const Duration(days:29)):today.add(const Duration(days:90)));
  if(value!=null&&mounted)setState((){
    if(end){to=value;}else{from=value;if(to.isBefore(from)||to.difference(from).inDays>29)to=from;}
  });
 }
 Future<void> _submit()async{
  if(busy||!(_form.currentState?.validate()??false))return;
  setState((){busy=true;error=null;});
  try{
   await widget.request('leaveSubmit',{'studentId':widget.studentId,'requestId':_id,'fromDate':leaveDate(from),'toDate':leaveDate(to),'reason':_reason.text.trim()});
   if(mounted)Navigator.pop(context,true);
  }catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>PopScope(canPop:!busy,child:AlertDialog(
  title:const Text('Request student leave'),
  content:SizedBox(width:440,child:Form(key:_form,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text(widget.studentName),
   ListTile(contentPadding:EdgeInsets.zero,title:const Text('From date'),subtitle:Text(leaveDate(from)),trailing:const Icon(Icons.calendar_today_outlined),onTap:busy?null:()=>_date(false)),
   ListTile(contentPadding:EdgeInsets.zero,title:const Text('To date'),subtitle:Text(leaveDate(to)),trailing:const Icon(Icons.calendar_today_outlined),onTap:busy?null:()=>_date(true)),
   TextFormField(controller:_reason,enabled:!busy,maxLength:500,maxLines:4,decoration:const InputDecoration(labelText:'Reason',border:OutlineInputBorder()),
     validator:(v)=>(v??'').trim().length<3?'Enter a reason of at least 3 characters.':null),
   const Text('The reason is shared only with authorized school reviewers.'),
   if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
  ])))),
  actions:[TextButton(onPressed:busy?null:()=>Navigator.pop(context,false),child:const Text('Cancel')),
   FilledButton(onPressed:busy?null:_submit,child:const Text('Submit request'))],
 ));
}
class _ReviewForm extends StatefulWidget{
 const _ReviewForm({required this.row,required this.decision,required this.request});
 final Map<String,dynamic> row;
 final String decision;
 final LeaveRequestCall request;
 @override State<_ReviewForm> createState()=>_ReviewFormState();
}
class _ReviewFormState extends State<_ReviewForm>{
 final note=TextEditingController();bool busy=false;String? error;
 @override void dispose(){note.dispose();super.dispose();}
 Future<void> _submit()async{
  if(busy)return;setState((){busy=true;error=null;});
  try{
   await widget.request('leaveReview',{'id':widget.row['id'],'decision':widget.decision,'note':note.text.trim()});
   if(mounted)Navigator.pop(context,true);
  }catch(e){if(mounted)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>PopScope(canPop:!busy,child:AlertDialog(
  title:Text(widget.decision=='approved'?'Approve leave?':'Reject leave?'),
  content:SizedBox(width:420,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text((widget.row['studentName']??'Student').toString()),Text((widget.row['fromDate']??'').toString()+' to '+(widget.row['toDate']??'').toString()),
   const SizedBox(height:12),TextField(controller:note,enabled:!busy,maxLength:500,maxLines:3,decoration:const InputDecoration(labelText:'Review note (optional)',border:OutlineInputBorder())),
   const Text('The requesting parent receives the decision. Attendance is not changed automatically.'),
   if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
  ]))),
  actions:[TextButton(onPressed:busy?null:()=>Navigator.pop(context,false),child:const Text('Cancel')),FilledButton(onPressed:busy?null:_submit,child:const Text('Confirm decision'))],
 ));
}
