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
import '../data/finance_document_reports.dart';
import 'school_print_wizard.dart';
import 'student_exit_page.dart';

const _categories={'conduct':'Conduct','bullying':'Bullying / harassment','attendance':'Attendance','safety':'Safety','property':'School property','academic_integrity':'Academic integrity','other':'Other'};
const _events={'observation':'Observation','student_response':'Student response / opportunity to respond','guardian_contact':'Guardian contact / notice','parent_meeting':'Parent meeting','warning':'Warning','corrective_action':'Corrective action','follow_up':'Follow-up','review_evidence':'Reviewed evidence'};
const _states={'open':'Open / under review','unsubstantiated':'Not substantiated','resolved':'Resolved','dismissal_approved':'Dismissal authorized','dismissal_revoked':'Dismissal revoked'};
Map<String,dynamic> _map(Object? v)=>v is Map?Map<String,dynamic>.from(v):{};
String _s(Object? v)=>v?.toString()??'';
String _label(Map<String,String> labels,Object? value)=>labels[_s(value)]??_s(value);
String _today()=>DateTime.now().toUtc().add(const Duration(hours:5)).toIso8601String().substring(0,10);
bool _allowed(String role)=>role=='owner'||role=='principal';

class StudentDisciplinePage extends StatefulWidget{
  const StudentDisciplinePage({super.key,required this.role,this.studentId,this.studentName,this.tenant});
  final SchoolTenantScope? tenant;
  final String role;
  final String? studentId,studentName;
  @override State<StudentDisciplinePage> createState()=>_StudentDisciplinePageState();
}
class _StudentDisciplinePageState extends State<StudentDisciplinePage>{
  final _client=SchoolAdminClient();
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> values){
    final tenant=widget.tenant;
    if(tenant!=null&&(!SchoolTenantScope.studentExitEnabled||tenant.uid!=FirebaseAuth.instance.currentUser?.uid))throw StateError('School session or exit access unavailable.');
    return _client.request(action,values,tenant?.schoolId);
  }
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  final _rows=<Map<String,dynamic>>[];
  String _query='',_filter='',_cursor='',_error='';
  bool _busy=false,_loaded=false;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&(widget.tenant==null||(SchoolTenantScope.studentExitEnabled&&widget.tenant!.uid==_uid));
  @override void initState(){super.initState();if(_allowed(widget.role))_load(reset:true);}
  Future<void> _load({bool reset=false})async{
    if(!_same||_busy)return;
    setState((){_busy=true;_error='';});
    try{
      final r=await _request('disciplineList',{if(widget.studentId!=null)'studentId':widget.studentId,'cursor':reset?'':_cursor});
      if(_same)setState((){
        if(reset)_rows.clear();
        _rows.addAll((r['rows'] as List).map(_map));_cursor=_s(r['cursor']);_loaded=true;
      });
    }catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _open(String id)async{
    await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_DisciplineCasePage(id:id,role:widget.role,tenant:widget.tenant)));
    if(_same)await _load(reset:true);
  }
  Future<void> _create()async{
    String? id=widget.studentId;
    String name=widget.studentName??'';
    if(id==null){
      final student=await showDialog<StudentRecord>(context:context,builder:(_)=>_ChooseStudent(tenant:widget.tenant));
      if(student==null||!_same)return;
      id=student.id;name=student.fullName;
    }
    final r=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_DisciplineInput(title:'Record incident — '+name,options:_categories,
      explanation:'Record reported facts, not assumptions. A report is not a finding of misconduct.',dated:true,source:true,noteLabel:'Factual incident description'));
    if(r==null||!_same)return;
    final caseId=const Uuid().v4();
    setState((){_busy=true;_error='';});
    try{
      await _request('disciplineCreate',{'id':caseId,'studentId':id,'category':r['choice'],'incidentDate':r['date'],'report':r['note'],'source':r['source']});
      if(_same){setState(()=>_busy=false);await _open(caseId);}
    }catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context){
    if(!_allowed(widget.role)||!_same)return const Scaffold(body:Center(child:Text('Discipline access denied.')));
    final rows=_rows.where((r)=>(_filter.isEmpty||r['state']==_filter)&&[r['studentName'],r['admissionNo'],r['classId'],r['incidentDate'],_label(_categories,r['category']),_label(_states,r['state'])].join(' ').toLowerCase().contains(_query)).toList()
      ..sort((a,b)=>_s(b['incidentDate']).compareTo(_s(a['incidentDate'])));
    return Scaffold(appBar:AppBar(title:Text(widget.studentName==null?'Discipline management':'Behavioral history'),actions:[
      IconButton(tooltip:'Refresh cases',onPressed:_busy?null:()=>_load(reset:true),icon:const Icon(Icons.refresh))]),
      floatingActionButton:FloatingActionButton.extended(onPressed:_busy?null:_create,icon:const Icon(Icons.add),label:const Text('Record incident')),
      body:Column(children:[
        Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(widget.studentName!=null)Text(widget.studentName!,style:Theme.of(context).textTheme.titleLarge),
          const Text('Confidential · Owner and principal only. Reported incidents are not findings.'),
          const SizedBox(height:8),
          Column(children:[
            TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search loaded cases'),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase())),
            DropdownButton<String>(isExpanded:true,value:_filter,items:[const DropdownMenuItem(value:'',child:Text('All cases')),for(final e in _states.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v)=>setState(()=>_filter=v??'')),
          ]),
        ])),
        if(_busy)const LinearProgressIndicator(),
        if(_error.isNotEmpty)Padding(padding:const EdgeInsets.all(12),child:Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error))),
        Expanded(child:ListView(padding:const EdgeInsets.fromLTRB(12,0,12,88),children:[
          if(_loaded&&rows.isEmpty)const Center(child:Text('No matching incidents.')),
          for(final r in rows)Card(child:ListTile(leading:const Icon(Icons.assignment_outlined),
            title:Text(_s(r['studentName'])+' · '+_label(_categories,r['category'])),
            subtitle:Text(_s(r['admissionNo'])+' · '+_s(r['incidentDate'])+'\n'+_label(_states,r['state'])),
            trailing:const Icon(Icons.chevron_right),onTap:_busy?null:()=>_open(_s(r['id'])))),
          if(_cursor.isNotEmpty)TextButton(onPressed:_busy?null:()=>_load(),child:const Text('Load more')),
        ])),
      ]));
  }
}

