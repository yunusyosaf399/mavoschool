import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';
import '../data/school_admin_client.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import '../data/authorization_storage.dart';
import 'authorization_settings_page.dart';
import '../data/school_errors.dart';
import '../data/school_repository.dart';
import '../data/finance_models.dart';
import '../data/finance_document_reports.dart';
import '../data/student_documents_repository.dart';
import 'school_leaving_certificate_page.dart';
import 'school_print_wizard.dart';

const _departments={'accounts':'Accounts & fees','library':'Library books','property':'School property','academic':'Academic & administrative review'};
Map<String,dynamic> _map(Object? v)=>v is Map?Map<String,dynamic>.from(v):{};
String _s(Object? v)=>v?.toString()??'';
String _status(Object? v)=>studentEnrollmentLabels[_s(v)]??_s(v);
String _money(Map<String,dynamic> b,String k)=>financeMoney((b[k] as num? ?? 0).toInt());
bool _allowed(String role)=>role=='owner'||role=='principal';

class StudentExitRegisterPage extends StatefulWidget{
  const StudentExitRegisterPage({super.key,required this.role,this.tenant});
  final SchoolTenantScope? tenant;
  final String role;
  @override State<StudentExitRegisterPage> createState()=>_StudentExitRegisterPageState();
}
class _StudentExitRegisterPageState extends State<StudentExitRegisterPage>{
  final _client=SchoolAdminClient();
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> values){
    final tenant=widget.tenant;
    if(tenant!=null&&(!SchoolTenantScope.studentExitEnabled||tenant.uid!=FirebaseAuth.instance.currentUser?.uid))throw StateError('School session or exit access unavailable.');
    return _client.request(action,values,tenant?.schoolId);
  }
  final _rows=<Map<String,dynamic>>[];
  String _cursor='',_error='',_query='';
  bool _busy=false,_loaded=false;
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&(widget.tenant==null||(SchoolTenantScope.studentExitEnabled&&widget.tenant!.uid==_uid));
  @override void initState(){super.initState();if(_allowed(widget.role))_load(reset:true);}
  Future<void> _load({bool reset=false})async{
    if(!_same||_busy)return;
    setState((){_busy=true;_error='';});
    try{
      final r=await _request('studentExitList',{'cursor':reset?'':_cursor});
      if(!_same)return;
      setState((){if(reset)_rows.clear();_rows.addAll((r['rows'] as List).map(_map));_cursor=_s(r['cursor']);_loaded=true;});
    }catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context){
    if(!_allowed(widget.role)||!_same)return const Scaffold(body:Center(child:Text('Clearance access denied.')));
    final rows=_rows.where((r)=>[r['studentName'],r['admissionNo'],r['target'],r['state']].join(' ').toLowerCase().contains(_query)).toList()
      ..sort((a,b)=>(a['state']=='pending'?0:1).compareTo(b['state']=='pending'?0:1));
    return Scaffold(appBar:AppBar(title:const Text('Student exit clearance'),actions:[IconButton(tooltip:'Refresh',onPressed:_busy?null:()=>_load(reset:true),icon:const Icon(Icons.refresh))]),
      body:Column(children:[
        Padding(padding:const EdgeInsets.all(12),child:TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search loaded clearance cases'),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase()))),
        const Padding(padding:EdgeInsets.symmetric(horizontal:12),child:Text('Start an exit request from a student profile or the Change student status action. The owner approves after all departments clear the student.')),
        if(_busy)const LinearProgressIndicator(),
        if(_error.isNotEmpty)Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        Expanded(child:ListView(padding:const EdgeInsets.all(8),children:[
          if(_loaded&&rows.isEmpty)const Center(child:Text('No matching exit cases.')),
          for(final r in rows)Card(child:ListTile(
            leading:const Icon(Icons.assignment_turned_in_outlined),
            title:Text(_s(r['studentName'])+' · '+_s(r['admissionNo'])),
            subtitle:Text(_status(r['target'])+' · '+_s(r['state']).toUpperCase()+' · '+_s(r['requestedDate'])),
            trailing:const Icon(Icons.chevron_right),onTap:()async{
              await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>StudentExitPage(id:_s(r['studentId']),name:_s(r['studentName']),role:widget.role,tenant:widget.tenant)));
              if(_same)await _load(reset:true);
            })),
          if(_cursor.isNotEmpty)TextButton(onPressed:_busy?null:()=>_load(),child:const Text('Load more')),
        ])),
      ]));
  }
}

