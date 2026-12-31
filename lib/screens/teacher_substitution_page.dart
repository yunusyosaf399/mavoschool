import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import '../data/syllabus_repository.dart';
import '../data/academic_timetable_repository.dart';
import '../data/teacher_substitution_repository.dart';
import '../data/staff_repository.dart';
import '../data/school_errors.dart';
import '../data/teacher_leave_repository.dart';
import 'teacher_leave_page.dart';
import '../data/tenant_teacher_timetable.dart';

class TeacherSubstitutionPage extends StatefulWidget{
  const TeacherSubstitutionPage({super.key,required this.yearId,required this.year,this.tenant});
  final SchoolTenantScope? tenant;
  final String yearId;final SyllabusData year;
  @override State<TeacherSubstitutionPage> createState()=>_TeacherSubstitutionPageState();
}
class _TeacherSubstitutionPageState extends State<TeacherSubstitutionPage>{
  late final _repo=SyllabusRepository(tenant:widget.tenant);
  late final _covers=TeacherSubstitutionRepository(_repo);
  late DateTime _date=_initial();
  TimetableSchedule? _schedule;
  int _revision=0,_dayRevision=0;
  bool _busy=false,_ready=false,_stale=false;
  String? _error;
  List<SyllabusData> _periods=[],_assigned=[];
  Map<String,StaffMember> _teachers={};
  Set<String> _absent={},_approved={};
  Map<String,Set<String>> _subjects={};
  Set<String> get _unavailable=>{..._absent,..._approved.where(_teachers.containsKey)};
  bool get _invalidCoverage=>_assigned.any((c)=>!_unavailable.contains(c['staffId'])||_unavailable.contains(c['substituteId']));
  DateTime get _start=>DateTime.parse(widget.year['start'] as String);
  DateTime get _end=>DateTime.parse(widget.year['end'] as String);
  DateTime _initial(){
    final now=DateTime.now().toUtc().add(const Duration(hours:5));
    final day=DateTime(now.year,now.month,now.day);
    return day.isBefore(_start)?_start:day.isAfter(_end)?_end:day;
  }
  String _name(String id)=>_teachers[id]?.fullName??id;
  @override void initState(){super.initState();_load();}
  Future<void> _load()async{
    if(_busy)return;
    setState((){_busy=true;_ready=false;_error=null;});
    try{
      final data=await _covers.load(widget.yearId,_date);
      final staff=await _repo.list(_repo.collection('staff'));
      final approved=await TeacherLeaveRepository(_repo).approved(syllabusDate(_date));
      final assignments=await _repo.list(_repo.collection('teacher_assignments'));
      final subjects=<String,Set<String>>{};
      for(final a in assignments.map(TeacherAssignment.fromSnapshot).where((a)=>a.active)){
        subjects.putIfAbsent(a.staffId,()=>{}).add(a.subject.trim().toLowerCase());
      }
      if(!mounted)return;
      setState((){
        _approved=approved;_subjects=subjects;
        _schedule=data.$1;_revision=data.$2;_periods=data.$3;
        final day=data.$4;
        _dayRevision=day['revision'] as int? ?? 0;
        _absent=(day['absent'] as List? ?? []).whereType<String>().toSet();
        _assigned=syllabusRows(day['covers']);
        _stale=_assigned.isNotEmpty&&(day['scheduleId']!=data.$1.id||day['timetableRevision']!=data.$2);
        _teachers={for(final s in staff.map(StaffMember.fromSnapshot))if(s.active&&s.isTeacher)s.id:s};
        _ready=true;
      });
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _save(Set<String> absent,List<SyllabusData> assigned)async{
    if(_busy||!_ready||_schedule==null)return;
    setState((){_busy=true;_error=null;});
    try{
      await _covers.save(widget.yearId,_date,_schedule!,_revision,_dayRevision,absent,assigned,expectedApproved:_approved);
      if(mounted){setState(()=>_busy=false);await _load();}
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _chooseDate()async{
    final picked=await showDatePicker(context:context,initialDate:_date,firstDate:_start,lastDate:_end);
    if(picked!=null&&mounted){setState(()=>_date=picked);await _load();}
  }
  Future<void> _editAbsence()async{
    final picked=Set<String>.of(_absent);
    final result=await showDialog<Set<String>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('Unavailable teachers'),content:SizedBox(width:480,height:420,child:ListView(children:[
        for(final e in _teachers.entries)CheckboxListTile(value:picked.contains(e.key)||_approved.contains(e.key),title:Text(e.value.fullName),
          subtitle:_approved.contains(e.key)?const Text('Approved leave'):null,
          onChanged:_approved.contains(e.key)?null:(v)=>refresh((){if(v==true){picked.add(e.key);}else{picked.remove(e.key);}})),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,picked),child:const Text('Save absence list'))])));
    if(result==null||!mounted)return;
    final unavailable={...result,..._approved};
    if(_assigned.any((c)=>!unavailable.contains(c['staffId'])||unavailable.contains(c['substituteId']))){
      setState(()=>_error='Remove affected substitute assignments before changing the absence list.');return;
    }
    await _save(result,_assigned);
  }
  Future<void> _assign(SyllabusData p)async{
    final ids=availableSubstitutes(period:p,teachers:_teachers.keys,absent:_unavailable,scheduled:_periods,covers:_assigned);
    if(ids.isEmpty){setState(()=>_error='No timetable-free teacher found for this period.');return;}
    final id=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Choose substitute'),content:SizedBox(width:440,height:350,child:ListView(children:[
        const Text('These teachers have no overlapping timetable period or saved cover. Confirm subject suitability and actual availability.'),
        for(final id in ids)ListTile(title:Text(_name(id)),subtitle:Text(_subjects[id]?.contains(syllabusText(p['subject']).trim().toLowerCase())==true?'Matching subject assignment':'Confirm subject suitability'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.pop(ctx,id)),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))]));
    if(id==null||!mounted)return;
    final row=<String,dynamic>{for(final k in ['periodId','staffId','classId','className','subject','startMinute','endMinute'])k:p[k],
      'substituteId':id};
    await _save(_absent,[..._assigned,row]);
  }
  Future<void> _suggest()async{
    final proposed=suggestSubstitutions(teachers:_teachers.keys,absent:_unavailable,scheduled:_periods,covers:_assigned,subjects:_subjects);
    if(proposed.isEmpty){setState(()=>_error='No additional subject-matched, timetable-free substitutes found.');return;}
    final remaining=_periods.where((p)=>_unavailable.contains(p['staffId'])&&![..._assigned,...proposed].any((c)=>c['periodId']==p['periodId'])).length;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Review suggested coverage'),
      content:SizedBox(width:500,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        Text('${proposed.length} suggested · $remaining still uncovered. Confirm actual availability before saving.'),
        for(final c in proposed)ListTile(title:Text(_label(c)),subtitle:Text(_name(c['substituteId'] as String))),
      ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Approve suggestions'))]));
    if(ok==true&&mounted)await _save(_absent,[..._assigned,...proposed]);
  }
  Future<void> _reviewLeave()async{
    await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>TeacherLeavePage(reviewer:true,initialDate:_date,tenantSchoolId:widget.tenant?.schoolId,accountUid:widget.tenant?.uid)));
    if(mounted)await _load();
  }
  String _label(SyllabusData p)=>syllabusText(p['className'])+' · '+syllabusText(p['subject'])+' · '+timetableClock(p['startMinute'] as int)+'–'+timetableClock(p['endMinute'] as int);
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Teacher substitutions'),actions:[
    IconButton(onPressed:_busy?null:_load,icon:const Icon(Icons.refresh),tooltip:'Refresh coverage'),
  ]),body:ListView(padding:const EdgeInsets.all(14),children:[
    OutlinedButton.icon(onPressed:_busy?null:_chooseDate,icon:const Icon(Icons.calendar_today),label:Text(syllabusDate(_date))),
    const Text('Approved teacher leave is included automatically. Suggestions prioritize matching subjects and lower scheduled workload. The regular timetable remains unchanged. Confirm actual availability and school closures.'),
    OutlinedButton.icon(onPressed:_busy?null:_reviewLeave,icon:const Icon(Icons.event_available_outlined),label:const Text('Review teacher leave')),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_ready)...[
      if(_stale)...[
        const Text('The timetable has changed. Existing coverage is stale; remove it before assigning new periods.'),
        OutlinedButton(onPressed:_busy?null:()=>_save(_absent,[]),child:const Text('Clear stale coverage')),
      ],
      if(_invalidCoverage&&!_stale)...[
        const Text('Approved leave or absence changed. Remove invalid coverage before assigning new periods.'),
        OutlinedButton(onPressed:_busy?null:()=>_save(_absent,_assigned.where((c)=>_unavailable.contains(c['staffId'])&&!_unavailable.contains(c['substituteId'])).toList()),child:const Text('Remove invalid coverage')),
      ],
      OutlinedButton.icon(onPressed:_busy||_stale||_invalidCoverage?null:_editAbsence,icon:const Icon(Icons.person_off_outlined),label:Text('Unavailable teachers (${_unavailable.length})')),
      for(final id in _unavailable)Text(_name(id)+(_approved.contains(id)?' · Approved leave':' · Manually unavailable')),
      FilledButton.icon(onPressed:_busy||_stale||_invalidCoverage?null:_suggest,icon:const Icon(Icons.auto_awesome),label:const Text('Suggest substitutes')),
      Text('Periods requiring coverage',style:Theme.of(context).textTheme.titleMedium),
      for(final p in _periods.where((p)=>_unavailable.contains(p['staffId'])))
        Card(child:ListTile(title:Text(_label(p)),subtitle:Text(_name(p['staffId'] as String)),
          trailing:_assigned.any((c)=>c['periodId']==p['periodId'])?const Icon(Icons.check_circle_outline):
            TextButton(onPressed:_busy||_stale||_invalidCoverage?null:()=>_assign(p),child:const Text('Assign')))),
      Text('Saved substitutions',style:Theme.of(context).textTheme.titleMedium),
      if(_assigned.isEmpty)const Text('No substitutions saved.'),
      for(final p in _assigned)Card(child:ListTile(title:Text(_label(p)),subtitle:Text('Substitute: '+_name(p['substituteId'] as String)),
        trailing:IconButton(tooltip:'Remove substitution',onPressed:_busy||_stale?null:()=>_save(_absent,_assigned.where((c)=>c['periodId']!=p['periodId']).toList()),icon:const Icon(Icons.close)))),
    ],
  ]));
}

