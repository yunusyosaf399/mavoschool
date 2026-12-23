import 'dart:typed_data';
import '../data/admission_storage.dart';
import '../data/school_tenant_scope.dart';
import '../data/tenant_exam_member.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'school_responsive_layout.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../data/grade_policy.dart';
import '../data/grade_policy_repository.dart';
import '../data/school_repository.dart';
import '../data/school_errors.dart';
import '../data/staff_repository.dart';
import '../data/examination_repository.dart';
import '../data/dmc_print_documents.dart';
import '../data/authorization_storage.dart';
import 'authorization_settings_page.dart';
import 'student_avatar.dart';
import 'school_print_wizard.dart';

void _gradeMessage(BuildContext context,Object error){
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(error is String ? error : schoolErrorMessage(error))));
}
class GradePolicyPanel extends StatefulWidget{
  const GradePolicyPanel({super.key,required this.role,this.staffId='',this.repository,this.member});
  final TenantExamMember? member;
  final String role,staffId;
  final GradePolicyRepository? repository;
  @override State<GradePolicyPanel> createState()=>_GradePolicyPanelState();
}
class _GradePolicyPanelState extends State<GradePolicyPanel>{
  late final _repo=widget.repository??GradePolicyRepository();
  bool get _teacher=>widget.role=='teacher';
  bool get _editable=>const ['owner','principal'].contains(widget.role);
  late Future<(List<SchoolClass>,List<QueryDocumentSnapshot<Map<String,dynamic>>>,Map<String,Map<String,dynamic>>)> _data=_load();
  bool _busy=false;
  Future<(List<SchoolClass>,List<QueryDocumentSnapshot<Map<String,dynamic>>>,Map<String,Map<String,dynamic>>)> _load()async{
    if(_teacher&&widget.member!=null){
      final items=await widget.member!.list('examTeacherPolicies');
      return ([for(final a in items)SchoolClass(id:a['classId'] as String,name:(a['className']??a['classId']).toString(),section:'',active:true)],<QueryDocumentSnapshot<Map<String,dynamic>>>[],{for(final a in items)if(a['policy'] is Map)(a['classId'] as String):a});
    }
    if(_teacher){
      final assignments=await StaffRepository().watchAssignmentsForStaff(widget.staffId).first.timeout(const Duration(seconds:20));
      final classes=<SchoolClass>[];
      final mapped=<String,Map<String,dynamic>>{};
      for(final id in assignments.where((a)=>a.active).map((a)=>a.classId).toSet()){
        final a=assignments.firstWhere((a)=>a.classId==id);
        classes.add(SchoolClass(id:id,name:a.className.isEmpty?id:a.className,section:'',active:true));
        final policy=await _repo.assigned(id);
        if(policy!=null)mapped[id]=policy;
      }
      return (classes,<QueryDocumentSnapshot<Map<String,dynamic>>>[],mapped);
    }
    // Start independent server reads together, but retain their types and
    // name the failed read so a blank or generic error is diagnosable.
    Future<T> read<T>(String label,Future<T> Function() action)async{
      try{return await action();}catch(e){throw StateError(label+': '+schoolErrorMessage(e));}
    }
    final results=await Future.wait<Object>([
      read('Classes',_repo.classes),
      read('Saved policies',_repo.policies),
      read('Class policy assignments',_repo.assignments),
    ]);
    return (results[0] as List<SchoolClass>,results[1] as List<QueryDocumentSnapshot<Map<String,dynamic>>>,results[2] as Map<String,Map<String,dynamic>>);
  }
  void _refresh()=>setState(()=>_data=_load());
  Future<List<String>?> _chooseClasses(List<SchoolClass> classes,{bool allowUnassigned=false})async{
    final chosen=<String>{};
    return showDialog<List<String>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,change)=>AlertDialog(
      scrollable:true,title:const Text('Assign policy to classes'),content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('A class has exactly one assigned policy. This replaces its previous policy for future DMCs; issued cards remain unchanged.'),
        CheckboxListTile(value:classes.isNotEmpty&&chosen.length==classes.length,title:const Text('All active classes'),onChanged:(v)=>change((){chosen.clear();if(v==true)chosen.addAll(classes.map((c)=>c.id));})),
        for(final c in classes)CheckboxListTile(dense:true,value:chosen.contains(c.id),title:Text(c.label),onChanged:(v)=>change((){if(v==true){chosen.add(c.id);}else{chosen.remove(c.id);}})),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),if(allowUnassigned)TextButton(onPressed:()=>Navigator.pop(ctx,<String>[]),child:const Text('Save unassigned')),FilledButton(onPressed:chosen.isEmpty?null:()=>Navigator.pop(ctx,chosen.toList()),child:const Text('Assign'))])));
  }
  Future<void> _save(Future<void> Function() work)async{
    setState(()=>_busy=true);
    try{await work();if(mounted)_refresh();}
    catch(e){if(mounted)_gradeMessage(context,e);}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _new(List<SchoolClass> classes)async{
    final policy=await showDialog<GradePolicy>(context:context,builder:(_)=>const _GradePolicyEditor());
    if(!mounted||policy==null)return;
    final selected=await _chooseClasses(classes,allowUnassigned:true);
    if(!mounted||selected==null)return;
    await _save(()=>_repo.create(policy,selected));
  }
  Widget _storedPolicyDetails(dynamic raw){
    try{
      return _policyDetails(GradePolicy.fromData(gradeMap(raw)));
    }on FormatException catch(e){
      return Text('Saved policy is invalid: '+e.message,style:TextStyle(color:Theme.of(context).colorScheme.error));
    }catch(_){
      return Text('Saved policy could not be read. Create or assign a valid policy.',style:TextStyle(color:Theme.of(context).colorScheme.error));
    }
  }
  GradePolicy? _readPolicy(dynamic raw){
    try{return GradePolicy.fromData(gradeMap(raw));}catch(_){return null;}
  }
  Widget _policyDetails(GradePolicy policy)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    for(final e in policy.weights.entries.where((e)=>e.value>0))Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Row(children:[Expanded(child:Text(gradeComponents[e.key]!,style:const TextStyle(fontSize:12))),Text(e.value.toString()+'%')])),
    const Divider(),
    Wrap(spacing:8,runSpacing:4,children:[for(var i=0;i<gradeLabels.length;i++)Chip(label:Text(gradeLabels[i]+' ≥ '+policy.thresholds[i].toString()+'%',style:const TextStyle(fontSize:11)),visualDensity:VisualDensity.compact)]),
  ]);
  @override Widget build(BuildContext context)=>FutureBuilder(future:_data,builder:(context,s){
    if(widget.member!=null&&FirebaseAuth.instance.currentUser?.uid!=widget.member!.accountUid)return const Center(child:Text('School session changed.'));
    if(s.connectionState==ConnectionState.waiting)return const Center(child:Column(mainAxisSize:MainAxisSize.min,children:[CircularProgressIndicator(),SizedBox(height:12),Text('Loading grade policies…')]));
    if(s.hasError||!s.hasData)return Center(child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,children:[
      const Text('Could not load Grade Policy'),
      const SizedBox(height:8),
      SelectableText(s.error==null?'No policy data was returned.':schoolErrorMessage(s.error!),textAlign:TextAlign.center),
      TextButton(onPressed:_refresh,child:const Text('Retry')),
    ])));
    final (classes,policies,assigned)=s.data!;
    return ListView(padding:const EdgeInsets.all(14),children:[
      Row(children:[Expanded(child:Text('Grade policies',style:Theme.of(context).textTheme.titleLarge)),IconButton(onPressed:_busy?null:_refresh,icon:const Icon(Icons.refresh),tooltip:'Refresh'),if(_editable)FilledButton.icon(onPressed:_busy?null:()=>_new(classes),icon:const Icon(Icons.add,size:18),label:const Text('New policy'))]),
      const Text('Each class has one assigned policy. Weights total 100%. Issued DMCs keep their original policy.'),
      if(_busy)const LinearProgressIndicator(),
      const SizedBox(height:12),
      Text('Assigned classes',style:Theme.of(context).textTheme.titleMedium),
      if(classes.isEmpty)const Text('No active classes available.'),
      for(final c in classes)Card(child:ExpansionTile(title:Text(c.label),subtitle:Text(assigned[c.id]==null?'No policy assigned':gradeText(gradeMap(assigned[c.id]!['policy'])['name'])),children:[
        if(assigned[c.id]!=null)Padding(padding:const EdgeInsets.all(14),child:_storedPolicyDetails(assigned[c.id]!['policy'])),
      ])),
      if(!_teacher)...[
        const SizedBox(height:12),Text('Saved policy library',style:Theme.of(context).textTheme.titleMedium),
        if(policies.isEmpty)const Text('Create your first policy and assign it to a class.'),
        for(final d in policies)Card(child:ExpansionTile(title:Text(gradeText(gradeMap(d.data()['policy'])['name'])),subtitle:Text(assigned.values.where((a)=>a['policyId']==d.id).length.toString()+' assigned classes'),children:[
          Padding(padding:const EdgeInsets.all(14),child:_storedPolicyDetails(d.data()['policy'])),
          if(_editable)Padding(padding:const EdgeInsets.all(8),child:OutlinedButton(onPressed:_busy?null:()async{
            final policy=_readPolicy(d.data()['policy']);if(policy==null){_gradeMessage(context,'This saved policy is invalid. Create a valid policy first.');return;}
            final chosen=await _chooseClasses(classes);if(chosen==null||!mounted)return;
            await _save(()=>_repo.assign(d.id,policy,chosen));
          },child:const Text('Assign / replace class policy'))),
        ])),
      ],
    ]);
  });
}
class TeacherGradePolicyPage extends StatelessWidget{
  const TeacherGradePolicyPage({super.key,required this.staffId,this.member});
  final TenantExamMember? member;
  final String staffId;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Grade Policy')),body:GradePolicyPanel(role:'teacher',staffId:staffId,member:member));
}
class _GradePolicyEditor extends StatefulWidget{
  const _GradePolicyEditor();
  @override State<_GradePolicyEditor> createState()=>_GradePolicyEditorState();
}
class _GradePolicyEditorState extends State<_GradePolicyEditor>{
  final _name=TextEditingController(text:'Term result policy');
  final _weights={for(final e in defaultGradeWeights.entries)e.key:TextEditingController(text:e.value.toString())};
  final _bands=defaultGradeThresholds.map((v)=>TextEditingController(text:v.toString())).toList();
  GradePolicy get _policy=>GradePolicy(name:_name.text.trim(),weights:{for(final e in _weights.entries)e.key:int.tryParse(e.value.text)??-1},thresholds:_bands.map((c)=>int.tryParse(c.text)??-1).toList());
  @override void dispose(){for(final c in [_name,..._weights.values,..._bands])c.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final p=_policy,error=p.problem,total=p.weights.values.fold<int>(0,(n,v)=>n+v);
    return AlertDialog(scrollable:true,title:const Text('Create Grade Policy'),content:SizedBox(width:520,child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:_name,maxLength:80,decoration:const InputDecoration(labelText:'Policy name'),onChanged:(_)=>setState((){})),
      Text('Weights: '+total.toString()+' / 100%',style:TextStyle(fontWeight:FontWeight.w700,color:total==100?null:Theme.of(context).colorScheme.error)),
      const Text('Use selected term for any individual term, or allocate separate first/mid/final term weights for cumulative grading.'),
      for(final e in _weights.entries)Padding(padding:const EdgeInsets.symmetric(vertical:4),child:TextField(controller:e.value,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:gradeComponents[e.key],suffixText:'%',isDense:true),onChanged:(_)=>setState((){}))),
      const Divider(),const Text('Minimum percentage for each grade'),
      Wrap(spacing:8,runSpacing:8,children:[for(var i=0;i<_bands.length;i++)SizedBox(width:100,child:TextField(controller:_bands[i],enabled:i!=5,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:gradeLabels[i],suffixText:'%',isDense:true),onChanged:(_)=>setState((){})))]),
      if(error!=null)Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:error==null?()=>Navigator.pop(context,p):null,child:const Text('Save policy'))]);
  }
}

