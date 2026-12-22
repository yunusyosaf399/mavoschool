import '../data/school_admin_client.dart';
import '../data/school_tenant_scope.dart';
import 'student_avatar.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../data/syllabus_repository.dart';
import 'package:flutter/material.dart';
import '../data/student_promotion_repository.dart';
import '../data/school_repository.dart';
import '../data/school_errors.dart';
import 'student_enrollment_history_page.dart';

class StudentPromotionPanel extends StatefulWidget {
  const StudentPromotionPanel({super.key,this.onChanged,this.onBusyChanged,this.openYearClosing=false,this.tenant});
  final SchoolTenantScope? tenant;
  final bool openYearClosing;
  final ValueChanged<bool>? onBusyChanged;
  final VoidCallback? onChanged;
  @override State<StudentPromotionPanel> createState()=>_StudentPromotionPanelState();
}
class _StudentPromotionPanelState extends State<StudentPromotionPanel>{
  late final _repo=StudentPromotionRepository(tenant:widget.tenant);
  late Future<(List<SchoolClass>,List<StudentRecord>)> _data=_repo.loadPlacement();
  String? _from,_to;
  late bool _closing=_repo.canCloseYear&&widget.openYearClosing;
  QueryDocumentSnapshot<SyllabusData>? get _sourceYear=>_sessions.where((r)=>r.data()['status']=='active').firstOrNull;
  QueryDocumentSnapshot<SyllabusData>? get _targetYear=>_sessions.where((r)=>r.data()['status']=='planning'&&syllabusYearKey(r.data()['title'])==syllabusYearKey(_year.text)).firstOrNull;
  final _year=TextEditingController();
  List<QueryDocumentSnapshot<SyllabusData>> _sessions=[];
  bool _sessionsReady=false;
  String? _sessionError;
  @override void initState(){super.initState();_loadSessions();}
  Future<void> _loadSessions()async{
    try{
      final tenant=widget.tenant;
      final List<QueryDocumentSnapshot<SyllabusData>> rows;
      if(tenant!=null){rows=await _repo.loadAcademicYears();}
      else{final repo=SyllabusRepository();rows=await repo.list(repo.years);}
      if(!mounted)return;
      setState((){
        _sessions=rows;
        _sessionsReady=true;_sessionError=null;
        final preferred=rows.where((r)=>r.data()['status']==(_closing?'planning':'active')&&StudentPromotionRepository.validYear(syllabusYearKey(r.data()['title']))).firstOrNull;
        _year.text=preferred==null?'':syllabusYearKey(preferred.data()['title']);
      });
    }catch(e){if(mounted)setState(()=>_sessionError=schoolErrorMessage(e));}
  }
  bool _eligible(StudentRecord s)=>!_closing||(_sourceYear!=null&&syllabusYearKey(s.academicYear)==syllabusYearKey(_sourceYear!.data()['title']));
  bool get _validSession=>_sessionsReady&&StudentPromotionRepository.validYear(_year.text.trim())&&
    (_closing?(_sourceYear!=null&&_targetYear!=null):(_sessions.isEmpty||_sessions.any((r)=>r.data()['status']=='active'&&syllabusYearKey(r.data()['title'])==syllabusYearKey(_year.text))));
  String _term='Annual',_search='';
  final _selected=<String>{};
  bool _busy=false;
  String _progress='';
  final _failures=<String>[];
  @override void dispose(){_year.dispose();super.dispose();}
  void _reload(){setState((){_data=_repo.loadPlacement();_selected.clear();});}
  Future<void> _promote(List<SchoolClass> classes,List<StudentRecord> students)async{
    if(!_repo.canPromote||(_closing&&!_repo.canCloseYear))return;
    final from=_from,to=_to,year=_year.text.trim(),term=_term;
    if(from==null||to==null||(!_closing&&from==to)||!_validSession||_selected.isEmpty)return;
    final picked=students.where((s)=>s.classId==from&&s.active&&!s.isDraft&&_eligible(s)&&_selected.contains(s.id)).toList();
    if(picked.isEmpty)return;
    final oldLabel=classes.firstWhere((c)=>c.id==from).label,newLabel=classes.firstWhere((c)=>c.id==to).label;
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(_closing&&from==to?'Confirm class repetition':'Confirm promotion'),
      content:Text('${_closing&&from==to?'Repeat':'Promote'} ${picked.length} student(s) from $oldLabel to $newLabel for $year · $term?\n\nExisting enrollment, attendance, fees and examination records will remain in history. No bills or payments will be generated.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(_closing&&from==to?'Repeat class':'Promote students'))],
    ));
    if(confirmed!=true||!mounted)return;
    setState((){_busy=true;_failures.clear();_progress='Preparing historical records…';});
    widget.onBusyChanged?.call(true);
    int done=0;
    try{
      final sourceId=_closing?_sourceYear?.id:null,targetId=_closing?_targetYear?.id:null;
      if(_closing&&(sourceId==null||targetId==null))throw StateError('Select the planned next session.');
      final List<QueryDocumentSnapshot<SyllabusData>> current;
      if(widget.tenant!=null){current=await _repo.loadAcademicYears();}
      else{final calendar=SyllabusRepository();current=await calendar.list(calendar.years);}
      if(current.isNotEmpty&&!current.any((r)=>r.data()['status']==(_closing?'planning':'active')&&syllabusYearKey(r.data()['title'])==syllabusYearKey(year))){
        throw StateError('The selected session is no longer active. Refresh the academic calendar.');
      }
      final work=_closing||widget.tenant!=null?<QueryDocumentSnapshot<Map<String,dynamic>>>[]:await _repo.loadClasswork(from);
      final op=_repo.operationId();
      for(final student in picked){
        if(!mounted)break;
        setState(()=>_progress='Processing ${done+_failures.length+1} of ${picked.length}: ${student.fullName}');
        try{
          await _repo.promote(studentId:student.id,fromClass:from,toClass:to,academicYear:year,term:term,operationId:op,classwork:work,sourceYearId:sourceId,targetYearId:targetId);
          done++;
          _selected.remove(student.id);
        }catch(e){_failures.add('${student.fullName}: ${schoolErrorMessage(e)}');}
      }
    }catch(e){_failures.add(schoolErrorMessage(e));}
    finally{
      if(mounted){
        setState((){_busy=false;_progress='$done of ${picked.length} placements completed. ${_failures.length} errors.';_data=_repo.loadPlacement();});
        widget.onBusyChanged?.call(false);
        if(done>0)widget.onChanged?.call();
      }
    }
  }
  bool get _graduationEnabled=>widget.tenant==null||(_repo.canCloseYear&&SchoolTenantScope.studentExitEnabled);
  Future<void> _graduation(List<StudentRecord> students)async{
    if(!_graduationEnabled)return;
    final source=_sourceYear;
    final picked=students.where((s)=>s.classId==_from&&_eligible(s)&&_selected.contains(s.id)).toList();
    if(source==null||picked.isEmpty)return;
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Request graduation clearance'),content:Text('Create graduation clearance requests for ${picked.length} selected students? Final Term results must be released. No student will graduate until departmental clearance and final owner approval.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Request clearance'))]));
    if(confirmed!=true||!mounted)return;
    setState((){_busy=true;_failures.clear();_progress='Requesting graduation clearance…';});
    widget.onBusyChanged?.call(true);
    var done=0;
    final op=_repo.operationId();
    try{
      for(final student in picked){
        if(!mounted)break;
        try{
          await SchoolAdminClient().request('studentExitCreate',{'id':student.id,'operationId':op,'target':'graduated','reason':'Academic year closing: '+syllabusYearKey(source.data()['title']),'expectedStatus':student.lifecycle,'expectedChangeId':student.lastStatusChangeId,'yearClosingSourceId':source.id},widget.tenant?.schoolId);
          done++;_selected.remove(student.id);
        }catch(e){_failures.add('${student.fullName}: ${schoolErrorMessage(e)}');}
      }
    }finally{
      if(mounted){setState((){_busy=false;_progress='$done graduation clearance requests created. ${_failures.length} errors.';});widget.onBusyChanged?.call(false);}
    }
  }
  Future<void> _closeYear()async{
    if(!_repo.canCloseYear)return;
    final source=_sourceYear,target=_targetYear;
    if(source==null||target==null)return;
    setState(()=>_busy=true);widget.onBusyChanged?.call(true);
    try{
      final report=await _repo.reviewYearClosing(sourceYearId:source.id,targetYearId:target.id);
      if(!mounted)return;
      final ready=report['ready']==true;
      final pending=(report['pending'] as List? ?? []);
      final unknown=(report['unknown'] as List? ?? []);
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,title:const Text('Academic year closing review'),content:SizedBox(width:520,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text("${report['sourceYear']} → ${report['targetYear']}"),
        Text("Next-year placement: ${report['moved']} · Former students: ${report['exited']}"),
        Text("Pending placements: ${report['pendingCount']} · Unclassified years: ${report['unknownCount']}"),
        Text("Open examination terms: ${report['openCycles']} · Saved drafts: ${report['draftCount']}"),
        if(pending.isNotEmpty||unknown.isNotEmpty)const Text('Students needing review (up to 100 per category):'),
        for(final item in [...pending,...unknown])Text("${item['name']} · ${item['id']} · ${item['academicYear']}"),
        if(ready)const Text('Finalize permanently archives the old session and activates the next session. Existing financial and academic records remain unchanged.')
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Close')),if(ready)FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Finalize year closing'))]));
      if(confirmed==true&&mounted){
        await _repo.reviewYearClosing(sourceYearId:source.id,targetYearId:target.id,finalize:true);
        if(mounted){setState((){_closing=false;_progress='Academic year closed and next session activated.';_selected.clear();});await _loadSessions();_reload();widget.onChanged?.call();}
      }
    }catch(e){if(mounted)setState(()=>_progress=schoolErrorMessage(e));}
    finally{if(mounted){setState(()=>_busy=false);widget.onBusyChanged?.call(false);}}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:FutureBuilder(
    future:_data,builder:(context,snapshot){
      if(snapshot.hasError)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
        Text(schoolErrorMessage(snapshot.error!)),TextButton(onPressed:_reload,child:const Text('Retry'))]));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final (classes,students)=snapshot.data!;
      final eligible=students.where((s)=>s.classId==_from&&_eligible(s)).toList();
      final shown=eligible.where((s)=>'${s.listName} ${s.admissionNo} ${s.rollNo}'.toLowerCase().contains(_search)).toList();
      final destinations=classes.where((c)=>c.active&&(_closing||c.id!=_from)).toList();
      final source=classes.any((c)=>c.id==_from)?_from:null;
      final dest=destinations.any((c)=>c.id==_to)?_to:null;
      return Column(children:[
        Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          if(widget.tenant!=null&&!_repo.canPromote)const Padding(padding:EdgeInsets.only(bottom:8),child:Text('School-scoped promotion preview. Placement changes remain disabled until deployment and integration testing.')),
          if(widget.tenant!=null&&_closing&&!_graduationEnabled)const Padding(padding:EdgeInsets.only(bottom:8),child:Text('Graduation clearance remains disabled until student exit and departmental clearance are connected.')),
          SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:const Text('Academic year closing'),subtitle:const Text('Final results, promotion, repetition and graduation clearance'),value:_closing,onChanged:!_repo.canCloseYear||_busy?null:(v)=>setState((){_closing=v;_term='Annual';_to=null;_selected.clear();final session=_sessions.where((r)=>r.data()['status']==(v?'planning':'active')).firstOrNull;_year.text=session==null?'':syllabusYearKey(session.data()['title']);})),
          if(_closing)Text('Closing session: ${_sourceYear?.data()['title']??'No active session'}'),
          LayoutBuilder(builder:(context,c){
            final fields=[
              DropdownButtonFormField<String>(key:ValueKey('promotion_from_$source'),initialValue:source,isExpanded:true,
                decoration:const InputDecoration(labelText:'Current class'),items:[for(final k in classes)DropdownMenuItem(value:k.id,child:Text(k.label,overflow:TextOverflow.ellipsis))],
                onChanged:_busy?null:(v)=>setState((){_from=v;_to=null;_selected.clear();})),
              DropdownButtonFormField<String>(key:ValueKey('promotion_to_${source}_$dest'),initialValue:dest,isExpanded:true,
                decoration:const InputDecoration(labelText:'Destination (same class = repeat)'),items:[for(final k in destinations)DropdownMenuItem(value:k.id,child:Text(k.label,overflow:TextOverflow.ellipsis))],
                onChanged:_busy?null:(v)=>setState(()=>_to=v)),
              if(!_closing&&_sessionsReady&&_sessions.isEmpty)
                TextField(controller:_year,enabled:!_busy,decoration:const InputDecoration(labelText:'New academic year',hintText:'2027–2028'),onChanged:(_)=>setState((){}))
              else DropdownButtonFormField<String>(
                key:ValueKey('session-${_year.text}'),initialValue:_validSession?_year.text:null,isExpanded:true,
                decoration:InputDecoration(labelText:_closing?'Planned next session':'Active academic session'),
                items:[for(final session in _sessions.where((r)=>r.data()['status']==(_closing?'planning':'active')&&StudentPromotionRepository.validYear(syllabusYearKey(r.data()['title']))))
                  DropdownMenuItem(value:syllabusYearKey(session.data()['title']),child:Text(syllabusText(session.data()['title']),overflow:TextOverflow.ellipsis))],
                onChanged:_busy||!_sessionsReady?null:(v)=>setState(()=>_year.text=v??'')),
              DropdownButtonFormField<String>(key:ValueKey('term-$_closing'),initialValue:_term,isExpanded:true,decoration:const InputDecoration(labelText:'Term'),
                items:[for(final s in const ['Annual','Term 1','Term 2','Term 3'])DropdownMenuItem(value:s,child:Text(s))],
                onChanged:_busy||_closing?null:(v)=>setState(()=>_term=v??'Annual')),
            ];
            final cols=c.maxWidth>=740?4:2;
            return Wrap(spacing:8,runSpacing:8,children:[for(final field in fields)SizedBox(width:(c.maxWidth-(cols-1)*8)/cols,child:field)]);
          }),
          if(!_sessionsReady)TextButton(onPressed:_busy?null:_loadSessions,child:Text(_sessionError==null?'Loading academic sessions…':'Retry loading academic sessions')),
          if(_sessionsReady&&_sessions.isNotEmpty&&!_validSession)Text(_closing?'Create the following year in Planning status in Syllabus & Planning.':'Activate a valid academic year in Syllabus & Planning before promoting.'),
          const SizedBox(height:8),
          TextField(enabled:!_busy,decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search students in current class',isDense:true),onChanged:(v)=>setState(()=>_search=v.toLowerCase().trim())),
          Row(children:[
            Checkbox(value:shown.isNotEmpty&&shown.every((s)=>_selected.contains(s.id)),onChanged:_busy||shown.isEmpty?null:(v)=>setState((){
              for(final s in shown){if(v==true){_selected.add(s.id);}else{_selected.remove(s.id);}}
            })),
            const Expanded(child:Text('Select all shown')),
            Text('${_selected.length} selected'),
          ]),
          if(_closing)Wrap(spacing:8,children:[TextButton(onPressed:_busy?null:_loadSessions,child:const Text('Refresh sessions')),OutlinedButton(onPressed:!_graduationEnabled||_busy||_selected.isEmpty||_sourceYear==null?null:()=>_graduation(students),child:const Text('Request graduation clearance')),OutlinedButton(onPressed:_busy||!_validSession?null:_closeYear,child:const Text('Review / finalize year closing'))]),
          if(_busy)const LinearProgressIndicator(),
          if(_progress.isNotEmpty)Text(_progress,maxLines:2),
          if(_failures.isNotEmpty)TextButton(onPressed:()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Promotion errors'),
            content:SizedBox(width:500,child:SingleChildScrollView(child:Text(_failures.join('\n\n')))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))])),child:const Text('View errors')),
        ])),
        const Divider(height:1),
        Expanded(child:shown.isEmpty?Center(child:Text(source==null?'Select a current class.':'No eligible students match.')):ListView.builder(
          itemCount:shown.length,itemBuilder:(context,i){
            final s=shown[i];return CheckboxListTile(value:_selected.contains(s.id),title:Text(s.listName,maxLines:2,overflow:TextOverflow.ellipsis),
              subtitle:Text(s.admissionNo+' · '+(classes.where((c)=>c.id==s.classId).firstOrNull?.label??studentClassLabel(s.classId))),secondary:IconButton(tooltip:'Enrollment history',onPressed:_busy?null:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>StudentEnrollmentHistoryPage(studentId:s.id,name:s.fullName,tenant:widget.tenant))),icon:StudentAvatar(studentId:s.id,name:s.fullName,photoPath:s.photoPath,tenant:widget.tenant)),
              onChanged:_busy?null:(v)=>setState((){if(v==true){_selected.add(s.id);}else{_selected.remove(s.id);}}));
          })),
        Padding(padding:const EdgeInsets.all(12),child:SizedBox(width:double.infinity,child:FilledButton.icon(
          onPressed:!_repo.canPromote||(_closing&&!_repo.canCloseYear)||_busy||source==null||dest==null||_selected.isEmpty||!_validSession?null:()=>_promote(classes,students),
          icon:const Icon(Icons.upgrade),label:Text(_busy?'Processing…':_closing&&source==dest?'Review class repetition (${_selected.length})':'Review promotion (${_selected.length})')))),
      ]);
    }));
}