class _ChooseStudent extends StatefulWidget{
  const _ChooseStudent({this.tenant});
  final SchoolTenantScope? tenant;
  @override State<_ChooseStudent> createState()=>_ChooseStudentState();
}
class _ChooseStudentState extends State<_ChooseStudent>{
  late final _students=SchoolRepository(tenant:widget.tenant).watchStudents();
  String _query='';
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Select admitted student'),content:SizedBox(width:520,height:440,child:Column(children:[
    TextField(autofocus:true,decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Student name, admission or roll number'),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase())),
    Expanded(child:StreamBuilder<List<StudentRecord>>(stream:_students,builder:(context,snapshot){
      if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final rows=snapshot.data!.where((s)=>!s.isDraft&&[s.fullName,s.admissionNo,s.rollNo].join(' ').toLowerCase().contains(_query)).toList();
      return ListView.builder(itemCount:rows.length,itemBuilder:(_,i)=>ListTile(title:Text(rows[i].fullName),subtitle:Text(rows[i].admissionNo),onTap:()=>Navigator.pop(context,rows[i])));
    })),
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel'))]);
}

class _DisciplineCasePage extends StatefulWidget{
  const _DisciplineCasePage({required this.id,required this.role,this.tenant});
  final SchoolTenantScope? tenant;
  final String id,role;
  @override State<_DisciplineCasePage> createState()=>_DisciplineCasePageState();
}
class _DisciplineCasePageState extends State<_DisciplineCasePage>{
  final _client=SchoolAdminClient();
  Future<Map<String,dynamic>> _request(String action,Map<String,dynamic> values){
    final tenant=widget.tenant;
    if(tenant!=null&&(!SchoolTenantScope.studentExitEnabled||tenant.uid!=FirebaseAuth.instance.currentUser?.uid))throw StateError('School session or exit access unavailable.');
    return _client.request(action,values,tenant?.schoolId);
  }
  final _uid=FirebaseAuth.instance.currentUser?.uid;
  Map<String,dynamic> _case={};
  String _error='';
  bool _busy=false;
  bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid&&(widget.tenant==null||(SchoolTenantScope.studentExitEnabled&&widget.tenant!.uid==_uid));
  bool get _owner=>widget.role=='owner';
  bool get _open=>_case['state']=='open';
  List<Map<String,dynamic>> get _history=>(_case['events'] as List? ?? const []).map(_map).toList();
  bool get _ready=>['student_response','review_evidence'].every((t)=>_history.any((e)=>e['type']==t))&&
    _history.any((e)=>['guardian_contact','parent_meeting'].contains(e['type']))&&_history.any((e)=>['warning','corrective_action'].contains(e['type']));
  @override void initState(){super.initState();if(_allowed(widget.role))_run(_load);}
  Future<void> _load()async{
    final r=await _request('disciplineGet',{'id':widget.id});
    if(_same)setState(()=>_case=_map(r['case']));
  }
  Future<void> _run(Future<void> Function() f)async{
    if(!_same||_busy)return;
    setState((){_busy=true;_error='';});
    try{await f();}catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _change(String action,Map<String,dynamic> values)=>_run(()async{
    final r=await _request(action,{'id':widget.id,'revision':_case['revision'],...values});
    if(_same)setState(()=>_case=_map(r['case']));
  });
  Future<void> _event()async{
    final r=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>const _DisciplineInput(title:'Record case activity',options:_events,dated:true,followUp:true,
      explanation:'Document actual communications, the student’s account, evidence and proportionate corrective measures. Do not include unnecessary third-party personal details.'));
    if(r!=null&&_same)await _change('disciplineAddEvent',{'eventId':const Uuid().v4(),'type':r['choice'],'date':r['date'],'note':r['note'],'followUpDate':r['followUp']});
  }
  Future<void> _decide()async{
    final r=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_DisciplineInput(title:'Formal case decision',
      options:{'unsubstantiated':_states['unsubstantiated']!,'resolved':_states['resolved']!,if(_owner&&_ready)'dismissal_approved':_states['dismissal_approved']!},
      explanation:'Confirm a fair review. Dismissal requires reviewed evidence, the student’s opportunity to respond, guardian contact and consideration of corrective measures. Authorization alone does not change enrollment.'));
    if(r!=null&&_same)await _change('disciplineDecide',{'outcome':r['choice'],'note':r['note'],'confirmed':true});
  }
  Future<void> _revoke()async{
    final r=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>const _DisciplineInput(title:'Revoke dismissal authorization',explanation:'Revocation blocks any pending dismissal exit from being finalized. Reject the pending exit clearance separately.'));
    if(r!=null&&_same)await _change('disciplineRevokeDismissal',{'note':r['note'],'confirmed':true});
  }
  Future<void> _exit()=>_run(()async{
    final id=_s(_case['studentId']);
    final current=await _request('studentExitGet',{'id':id});
    final existing=_map(current['case']);
    if(existing['state']=='pending'&&existing['disciplineId']!=widget.id)throw StateError('Another exit request is pending. Review or reject it first.');
    if(existing['state']!='pending'){
      await _request('studentExitCreate',{'id':id,'operationId':const Uuid().v4(),'target':'dismissed','expectedStatus':current['currentStatus'],'expectedChangeId':current['lastChangeId'],
        'disciplineId':widget.id,'reason':'Owner-approved discipline case '+widget.id});
    }
    if(_same)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>StudentExitPage(id:id,name:_s(_case['studentName']),role:widget.role,tenant:widget.tenant)));
    if(_same)await _load();
  });
  Future<void> _print()=>_run(()async{
    final tenant=widget.tenant;
    final branding=tenant==null?null:RegisteredPrintIdentity.fromData(await tenant.registeredIdentity());
    final storage=tenant==null?null:AdmissionStorage(tenant:tenant);
    Uint8List? logo;
    try{logo=await storage?.downloadSchoolLogoIfPresent();}finally{storage?.close();}
    if(!_same)return;
    if(tenant!=null)await _load();
    if(!_same)return;
    if(_case.isEmpty)return;
    var authorization=const AppliedAuthorization();
    if(tenant!=null){
      final selected=await chooseDocumentAuthorization(context,tenant:tenant,title:'Authorize this report');
      if(selected==null||!_same)return;
      authorization=selected;
      await _load();
      if(!_same)return;
      if(_case.isEmpty)return;
    }
    final c=_case;
    final pdf=await FinanceReportPdf.build(FinancePrintData(title:'Confidential discipline case report',subtitle:_s(c['studentName'])+' · '+_s(c['admissionNo']),
      intro:'Restricted internal record. Reported facts are not findings. '+_s(c['report'])+'\nReporting source: '+_s(c['source']),
      metrics:[('Category',_label(_categories,c['category'])),('Incident date',_s(c['incidentDate'])),('Outcome',_label(_states,c['state']))],
      headers:const ['Date','Activity','Recorded note','Officer','Follow-up'],
      rows:[for(final e in _history)[_s(e['date']),_label(_events,e['type']),_s(e['note']),_s(e['by']),_s(e['followUpDate'])]],
      note:'Decision: '+_s(c['decisionNote'])+'\nDecision by: '+_s(c['decidedBy'])+' · '+_s(c['decisionDate'])+'\nCase reference: '+widget.id+'\nRestricted copy — do not circulate to other students or families.',landscape:true,footerLabel:'Confidential | School administration',signatureLabel:'Reviewing officer'),branding:branding,registeredLogo:logo,authorization:authorization);
    if(_same)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:pdf,name:'Confidential discipline case '+widget.id)));
  });
  @override Widget build(BuildContext context){
    if(!_allowed(widget.role)||!_same)return const Scaffold(body:Center(child:Text('Discipline access denied.')));
    final c=_case,authorized=c['state']=='dismissal_approved'&&c['consumedBy']==null;
    return Scaffold(appBar:AppBar(title:const Text('Discipline case'),actions:[IconButton(tooltip:'Refresh',onPressed:_busy?null:()=>_run(_load),icon:const Icon(Icons.refresh))]),
      body:ListView(padding:const EdgeInsets.all(16),children:[
        if(_busy)const LinearProgressIndicator(),
        if(_error.isNotEmpty)Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        if(c.isNotEmpty)...[
          Text(_s(c['studentName']),style:Theme.of(context).textTheme.titleLarge),
          Text(_s(c['admissionNo'])+' · '+_label(_states,c['state'])),
          const Text('Confidential · Restricted to owner and principal'),
          Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(_label(_categories,c['category'])+' · '+_s(c['incidentDate']),style:Theme.of(context).textTheme.titleMedium),
            Text('Reported incident: '+_s(c['report'])),
            Text('Source: '+_s(c['source'])),
            Text('Recorded by: '+_s(c['createdBy'])),
            SelectableText('Case: '+widget.id),
          ]))),
          Text('Case history',style:Theme.of(context).textTheme.titleMedium),
          if(_history.isEmpty)const Text('No follow-up activities recorded.'),
          for(final e in _history)Card(child:ListTile(leading:const Icon(Icons.history),
            title:Text(_label(_events,e['type'])+' · '+_s(e['date'])),
            subtitle:Text(_s(e['note'])+'\nOfficer: '+_s(e['by'])+(e['followUpDate']==null?'':'\nFollow-up: '+_s(e['followUpDate']))))),
          if(_open)...[
            Wrap(spacing:8,runSpacing:8,children:[
              FilledButton.icon(onPressed:_busy?null:_event,icon:const Icon(Icons.add),label:const Text('Record activity')),
              OutlinedButton(onPressed:_busy?null:_decide,child:const Text('Review & decide')),
            ]),
            if(_owner&&!_ready)const Text('Dismissal authorization is unavailable until evidence review, student response, guardian contact and corrective measures are documented.'),
          ],
          if(c['decisionNote']!=null)Card(child:ListTile(title:Text(_label(_states,c['state'])),subtitle:Text(_s(c['decisionNote'])+'\nDecision by: '+_s(c['decidedBy'])+' · '+_s(c['decisionDate'])+(c['revocationNote']==null?'':'\nRevoked: '+_s(c['revocationNote']))))),
          if(c['consumedBy']!=null)Text('Used in approved exit clearance: '+_s(c['consumedBy'])),
          if(_owner&&authorized)Wrap(spacing:8,runSpacing:8,children:[
            FilledButton(onPressed:_busy?null:_exit,child:const Text('Start / open dismissal clearance')),
            OutlinedButton(onPressed:_busy?null:_revoke,child:const Text('Revoke authorization')),
          ]),
          OutlinedButton.icon(onPressed:_busy?null:_print,icon:const Icon(Icons.print_outlined),label:const Text('Print confidential case report')),
        ],
      ]));
  }
}