class DmcPanel extends StatefulWidget{
  const DmcPanel({super.key,required this.role,this.repository,this.studentId=''});
  final String role,studentId;
  final GradePolicyRepository? repository;
  @override State<DmcPanel> createState()=>_DmcPanelState();
}
class _DmcPanelState extends State<DmcPanel>{
  late final _repo=widget.repository??GradePolicyRepository();
  late Future<(List<SchoolClass>,List<QueryDocumentSnapshot<Map<String,dynamic>>>)> _options=_loadOptions();
  String? _cycle,_classId;
  String _start='',_end='',_query='';
  DmcContext? _preview;
  final _picked=<String>{};
  bool _busy=false;
  String _progress='';
  bool get _allowed=>const ['owner','principal'].contains(widget.role);
  Future<(List<SchoolClass>,List<QueryDocumentSnapshot<Map<String,dynamic>>>)> _loadOptions()async{
    final classes=await _repo.classes(),cycles=await _repo.cycles();
    cycles.sort((a,b)=>gradeText(b.data()['endDate']).compareTo(gradeText(a.data()['endDate'])));
    return (classes,cycles);
  }
  void _clear(){_preview=null;_picked.clear();}
  Future<void> _date(bool start)async{
    final selected=DateTime.tryParse(start?_start:_end)??DateTime.now();
    final d=await showDatePicker(context:context,initialDate:selected,firstDate:DateTime(2000),lastDate:DateTime(2101));
    if(d==null||!mounted)return;
    setState((){if(start){_start=examDateKey(d);}else{_end=examDateKey(d);}_clear();});
  }
  Future<void> _load(String className,{bool preserve=false})async{
    if(_busy||_cycle==null||_classId==null)return;
    setState((){_busy=true;_progress='Loading marks and policy…';if(!preserve)_clear();});
    try{
      final contextData=await _repo.load(cycleId:_cycle!,classId:_classId!,className:className,start:_start,end:_end);
      if(mounted)setState(()=>_preview=contextData);
    }catch(e){if(mounted)_gradeMessage(context,e);}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _manual(DmcContext ctx,DmcRosterStudent s)async{
    final keys=['homework','assignment','activities'].where((k)=>ctx.policy.weights[k]!>0).toList();
    if(keys.isEmpty)return;
    final result=await showDialog<Map<String,dynamic>>(context:context,builder:(_)=>_ComponentEditor(ctx:ctx,student:s,keys:keys));
    if(!mounted||result==null)return;
    setState(()=>_busy=true);
    try{await _repo.saveManual(ctx,s.id,result);if(mounted)setState(()=>_preview=ctx.withManual(s.id,result));}
    catch(e){if(mounted)_gradeMessage(context,e);}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _print(DmcContext ctx,List<DmcRosterStudent> selected,{bool reprint=false})async{
    if(_busy||selected.isEmpty||!_allowed)return;
    
    final missing=selected.where((s)=>ctx.missing(s.id).isNotEmpty).toList();
    if(missing.isNotEmpty){_gradeMessage(context,'Missing required scores for '+missing.first.name+'. Complete the preview first.');return;}
    final confirmed=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(reprint?'Reprint issued DMC?':'Issue result cards?'),content:Text(selected.length.toString()+' student(s). Each new card receives a permanent examination-specific serial and frozen grade calculation. Previously issued marks and serials remain unchanged; registered-school cards retain their issued details.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Generate PDF'))]));
    if(confirmed!=true||!mounted||_busy)return;
    setState((){_busy=true;_progress='Selecting signature…';});
    final cards=<Map<String,dynamic>>[];
    var stage='Signature selection';
    try{
      final tenant=_repo.tenant;
      SchoolTenantScope? verified;
      if(tenant!=null){verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(verified.uid!=tenant.uid)throw StateError('School session changed.');}
      if(!mounted)return;
      final authorization=await chooseDocumentAuthorization(context,title:'DMC — Principal signature',allowBadge:false,signatureRole:'Principal',tenant:verified);
      if(authorization==null||!mounted)return;
      final controllerAuthorization=await chooseDocumentAuthorization(context,title:'DMC — Controller of Examination signature',allowBadge:false,signatureRole:'Controller of Examination',tenant:verified);
      if(controllerAuthorization==null||!mounted)return;
      void checkSigning(){
        _repo.checkSession();
        if(tenant==null&&(!authorization.isEmpty||!controllerAuthorization.isEmpty)&&!AuthorizationStorage.canApply)throw StateError('Owner authorization is no longer available.');
      }
      checkSigning();
      stage='Certificate issuance';
      setState(()=>_progress='Issuing result cards…');
      for(final student in selected){
        if(!mounted)return;
        checkSigning();
        final card=await _repo.issue(ctx,student);
        cards.add(card);
        if(mounted)setState(()=>_progress='Issued '+cards.length.toString()+' / '+selected.length.toString());
      }
      if(mounted)setState(()=>_preview=ctx.withCards(cards));
      stage='PDF generation';
      if(mounted)setState(()=>_progress='Preparing PDF…');
      for(var i=0;i<cards.length;i+=100){
        stage='PDF generation';
        final part=cards.skip(i).take(100).toList();
        final photos=<String,Uint8List>{};
        Uint8List? logo;
        if(tenant!=null){final current=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(current.uid!=tenant.uid)throw StateError('School session changed.');final storage=AdmissionStorage(tenant:current);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
        final storage=AdmissionStorage(tenant:verified);
        if(storage.configured){
          try{
            for(var j=0;j<part.length;j+=5){
              await Future.wait(part.skip(j).take(5).map((card)async{
                final id=gradeText(card['studentId']),path=gradeText(card['photoPath']);
                try{
                  final Uint8List photo;
                  if(tenant!=null){if(!path.startsWith('schools/${tenant.schoolId}/student-photos/$id/'))return;photo=await storage.downloadFile(path);}
                  else if(path.startsWith('student-photos/$id/')){
                    photo=await storage.downloadFile(path);
                  }else{
                    photo=await storage.downloadStudentPhoto(id);
                  }
                  if(photo.isNotEmpty)photos[gradeText(card['serial'])]=photo;
                }catch(_){/* Private photo unavailable: render a placeholder. */}
              }));
            }
          }finally{storage.close();}
        }else{storage.close();}
        checkSigning();
        final bytes=await DmcPrintDocuments.build(part,photos:photos,authorization:authorization,controllerAuthorization:controllerAuthorization,registeredSchool:tenant!=null,registeredLogo:logo);
        if(!mounted)return;
        checkSigning();
        stage='Print preview';
        await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'DMC '+ctx.title+' '+ctx.className+(cards.length>100?' · Part '+(i~/100+1).toString():''))));
      }
    }catch(e){if(mounted)_gradeMessage(context,stage+' failed. Issued '+cards.length.toString()+' of '+selected.length.toString()+'. '+schoolErrorMessage(e)+' Reload the preview to recover any issued cards.');}
    finally{if(mounted)setState((){_busy=false;_preview=ctx.withCards(cards);});}
  }
  Future<void> _studentPreview(DmcContext ctx,DmcRosterStudent s)async{
    final missing=ctx.missing(s.id);
    final card=ctx.cards[s.id]??(missing.isEmpty?ctx.snapshot(s):null);
    await showDialog<void>(context:context,builder:(c)=>AlertDialog(scrollable:true,title:Text(studentListName(s.name,s.guardian)),content:SizedBox(width:560,child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
      if(card==null)...[const Text('Missing required marks:',style:TextStyle(fontWeight:FontWeight.w700)),for(final m in missing)Text(m)]
      else...[
        Text('Policy: '+gradeText(gradeMap(card['policy'])['name'])),
        Text('Serial: '+(ctx.cards.containsKey(s.id)?gradeText(card['serial']):'Assigned on issue')),
        SchoolHorizontalTable(child:DataTable(columnSpacing:12,columns:const [DataColumn(label:Text('Subject')),DataColumn(label:Text('Actual')),DataColumn(label:Text('Weighted /100')),DataColumn(label:Text('Grade'))],rows:[
          for(final row in (card['subjects'] as List).map(gradeMap))DataRow(cells:[DataCell(Text(gradeText(row['subject']))),DataCell(Text(gradeText(gradeMap(row['actual'])['obtained'])+'/'+gradeText(gradeMap(row['actual'])['maximum']))),DataCell(Text(gradeText(row['calculated']))),DataCell(Text(gradeText(row['grade'])))]),
        ])),
        Text('Overall: '+gradeText(card['percentage'])+'% · '+gradeText(card['grade'])),
      ],
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Close'))]));
  }
  @override Widget build(BuildContext context){
    if(!_allowed)return const Center(child:Text('Only the owner or authorized principal may issue DMCs.'));
    return FutureBuilder(future:_options,builder:(context,s){
      if(s.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
      if(s.hasError)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[Text(schoolErrorMessage(s.error!)),TextButton(onPressed:()=>setState(()=>_options=_loadOptions()),child:const Text('Retry'))]));
      final (classes,cycles)=s.data!;
      final chosen=cycles.where((d)=>d.id==_cycle).firstOrNull;
      final classIds=examStrings(chosen?.data()['classIds']);
      final available=classIds.map((id)=>(id,classes.where((c)=>c.id==id).firstOrNull?.label??studentClassLabel(id))).toList();
      final className=available.where((c)=>c.$1==_classId).firstOrNull?.$2??'';
      final ctx=_preview;
      final scoped=ctx?.roster.where((s)=>widget.studentId.isEmpty||s.id==widget.studentId).toList()??<DmcRosterStudent>[];
      final shown=scoped.where((s)=>[s.name,s.guardian,s.id,s.roll].join(' ').toLowerCase().contains(_query)).toList();
      return Column(children:[
        Expanded(child:ListView(padding:const EdgeInsets.all(12),children:[
          Row(children:[Expanded(child:Text('Detailed Marks Certificates',style:Theme.of(context).textTheme.titleLarge)),IconButton(onPressed:_busy?null:()=>setState((){_options=_loadOptions();_cycle=null;_classId=null;_clear();}),icon:const Icon(Icons.refresh),tooltip:'Refresh examinations')]),
          const Text('Select a closed term and class. Preview, issue and reprint individual or batch DMCs.'),
          const SizedBox(height:8),
          DropdownButtonFormField<String>(key:ValueKey(_cycle),initialValue:chosen?.id,isExpanded:true,decoration:const InputDecoration(labelText:'Declared examination'),items:[for(final d in cycles)DropdownMenuItem(value:d.id,child:Text(gradeText(d.data()['title'])+' · '+gradeText(d.data()['academicYear']),overflow:TextOverflow.ellipsis))],onChanged:_busy?null:(v)=>setState((){
            _cycle=v;_classId=null;_clear();final d=cycles.firstWhere((d)=>d.id==v).data();_start=gradeText(d['startDate']);_end=gradeText(d['endDate']);
          })),
          const SizedBox(height:8),
          DropdownButtonFormField<String>(key:ValueKey(_cycle.toString()+(_classId??'')),initialValue:available.any((c)=>c.$1==_classId)?_classId:null,isExpanded:true,decoration:const InputDecoration(labelText:'Class & section'),items:[for(final c in available)DropdownMenuItem(value:c.$1,child:Text(c.$2))],onChanged:_busy?null:(v)=>setState((){_classId=v;_clear();})),
          const SizedBox(height:8),const Text('Activity period for attendance and class tests (inclusive). Choose the actual teaching term dates.'),
          Wrap(spacing:8,runSpacing:4,children:[OutlinedButton.icon(onPressed:_busy||_cycle==null?null:()=>_date(true),icon:const Icon(Icons.calendar_today,size:16),label:Text('From '+_start)),OutlinedButton.icon(onPressed:_busy||_cycle==null?null:()=>_date(false),icon:const Icon(Icons.calendar_today,size:16),label:Text('To '+_end)),FilledButton.tonalIcon(onPressed:_busy||className.isEmpty?null:()=>_load(className),icon:const Icon(Icons.preview_outlined),label:const Text('Load preview'))]),
          if(_busy)...[const LinearProgressIndicator(),Text(_progress)],
          if(ctx!=null)...[
            if(scoped.isEmpty)const Text('This student was not on the selected examination roster.'),
            const Divider(),Text(ctx.policy.name+' · '+ctx.subjects.length.toString()+' subjects · '+ctx.roster.length.toString()+' students'),
            Text('Issued: '+ctx.cards.length.toString()+' · Ready: '+ctx.roster.where((s)=>ctx.missing(s.id).isEmpty).length.toString()),
            TextField(decoration:const InputDecoration(labelText:'Search student or guardian',prefixIcon:Icon(Icons.search),isDense:true),onChanged:(v)=>setState(()=>_query=v.trim().toLowerCase())),
            Wrap(spacing:6,children:[TextButton(onPressed:_busy?null:()=>setState(()=>_picked.addAll(shown.map((s)=>s.id))),child:const Text('Select shown')),TextButton(onPressed:_busy?null:()=>setState(()=>_picked.clear()),child:const Text('Clear selection'))]),
            for(final student in shown)Card(child:ListTile(dense:true,leading:StudentAvatar(studentId:student.id,name:student.name,tenant:_repo.tenant),
              title:Text(studentListName(student.name,student.guardian),maxLines:2,overflow:TextOverflow.ellipsis),
              subtitle:Text(student.id+' · '+ctx.className+'\n'+(ctx.cards.containsKey(student.id)?'Issued · reprint available':ctx.missing(student.id).isEmpty?'Ready to issue':ctx.missing(student.id).length.toString()+' missing scores')),
              isThreeLine:true,onTap:_busy?null:()=>_studentPreview(ctx,student),
              trailing:Row(mainAxisSize:MainAxisSize.min,children:[
                if(!ctx.cards.containsKey(student.id)&&['homework','assignment','activities'].any((k)=>ctx.policy.weights[k]!>0))IconButton(tooltip:'Record activity scores',onPressed:_busy?null:()=>_manual(ctx,student),icon:const Icon(Icons.edit_note)),
                IconButton(tooltip:'Print this DMC',onPressed:_busy||ctx.missing(student.id).isNotEmpty?null:()=>_print(ctx,[student],reprint:ctx.cards.containsKey(student.id)),icon:const Icon(Icons.print_outlined)),
                Checkbox(value:_picked.contains(student.id),onChanged:_busy?null:(v)=>setState((){if(v==true){_picked.add(student.id);}else{_picked.remove(student.id);}})),
              ]))),
          ],
        ])),
        if(ctx!=null)SafeArea(top:false,child:Padding(padding:const EdgeInsets.all(12),child:Wrap(spacing:8,runSpacing:8,children:[
          FilledButton.icon(onPressed:_busy||_picked.isEmpty?null:()=>_print(ctx,scoped.where((s)=>_picked.contains(s.id)).toList()),icon:const Icon(Icons.picture_as_pdf_outlined),label:Text('Print selected ('+_picked.length.toString()+')')),
          if(widget.studentId.isEmpty)OutlinedButton.icon(onPressed:_busy?null:()=>_print(ctx,scoped),icon:const Icon(Icons.print),label:const Text('Print all students')),
        ]))),
      ]);
    });
  }
}
class _ComponentEditor extends StatefulWidget{
  const _ComponentEditor({required this.ctx,required this.student,required this.keys});
  final DmcContext ctx;final DmcRosterStudent student;final List<String> keys;
  @override State<_ComponentEditor> createState()=>_ComponentEditorState();
}
class _ComponentEditorState extends State<_ComponentEditor>{
  late final _fields={for(final subject in widget.ctx.subjects)subject.id:{
    for(final k in widget.keys)k:(
      TextEditingController(text:widget.ctx.components(widget.student.id,subject.id)[k]?.obtained.toString()??''),
      TextEditingController(text:widget.ctx.components(widget.student.id,subject.id)[k]?.maximum.toString()??''),
    )
  }};
  String? _error;
  @override void dispose(){for(final subject in _fields.values){for(final pair in subject.values){pair.$1.dispose();pair.$2.dispose();}}super.dispose();}
  void _save(){
    final prior=widget.ctx.manual[widget.student.id]??{},out=<String,dynamic>{};
    for(final subject in widget.ctx.subjects){
      final map=gradeMap(prior[subject.id]);
      for(final k in widget.keys){
        final pair=_fields[subject.id]![k]!,a=pair.$1.text.trim(),b=pair.$2.text.trim();
        if(a.isEmpty&&b.isEmpty){map.remove(k);continue;}
        final obtained=double.tryParse(a),maximum=double.tryParse(b);
        if(obtained==null||maximum==null||!GradeScore(obtained,maximum).valid){setState(()=>_error='Invalid score: '+subject.name+' · '+gradeComponents[k]!);return;}
        map[k]=GradeScore(obtained,maximum).toData();
      }
      if(map.isNotEmpty)out[subject.id]=map;
    }
    Navigator.pop(context,out);
  }
  @override Widget build(BuildContext context)=>AlertDialog(scrollable:true,title:Text('Activity scores · '+widget.student.name),content:SizedBox(width:560,child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
    const Text('Legacy aggregate fallback only where no graded activity exists. For graded homework, assignments or activities, enter individual scores in the classwork screen. Blank means missing, not zero.'),
    for(final subject in widget.ctx.subjects)...[
      const Divider(),Text(subject.name,style:const TextStyle(fontWeight:FontWeight.w700)),
      for(final k in widget.keys)Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(gradeComponents[k]!),Row(children:[
          Expanded(child:TextField(controller:_fields[subject.id]![k]!.$1,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Obtained',isDense:true))),
          const SizedBox(width:8),
          Expanded(child:TextField(controller:_fields[subject.id]![k]!.$2,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Maximum',isDense:true))),
        ]),
      ])),
    ],
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:_save,child:const Text('Save activity marks'))]);
}
