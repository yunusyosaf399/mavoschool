import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/daily_lesson_repository.dart';
import '../data/school_errors.dart';
import '../data/tenant_teacher_syllabus.dart';

class DailyLessonPlanningPage extends StatefulWidget{
  const DailyLessonPlanningPage({super.key,this.repo,this.plan,required this.year,required this.admin,this.member,this.assignmentId='',this.memberPlan=const {}});
  final TenantTeacherSyllabus? member;
  final String assignmentId;
  final SyllabusData memberPlan;
  final SyllabusRepository? repo;final SyllabusRecord? plan;final SyllabusData year;final bool admin;
  @override State<DailyLessonPlanningPage> createState()=>_DailyLessonPlanningPageState();
}
class _DailyLessonPlanningPageState extends State<DailyLessonPlanningPage>{
  late final _lessons=DailyLessonRepository(widget.repo!);
  SyllabusData get _plan=>widget.member!=null?widget.memberPlan:widget.plan!.data()!;
  final _memberRows=<SyllabusData>[];
  List<SyllabusData> get _display=>widget.member!=null?_memberRows:_rows.map((r)=>{...r.data()!,'id':r.id}).toList();
  bool _ready=false;
  List<SyllabusRecord> _rows=[];
  bool _busy=false;String? _error;
  bool get _open=>widget.year['status']!='archived'&&_plan['published']==true&&(widget.member==null||_ready);
  List<SyllabusData> get _topics=>syllabusRows(_plan['topics']);
  @override void initState(){super.initState();_run(_load);}
  Future<void> _load()async{
    final member=widget.member;
    if(member!=null){
      _ready=false;_memberRows.clear();
      final d=await member.detail(syllabusText(widget.year['id']),widget.assignmentId);
      if(mounted)setState((){_memberRows.addAll(TenantTeacherSyllabus.rows(d['dailyLessons'])..sort((a,b)=>syllabusText(b['date']).compareTo(syllabusText(a['date']))));_ready=true;});
      return;
    }
    final rows=await widget.repo!.list(_lessons.plans(widget.plan!.reference));
    if(mounted)setState(()=>_rows=rows.cast<SyllabusRecord>()..sort((a,b)=>syllabusText(b.data()?['date']).compareTo(syllabusText(a.data()?['date']))));
  }
  Future<void> _run(Future<void> Function() work)async{
    if(_busy)return;
    setState((){_busy=true;_error=null;});
    try{await work();}catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _newPlan()async{
    final start=DateTime.parse(widget.year['start'] as String),end=DateTime.parse(widget.year['end'] as String);
    final now=DateTime.now().toUtc().add(const Duration(hours:5));
    DateTime date=DateTime(now.year,now.month,now.day);
    if(date.isBefore(start))date=start;if(date.isAfter(end))date=end;
    String? topic,problem;
    final objective=TextEditingController(),activities=TextEditingController(),homework=TextEditingController(),periods=TextEditingController(text:'1');
    SyllabusData data()=>{'date':syllabusDate(date),'topicId':topic??'',
      'topic':_topics.where((t)=>t['id']==topic).map((t)=>syllabusText(t['chapter'])+' — '+syllabusText(t['topic'])).firstOrNull??'',
      'objective':objective.text.trim(),'activities':activities.text.trim(),'homework':homework.text.trim(),'periods':int.tryParse(periods.text)};
    final saved=await showDialog<SyllabusData>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      scrollable:true,title:const Text('Plan daily lesson'),content:Column(mainAxisSize:MainAxisSize.min,children:[
        ListTile(contentPadding:EdgeInsets.zero,title:Text(syllabusDate(date)),trailing:const Icon(Icons.calendar_today),onTap:()async{
          final picked=await showDatePicker(context:ctx,initialDate:date,firstDate:start,lastDate:end);
          if(picked!=null&&ctx.mounted)refresh(()=>date=picked);
        }),
        DropdownButtonFormField<String>(initialValue:topic,isExpanded:true,decoration:const InputDecoration(labelText:'Syllabus topic'),
          items:[for(final t in _topics)DropdownMenuItem(value:syllabusText(t['id']),child:Text(syllabusText(t['topic']),overflow:TextOverflow.ellipsis))],
          onChanged:(v)=>refresh((){topic=v;if(v!=null)objective.text=syllabusText(_topics.firstWhere((t)=>t['id']==v)['objective']);})),
        TextField(controller:periods,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Planned periods')),
        TextField(controller:objective,maxLength:1000,maxLines:2,decoration:const InputDecoration(labelText:'Learning objectives')),
        TextField(controller:activities,maxLength:2000,maxLines:3,decoration:const InputDecoration(labelText:'Teaching activities and materials')),
        TextField(controller:homework,maxLength:1000,maxLines:2,decoration:const InputDecoration(labelText:'Planned homework')),
        if(problem!=null)Text(problem!),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:(){
          final value=data(),error=dailyLessonProblem(value,widget.year);
          if(error!=null){refresh(()=>problem=error);return;}
          Navigator.pop(ctx,value);
        },child:const Text('Save plan'))])));
    objective.dispose();activities.dispose();homework.dispose();periods.dispose();
    if(saved!=null&&mounted)await _run(()async{final member=widget.member;if(member!=null){await member.write('academicCreateDailyLesson',syllabusText(widget.year['id']),widget.assignmentId,value:saved);}else{await _lessons.create(widget.plan!.reference,widget.year,saved);}await _load();});
  }
  Future<void> _finish(SyllabusData row,bool complete)async{
    final notes=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(complete?'Confirm lesson taught?':'Cancel lesson plan?'),
      content:complete?TextField(controller:notes,maxLength:2000,maxLines:3,decoration:const InputDecoration(labelText:'Actual teaching notes')):const Text('The plan remains in history as cancelled.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Back')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(complete?'Mark taught':'Cancel plan'))]));
    final text=notes.text;notes.dispose();
    if(ok==true&&mounted)await _run(()async{final member=widget.member;if(member!=null){await member.write('academicFinishDailyLesson',syllabusText(widget.year['id']),widget.assignmentId,itemId:syllabusText(row['id']),expectedUpdatedAt:row['updatedAt'] as String?,completed:complete,notes:text);}else{await _lessons.finish(widget.plan!.reference,_rows.firstWhere((r)=>r.id==row['id']),completed:complete,notes:text);}await _load();});
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Daily lesson planning'),actions:[
    IconButton(onPressed:_busy?null:()=>_run(_load),icon:const Icon(Icons.refresh),tooltip:'Refresh'),
  ]),body:ListView(padding:const EdgeInsets.all(14),children:[
    Text(syllabusText(_plan['className'])+' · '+syllabusText(_plan['subject']),style:Theme.of(context).textTheme.titleLarge),
    const Text('Plan future lessons from the published curriculum. Marking a lesson taught adds it to the existing lesson register. Homework here is a plan, not a published assignment.'),
    if(_open)FilledButton.icon(onPressed:_busy||_topics.isEmpty?null:_newPlan,icon:const Icon(Icons.add),label:const Text('New lesson plan')),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_display.isEmpty&&!_busy)const Text('No daily plans yet.'),
    for(final row in _display)Card(child:ExpansionTile(title:Text(syllabusText(row['topic'])),subtitle:Text(syllabusText(row['date'])+' · '+syllabusText(row['status'])+' · '+syllabusText(row['periods'])+' periods'),children:[
      ListTile(title:const Text('Learning objectives'),subtitle:Text(syllabusText(row['objective']))),
      ListTile(title:const Text('Teaching activities'),subtitle:Text(syllabusText(row['activities']))),
      ListTile(title:const Text('Planned homework'),subtitle:Text(syllabusText(row['homework']))),
      if(_open&&row['status']=='planned'&&(widget.member!=null?row['canFinish']==true:widget.admin||row['createdBy']==widget.repo!.uid))
        Wrap(spacing:8,children:[
          FilledButton.tonal(onPressed:_busy?null:()=>_finish(row,true),child:const Text('Mark taught')),
          OutlinedButton(onPressed:_busy?null:()=>_finish(row,false),child:const Text('Cancel plan')),
        ]),
    ])),
  ]));
}
