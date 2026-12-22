import 'package:flutter/material.dart';
import '../data/school_repository.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_errors.dart';
import '../data/school_admin_client.dart';
import 'student_exit_page.dart';
import 'student_discipline_page.dart';

List<String> studentStatusChoices(String role,String current){
  if(role!='owner'&&role!='principal'||current=='draft')return const [];
  if(role=='principal'&&!['active','archived'].contains(current))return const [];
  return ['active','graduated','withdrawn',if(role=='owner')'dismissed'].where((s)=>s!=current).toList();
}

Future<bool> editStudentStatus(BuildContext context,{
  required String id,required String name,required String role,required String current,required String lastChangeId,SchoolTenantScope? tenant,
})async{
  if(tenant!=null&&!SchoolTenantScope.studentExitEnabled)return false;
  final choices=studentStatusChoices(role,current);
  if(choices.isEmpty)return false;
  final repository=SchoolRepository(tenant:tenant);
  final operationId=repository.newStudentStatusOperation(id);
  final result=await showDialog<String>(context:context,barrierDismissible:false,builder:(_)=>_StatusDialog(
    repository:repository,id:id,name:name,current:current,lastChangeId:lastChangeId,operationId:operationId,choices:choices,tenant:tenant));
  if(result=='discipline'&&context.mounted){
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>StudentDisciplinePage(role:role,studentId:id,studentName:name,tenant:tenant)));
  }
  if(result=='exit'&&context.mounted){
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>StudentExitPage(id:id,name:name,role:role,tenant:tenant)));
  }
  return result!=null;
}

class _StatusDialog extends StatefulWidget{
  const _StatusDialog({required this.repository,required this.id,required this.name,required this.current,required this.lastChangeId,required this.operationId,required this.choices,this.tenant});
  final SchoolTenantScope? tenant;
  final SchoolRepository repository;
  final String id,name,current,lastChangeId,operationId;
  final List<String> choices;
  @override State<_StatusDialog> createState()=>_StatusDialogState();
}
class _StatusDialogState extends State<_StatusDialog>{
  final _reason=TextEditingController();
  String? _status,_error;
  bool _busy=false,_approved=false,_attempted=false;
  @override void dispose(){_reason.dispose();super.dispose();}
  Future<void> _save()async{
    if(_busy||_status==null||_reason.text.trim().isEmpty||!_approved)return;
    setState((){_busy=true;_error=null;_attempted=true;});
    try{
      if(_status=='dismissed'){
        if(mounted){setState(()=>_busy=false);Navigator.pop(context,'discipline');}
        return;
      }
      if(_status!='active'){
        await SchoolAdminClient().request('studentExitCreate',{'id':widget.id,'target':_status,'expectedStatus':widget.current,
          'expectedChangeId':widget.lastChangeId,'reason':_reason.text.trim(),'operationId':widget.operationId},widget.tenant?.schoolId);
        if(mounted){setState(()=>_busy=false);Navigator.pop(context,'exit');}
        return;
      }
      await widget.repository.changeStudentStatus(widget.id,status:_status!,expectedStatus:widget.current,
        expectedChangeId:widget.lastChangeId,reason:_reason.text,operationId:widget.operationId);
      if(mounted){setState(()=>_busy=false);Navigator.pop(context,'updated');}
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:AlertDialog(
    title:const Text('Change student status'),
    content:SizedBox(width:460,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(widget.name,style:Theme.of(context).textTheme.titleMedium),
      Text('Current status: '+(studentEnrollmentLabels[widget.current]??widget.current)),
      const SizedBox(height:12),
      DropdownButtonFormField<String>(initialValue:_status,isExpanded:true,decoration:const InputDecoration(labelText:'New status'),
        items:[for(final s in widget.choices)DropdownMenuItem(value:s,child:Text(studentEnrollmentLabels[s]!))],
        onChanged:_attempted?null:(v)=>setState((){_status=v;_approved=false;})),
      const SizedBox(height:10),
      TextField(controller:_reason,enabled:!_attempted,maxLines:3,maxLength:1000,
        decoration:const InputDecoration(labelText:'Confidential reason / decision reference',hintText:'Record the approved decision and relevant circumstances'),
        onChanged:(_)=>setState(()=>_approved=false)),
      Text(_status=='active'?'Reinstatement restores active class eligibility from today. Existing records and identifiers are retained.':
        'A pending exit clearance request does not change enrollment. After owner approval, routine attendance, promotion and recurring billing eligibility end; historical records remain.'),
      const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('Exit requests require accounts, library, property and academic clearance plus owner approval. Issued fees, material dues and unused advances must be settled before exit. Reinstatement also checks fee dues.')),
      if(_status=='dismissed')const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('New dismissal must start from an owner-approved discipline case. Continue to the confidential discipline register.')),
      CheckboxListTile(contentPadding:EdgeInsets.zero,value:_approved,onChanged:_attempted?null:(v)=>setState(()=>_approved=v??false),
        title:Text(_status=='active'?'I confirm this authorized reinstatement. Effective today (Pakistan time).':'I confirm this request for departmental review.')),
      if(_error!=null)Text(_error!+'\nRetry the same operation or close and reload the student record before making another change.',style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(_busy)const LinearProgressIndicator(),
    ]))),
    actions:[TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:_busy||_status==null||_reason.text.trim().isEmpty||!_approved?null:_save,
        child:Text(_busy?'Saving…':_attempted?'Retry':_status=='active'?'Confirm reinstatement':_status=='dismissed'?'Open discipline management':'Start exit clearance'))],
  ));
}

class StudentStatusHistoryPage extends StatefulWidget{
  const StudentStatusHistoryPage({super.key,required this.studentId,required this.name,this.tenant});
  final SchoolTenantScope? tenant;
  final String studentId,name;
  @override State<StudentStatusHistoryPage> createState()=>_StudentStatusHistoryPageState();
}
class _StudentStatusHistoryPageState extends State<StudentStatusHistoryPage>{
  late final _repo=SchoolRepository(tenant:widget.tenant);
  late Future<List<Map<String,dynamic>>> _history=_repo.studentStatusHistory(widget.studentId);
  String label(Object? value)=>studentEnrollmentLabels[value]??(value??'').toString();
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Enrollment status history'),actions:[IconButton(tooltip:'Reload history',onPressed:()=>setState(()=>_history=_repo.studentStatusHistory(widget.studentId)),icon:const Icon(Icons.refresh))]),
    body:FutureBuilder<List<Map<String,dynamic>>>(future:_history,builder:(context,snapshot){
      if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final rows=snapshot.data!;
      return ListView(padding:const EdgeInsets.all(16),children:[
        Text(widget.name,style:Theme.of(context).textTheme.titleLarge),
        const Text('Confidential · latest 100 status changes'),
        if(rows.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No status changes recorded.')),
        for(final row in rows)Card(child:ListTile(
          leading:const Icon(Icons.history),title:Text(label(row['from'])+' → '+label(row['to'])),
          subtitle:Text('Effective: '+(row['effectiveDate']??'').toString()+'\n'+(row['reason']??'').toString()+'\nAuthorized account: '+(row['changedBy']??'').toString()),
          isThreeLine:true)),
      ]);
    }),
  );
}