class _DisciplineInput extends StatefulWidget{
  const _DisciplineInput({required this.title,required this.explanation,this.options=const {},this.dated=false,this.source=false,this.followUp=false,this.noteLabel='Reason / supporting note'});
  final String title,explanation,noteLabel;
  final Map<String,String> options;
  final bool dated,source,followUp;
  @override State<_DisciplineInput> createState()=>_DisciplineInputState();
}
class _DisciplineInputState extends State<_DisciplineInput>{
  final _note=TextEditingController(),_source=TextEditingController(),_date=TextEditingController(text:_today()),_follow=TextEditingController();
  late String _choice=widget.options.isEmpty?'':widget.options.keys.first;
  bool _confirmed=false;
  @override void dispose(){_note.dispose();_source.dispose();_date.dispose();_follow.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:Text(widget.title),content:SizedBox(width:480,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(widget.explanation),const SizedBox(height:12),
    if(widget.options.isNotEmpty)DropdownButtonFormField<String>(initialValue:_choice,isExpanded:true,decoration:const InputDecoration(labelText:'Type / decision'),
      items:[for(final e in widget.options.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState(()=>_choice=v??_choice)),
    if(widget.dated)TextField(controller:_date,decoration:const InputDecoration(labelText:'School date (YYYY-MM-DD)')),
    if(widget.source)TextField(controller:_source,maxLength:1000,decoration:const InputDecoration(labelText:'Reporting source / reference'),onChanged:(_)=>setState((){})),
    TextField(controller:_note,maxLength:2000,maxLines:4,decoration:InputDecoration(labelText:widget.noteLabel),onChanged:(_)=>setState((){})),
    if(widget.followUp)TextField(controller:_follow,decoration:const InputDecoration(labelText:'Follow-up date (optional, YYYY-MM-DD)')),
    CheckboxListTile(contentPadding:EdgeInsets.zero,value:_confirmed,onChanged:(v)=>setState(()=>_confirmed=v??false),title:const Text('I confirm the information is accurate to the best of my knowledge.')),
  ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
    FilledButton(onPressed:!_confirmed||_note.text.trim().isEmpty||widget.source&&_source.text.trim().isEmpty?null:()=>Navigator.pop(context,{'choice':_choice,'note':_note.text.trim(),'source':_source.text.trim(),'date':_date.text.trim(),'followUp':_follow.text.trim()}),child:const Text('Save'))]);
}