class StudentExitPage extends StatefulWidget{
  const StudentExitPage({super.key,required this.id,required this.name,required this.role,this.tenant});
  final SchoolTenantScope? tenant;
  final String id,name,role;
  @override State<StudentExitPage> createState()=>_StudentExitPageState();
}
class _StudentExitPageState extends State<StudentExitPage>{
  final _client=SchoolAdminClient();
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> values){
    final tenant=widget.tenant;
    if(tenant!=null&&(!SchoolTenantScope.studentExitEnabled||tenant.uid!=FirebaseAuth.instance.currentUser?.uid))throw StateError('School session or exit access unavailable.');
    return _client.request(action,values,tenant?.schoolId);
  }
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  Map<String,dynamic> _data={};
  bool _busy=false,_loaded=false;
  String _error='';
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&(widget.tenant==null||(SchoolTenantScope.studentExitEnabled&&widget.tenant!.uid==_uid));
  bool get _owner=>widget.role=='owner';
  Map<String,dynamic> get _case=>_map(_data['case']);
  Map<String,dynamic> get _balances=>_map(_data['balances']);
  Map<String,dynamic> get _checks=>_map(_case['checks']);
  bool get _pending=>_case['state']=='pending';
  bool get _validApproval=>_case['state']=='approved'&&_case['approvedStatusChangeId']==_data['lastChangeId']&&_case['target']==_data['currentStatus'];
  Map<String,dynamic> get _library=>_map(_data['library']);
  bool get _libraryZero=>_library['outstandingCount']==0;
  bool get _zero=>_balances.isNotEmpty&&['feeMinor','materialMinor','advanceMinor'].every((k)=>_balances[k]==0);
  @override void initState(){super.initState();if(_allowed(widget.role))_run(_load);}
  Future<void> _load()async{
    final r=await _request('studentExitGet',{'id':widget.id});
    if(_same)setState((){_data=r;_loaded=true;});
  }
  Future<void> _run(Future<void> Function() f)async{
    if(_busy||!_same)return;
    setState((){_busy=true;_error='';});
    try{await f();}catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _change(String action,Map<String,dynamic> values)=>_run(()async{
    await _request(action,{'id':widget.id,'operationId':_case['operationId'],'revision':_case['revision'],...values});
    await _load();
  });
  Future<void> _create()async{
    final status=_s(_data['currentStatus']);
    final choices=['graduated','withdrawn',if(_owner&&status=='dismissed')'dismissed'];
    if(!_owner&&!['active','archived'].contains(status))return;
    final result=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_ExitInput(title:'New exit request',choices:choices,initial:choices.contains(status)?status:choices.first,
      explanation:'This creates a pending clearance request. Enrollment remains unchanged until the owner approves all departments. Start any new dismissal from an approved discipline case.',choiceLabel:'Exit status',choiceText:_status));
    if(result==null||!_same)return;
    await _change('studentExitCreate',{'operationId':const Uuid().v4(),'target':result['choice'],'reason':result['note'],'expectedStatus':status,'expectedChangeId':_data['lastChangeId']});
  }
  Future<void> _review(String key)async{
    final old=_map(_checks[key]);
    final r=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_ExitInput(title:_departments[key]!,choices:const ['cleared','blocked'],initial:old['cleared']==false?'blocked':'cleared',
      explanation:key=='accounts'?'The server checks all issued fees, material dues and unused advances.':
        key=='library'?'The server checks outstanding library loans and unresolved lost or damaged copies. Confirm any legacy manual records as well.':
        'Confirm actual records and returned items with the responsible department. Record the officer or supporting reference.',
      choiceLabel:'Decision',choiceText:(s)=>s=='cleared'?'Cleared':'Not cleared'));
    if(r!=null&&_same)await _change('studentExitReview',{'department':key,'cleared':r['choice']=='cleared','note':r['note']});
  }
  Future<void> _finalize(bool approve)async{
    final r=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_ExitInput(title:approve?'Approve student exit':'Reject exit request',
      explanation:approve?'I confirm the department records have been independently verified. The server rechecks all balances and enrollment before applying the status.':'Reject the pending request without changing enrollment.'));
    if(r!=null&&_same)await _change(approve?'studentExitFinalize':'studentExitReject',{'confirmed':true,'note':r['note']});
  }
  Future<void> _refund()async{
    final amount=_balances['advanceMinor'];
    final r=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_ExitInput(title:'Record actual advance refund',
      choices:const ['Cash','Bank Transfer','Bank Deposit','Easypaisa','JazzCash','Other'],initial:'Cash',choiceLabel:'Actual refund method',
      reference:true,explanation:'Refund '+_money(_balances,'advanceMinor')+' only after actually returning the money to the authorized guardian. This records a debit and clears the advance; it does not transfer funds.'));
    if(r!=null&&_same)await _change('studentExitRefundAdvance',{'confirmed':true,'expectedAdvanceMinor':amount,'method':r['choice'],'reference':r['reference'],'note':r['note'],'refundId':const Uuid().v4()});
  }
  Future<void> _certificate()async{
    if((widget.tenant!=null&&!SchoolTenantScope.certificateEnabled)||!_validApproval||!_zero||!_libraryZero)return;
    await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolLeavingCertificatePage(student:StudentDocumentFolder(id:widget.id,name:widget.name,registrationNo:_s(_case['admissionNo']),active:false),role:widget.role,tenant:widget.tenant)));
    if(_same)await _run(_load);
  }
  Future<void> _print()=>_run(()async{
    final tenant=widget.tenant;
    final branding=tenant==null?null:RegisteredPrintIdentity.fromData(await tenant.registeredIdentity());
    final storage=tenant==null?null:AdmissionStorage(tenant:tenant);
    Uint8List? logo;
    try{logo=await storage?.downloadSchoolLogoIfPresent();}finally{storage?.close();}
    if(!_same)return;
    if(tenant!=null)await _load();
    if(!_same)return;
    if(!_validApproval)return;
    var authorization=const AppliedAuthorization();
    if(tenant!=null){
      final selected=await chooseDocumentAuthorization(context,tenant:tenant,title:'Authorize this report');
      if(selected==null||!_same)return;
      authorization=selected;
      await _load();
      if(!_same)return;
      if(!_validApproval)return;
    }
    final r=_case,financial=_map(r['financialClearance']);
    final pdf=await FinanceReportPdf.build(FinancePrintData(title:'Student exit clearance statement',
      subtitle:widget.name+' · '+_s(r['admissionNo']),intro:'Confidential school clearance record. All balances below were checked when the owner approved the exit.',
      metrics:[('Status',_status(r['target'])),('Effective date',_s(r['effectiveDate'])),('Fee dues',_money(financial,'feeMinor')),('Material dues',_money(financial,'materialMinor')),('Advance remaining',_money(financial,'advanceMinor'))],
      headers:const ['Department','Decision','Evidence / note','Recorded by','Date'],
      rows:[for(final e in _departments.entries)[e.value,'Cleared',_s(_map(_checks[e.key])['note']),_s(_map(_checks[e.key])['by']),_s(_map(_checks[e.key])['date'])]],
      note:'Request: '+_s(r['operationId'])+' | Approved by: '+_s(r['reviewedBy'])+'\nOwner signature: __________________  School stamp: __________________'),branding:branding,registeredLogo:logo,authorization:authorization);
    if(_same)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:pdf,name:'Student exit clearance - '+widget.id)));
  });
  @override Widget build(BuildContext context){
    if(!_allowed(widget.role)||!_same)return const Scaffold(body:Center(child:Text('Clearance access denied.')));
    final c=_case,checks=_checks,b=_balances;
    final canCreate=_loaded&&!_pending&&!_validApproval&&(_owner||['active','archived'].contains(_data['currentStatus']));
    final all=_departments.keys.every((k)=>_map(checks[k])['cleared']==true);
    return Scaffold(appBar:AppBar(title:const Text('Student exit clearance'),actions:[IconButton(tooltip:'Refresh clearance',onPressed:_busy?null:()=>_run(_load),icon:const Icon(Icons.refresh))]),
      body:ListView(padding:const EdgeInsets.all(16),children:[
        Text(widget.name,style:Theme.of(context).textTheme.titleLarge),
        Text('Current status: '+_status(_data['currentStatus'])),
        if(_busy)const LinearProgressIndicator(),
        if(_error.isNotEmpty)Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        if(_loaded)...[
          Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Live financial clearance',style:Theme.of(context).textTheme.titleMedium),
            ListTile(contentPadding:EdgeInsets.zero,title:const Text('Outstanding fee bills'),trailing:Text(_money(b,'feeMinor'))),
            ListTile(contentPadding:EdgeInsets.zero,title:const Text('Outstanding material purchases'),trailing:Text(_money(b,'materialMinor'))),
            ListTile(contentPadding:EdgeInsets.zero,title:const Text('Unused student advance'),trailing:Text(_money(b,'advanceMinor'))),
            Text(_zero?'Financial balances cleared.':'Clear outstanding dues and settle unused advance before accounts sign-off and exit.'),
            if(_pending&&_owner&&b['feeMinor']==0&&b['materialMinor']==0&&(b['advanceMinor'] as num? ?? 0)>0)
              OutlinedButton.icon(onPressed:_busy?null:_refund,icon:const Icon(Icons.account_balance_wallet_outlined),label:const Text('Record advance refund')),
          ]))),
          Card(child:ListTile(leading:const Icon(Icons.menu_book_outlined),title:const Text('Live library clearance'),subtitle:Text(_libraryZero?'No outstanding digital library loans.':_library.isEmpty?'Library clearance not verified.':'${_library['outstandingCount']} outstanding loan(s). Return or resolve before approving.'))),
          if(c.isNotEmpty)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Requested status: '+_status(c['target']),style:Theme.of(context).textTheme.titleMedium),
            Text('Case: '+_s(c['state']).toUpperCase()+' · '+_s(c['requestedDate'])),
            Text('Confidential reason: '+_s(c['reason'])),
            if(c['disciplineId']!=null)SelectableText('Discipline case reference: '+_s(c['disciplineId'])),
            for(final e in _departments.entries)ListTile(contentPadding:EdgeInsets.zero,
              leading:Icon(_map(checks[e.key])['cleared']==true?Icons.check_circle_outline:_map(checks[e.key])['cleared']==false?Icons.error_outline:Icons.radio_button_unchecked),
              title:Text(e.value),subtitle:Text(checks[e.key]==null?'Pending':(_map(checks[e.key])['cleared']==true?'Cleared':'Blocked')+' · '+_s(_map(checks[e.key])['note'])+'\n'+_s(_map(checks[e.key])['by'])),
              trailing:_pending?TextButton(onPressed:_busy?null:()=>_review(e.key),child:const Text('Review')):null),
            if(c['reviewNote']!=null)Text('Owner review: '+_s(c['reviewNote'])),
            if(_pending&&_owner)Wrap(spacing:8,children:[
              OutlinedButton(onPressed:_busy?null:()=>_finalize(false),child:const Text('Reject request')),
              FilledButton(onPressed:_busy||!all||!_zero||!_libraryZero?null:()=>_finalize(true),child:const Text('Approve exit & change status')),
            ]),
            if(_validApproval)Wrap(spacing:8,children:[
              OutlinedButton.icon(onPressed:_busy?null:_print,icon:const Icon(Icons.print_outlined),label:const Text('Print clearance')),
              FilledButton.icon(onPressed:(widget.tenant!=null&&!SchoolTenantScope.certificateEnabled)||_busy||!_zero||!_libraryZero?null:_certificate,icon:const Icon(Icons.description_outlined),label:const Text('Leaving certificate')),
            ]),
          ]))),
          if(canCreate)FilledButton.icon(onPressed:_busy?null:_create,icon:const Icon(Icons.assignment_outlined),label:const Text('Start exit clearance')),
          if(_pending&&!_owner)const Text('Final approval is reserved for the owner.'),
        ],
      ]));
  }
}