/// Staff view is scoped by the signed-in linked teacher's ID. A stale
/// timetable version is labelled rather than treated as a current assignment.
class MySubstitutionsPage extends StatefulWidget{
  const MySubstitutionsPage({super.key,required this.yearId,required this.staffId,this.member});
  final TenantTeacherTimetable? member;
  final String yearId,staffId;
  @override State<MySubstitutionsPage> createState()=>_MySubstitutionsPageState();
}
class _MySubstitutionsPageState extends State<MySubstitutionsPage>{
  late final repo=SyllabusRepository();
  late final coverage=TeacherSubstitutionRepository(repo);
  late Future<(String?,int,List<SyllabusData>)> _future=_load();
  Future<(String?,int,List<SyllabusData>)> _load()async{
    final member=widget.member;
    if(member!=null){
      if(widget.staffId!=member.staffId)throw StateError('No verified teaching assignment.');
      final loaded=await member.load(yearId:widget.yearId,substitutions:true);
      return (loaded.schedule?.id,loaded.revision,loaded.items);
    }
    final active=await coverage.timetable.active(widget.yearId);
    final rev=active==null?-1:await coverage.timetable.revision(widget.yearId,schedule:active);
    final rows=await repo.list(coverage.notices(widget.yearId).where('substituteId',isEqualTo:widget.staffId));
    return (active?.id,rev,rows.map((r)=>r.data()).toList());
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('My substitutions'),actions:[
    IconButton(tooltip:'Refresh',onPressed:()=>setState(()=>_future=_load()),icon:const Icon(Icons.refresh)),
  ]),body:FutureBuilder<(String?,int,List<SyllabusData>)>(future:_future,builder:(context,snapshot){
    if(snapshot.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
    if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
    if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
    final data=snapshot.data!,rows=List<SyllabusData>.of(data.$3)..sort((a,b)=>syllabusText(b['date']).compareTo(syllabusText(a['date'])));
    return ListView(padding:const EdgeInsets.all(14),children:[
      const Text('If leave has been approved after coverage was assigned, contact the owner to confirm or update the assignment.'),
      if(rows.isEmpty)const Text('No substitute assignments.'),
      for(final row in rows)ListTile(title:Text(syllabusText(row['className'])+' · '+syllabusText(row['subject'])),
        subtitle:Text(syllabusText(row['date'])+' · '+timetableClock(row['startMinute'] as int)+'–'+timetableClock(row['endMinute'] as int)+
          (row['scheduleId']!=data.$1||row['timetableRevision']!=data.$2?' · Stale: confirm with school':''))),
    ]);
  }));
}
