import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/daily_lesson_repository.dart';
import '../data/school_errors.dart';

class DailyLessonPlanningPage extends StatefulWidget{
  const DailyLessonPlanningPage({super.key,required this.repo,required this.plan,required this.year,required this.admin});
  final SyllabusRepository repo;final SyllabusRecord plan;final SyllabusData year;final bool admin;
  @override State<DailyLessonPlanningPage> createState()=>_DailyLessonPlanningPageState();
}
class _DailyLessonPlanningPageState extends State<DailyLessonPlanningPage>{
  late final _lessons=DailyLessonRepository(widget.repo);
  List<SyllabusRecord> _rows=[];
  bool _busy=false;String? _error;
  bool get _open=>widget.year['status']!='archived'&&widget.plan.data()?['published']==true;
  List<SyllabusData> get _topics=>syllabusRows(widget.plan.data()?['topics']);
  @override void initState(){super.initState();_run(_load);}
  Future<void> _load()async{
    final rows=await widget.repo.list(_lessons.plans(widget.plan.reference));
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
    if(saved!=null&&mounted)await _run(()async{await _lessons.create(widget.plan.reference,widget.year,saved);await _load();});
  }
  Future<void> _finish(SyllabusRecord row,bool complete)async{
    final notes=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(complete?'Confirm lesson taught?':'Cancel lesson plan?'),
      content:complete?TextField(controller:notes,maxLength:2000,maxLines:3,decoration:const InputDecoration(labelText:'Actual teaching notes')):const Text('The plan remains in history as cancelled.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Back')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(complete?'Mark taught':'Cancel plan'))]));
    final text=notes.text;notes.dispose();
    if(ok==true&&mounted)await _run(()async{await _lessons.finish(widget.plan.reference,row,completed:complete,notes:text);await _load();});
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Daily lesson planning'),actions:[
    IconButton(onPressed:_busy?null:()=>_run(_load),icon:const Icon(Icons.refresh),tooltip:'Refresh'),
  ]),body:ListView(padding:const EdgeInsets.all(14),children:[
    Text(syllabusText(widget.plan.data()?['className'])+' · '+syllabusText(widget.plan.data()?['subject']),style:Theme.of(context).textTheme.titleLarge),
    const Text('Plan future lessons from the published curriculum. Marking a lesson taught adds it to the existing lesson register. Homework here is a plan, not a published assignment.'),
    if(_open)FilledButton.icon(onPressed:_busy||_topics.isEmpty?null:_newPlan,icon:const Icon(Icons.add),label:const Text('New lesson plan')),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_rows.isEmpty&&!_busy)const Text('No daily plans yet.'),
    for(final row in _rows)Card(child:ExpansionTile(title:Text(syllabusText(row.data()?['topic'])),subtitle:Text(syllabusText(row.data()?['date'])+' · '+syllabusText(row.data()?['status'])+' · '+syllabusText(row.data()?['periods'])+' periods'),children:[
      ListTile(title:const Text('Learning objectives'),subtitle:Text(syllabusText(row.data()?['objective']))),
      ListTile(title:const Text('Teaching activities'),subtitle:Text(syllabusText(row.data()?['activities']))),
      ListTile(title:const Text('Planned homework'),subtitle:Text(syllabusText(row.data()?['homework']))),
      if(_open&&row.data()?['status']=='planned'&&(widget.admin||row.data()?['createdBy']==widget.repo.uid))
        Wrap(spacing:8,children:[
          FilledButton.tonal(onPressed:_busy?null:()=>_finish(row,true),child:const Text('Mark taught')),
          OutlinedButton(onPressed:_busy?null:()=>_finish(row,false),child:const Text('Cancel plan')),
        ]),
    ])),
  ]));
}