class _ExitInput extends StatefulWidget{
  const _ExitInput({required this.title,required this.explanation,this.choices=const [],this.initial='',this.choiceLabel='',this.choiceText,this.reference=false});
  final String title,explanation,initial,choiceLabel;
  final List<String> choices;
  final String Function(String)? choiceText;
  final bool reference;
  @override State<_ExitInput> createState()=>_ExitInputState();
}
class _ExitInputState extends State<_ExitInput>{
  final _note=TextEditingController(),_reference=TextEditingController();
  late String _choice=widget.initial;
  bool _confirmed=false;
  @override void dispose(){_note.dispose();_reference.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(
    title:Text(widget.title),content:SizedBox(width:460,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(widget.explanation),const SizedBox(height:10),
      if(widget.choices.isNotEmpty)DropdownButtonFormField<String>(initialValue:_choice,decoration:InputDecoration(labelText:widget.choiceLabel),
        items:[for(final v in widget.choices)DropdownMenuItem(value:v,child:Text(widget.choiceText?.call(v)??v))],onChanged:(v)=>setState(()=>_choice=v??_choice)),
      if(widget.reference)TextField(controller:_reference,maxLength:1000,decoration:const InputDecoration(labelText:'Refund receipt / bank reference'),onChanged:(_)=>setState((){})),
      TextField(controller:_note,maxLength:1000,maxLines:3,decoration:const InputDecoration(labelText:'Reason / supporting evidence'),onChanged:(_)=>setState((){})),
      CheckboxListTile(contentPadding:EdgeInsets.zero,value:_confirmed,onChanged:(v)=>setState(()=>_confirmed=v??false),title:const Text('I confirm this recorded decision.')),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:!_confirmed||_note.text.trim().isEmpty||(widget.reference&&_reference.text.trim().isEmpty)?null:()=>Navigator.pop(context,{'choice':_choice,'note':_note.text.trim(),'reference':_reference.text.trim()}),child:const Text('Confirm'))]);
}
