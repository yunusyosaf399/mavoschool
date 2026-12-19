import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';

class TopicPerformancePage extends StatefulWidget{
  const TopicPerformancePage({super.key,required this.repo,required this.plan,required this.year});
  final SyllabusRepository repo;final SyllabusRecord plan;final SyllabusData year;
  @override State<TopicPerformancePage> createState()=>_TopicPerformancePageState();
}
class _TopicPerformancePageState extends State<TopicPerformancePage>{
  late final ref=widget.plan.reference.collection('topic_results');
  List<SyllabusRecord> rows=[],roster=[];
  List<SyllabusData> get topics=>syllabusRows(widget.plan.data()?['topics']);
  bool get editable=>widget.year['status']!='archived';
  bool busy=false;String? error,topicId;
  @override void initState(){super.initState();_run(_load);}
  Future<void> _run(Future<void> Function() f)async{
    if(busy)return;setState((){busy=true;error=null;});
    try{await f();}catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _load()async{
    if(editable)roster=(await widget.repo.list(widget.repo.db.collection('class_rosters').doc(syllabusText(widget.plan.data()?['classId'])).collection('students').where('active',isEqualTo:true))).toList();
    if(topicId!=null)rows=(await widget.repo.list(ref.where('topicId',isEqualTo:topicId))).toList();else{rows=[];}
  }
  Future<void> _record()async{
    String? studentId;final score=TextEditingController(),max=TextEditingController(text:'10');
    final selected=topicId;
    if(selected==null)return;
    final data=await showDialog<SyllabusData>(context:context,builder:(ctx)=>StatefulBuilder(builder:(context,update)=>AlertDialog(scrollable:true,title:const Text('Record topic assessment'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(initialValue:studentId,isExpanded:true,decoration:const InputDecoration(labelText:'Student'),items:[for(final d in roster)DropdownMenuItem(value:d.id,child:Text(syllabusText(d.data()?['fullName']),overflow:TextOverflow.ellipsis))],onChanged:(v)=>update(()=>studentId=v)),
        TextField(controller:score,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Score'),onChanged:(_)=>update((){})),
        TextField(controller:max,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Maximum marks'),onChanged:(_)=>update((){})),
        const Text('One formative observation per student, topic and school date. It does not change official exam marks.'),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:(){
        final n=double.tryParse(score.text),m=double.tryParse(max.text);
        if(studentId==null||n==null||m==null||!n.isFinite||!m.isFinite||m<=0||m>1000||n<0||n>m)return;
        final t=topics.firstWhere((t)=>t['id']==selected);
        final student=roster.firstWhere((d)=>d.id==studentId);
        Navigator.pop(ctx,<String,dynamic>{'studentId':studentId,'studentName':syllabusText(student.data()?['fullName']),'topicId':selected,'topic':syllabusText(t['topic']),'score':n,'maxMarks':m,
          'date':syllabusDate(DateTime.now().toUtc().add(const Duration(hours:5)))});
      },child:const Text('Record'))])));
    score.dispose();max.dispose();
    if(data==null||!mounted)return;
    await _run(()async{
      final id=syllabusText(data['topicId'])+'__'+syllabusText(data['studentId'])+'__'+syllabusText(data['date']);
      await widget.repo.db.runTransaction((tx)async{
        final target=ref.doc(id);
        if((await tx.get(target)).exists)throw StateError('A topic observation for this student and date already exists.');
        tx.set(target,{...data,'createdBy':widget.repo.uid,'createdAt':FieldValue.serverTimestamp()});
      });
      await _load();
    });
  }
  @override Widget build(BuildContext context){
    final total=rows.fold<num>(0,(n,d)=>n+(d.data()?['maxMarks'] as num? ?? 0));
    final scored=rows.fold<num>(0,(n,d)=>n+(d.data()?['score'] as num? ?? 0));
    final mean=total==0?null:scored/total;
    return Scaffold(appBar:AppBar(title:const Text('Topic performance')),body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Formative topic assessments are independent of formal exam marks. Topic mastery is calculated only from explicitly recorded scores.'),
      DropdownButtonFormField<String>(initialValue:topicId,isExpanded:true,decoration:const InputDecoration(labelText:'Topic'),items:[for(final t in topics)DropdownMenuItem(value:syllabusText(t['id']),child:Text(syllabusText(t['topic']),overflow:TextOverflow.ellipsis))],onChanged:busy?null:(v){setState(()=>topicId=v);_run(_load);}),
      if(editable)FilledButton.icon(onPressed:busy||topicId==null?null:_record,icon:const Icon(Icons.add),label:const Text('Record topic marks')),
      if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!),
      if(mean!=null)Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(children:[
        Text((mean*100).toStringAsFixed(1)+'% weighted score',style:Theme.of(context).textTheme.headlineSmall),
        LinearProgressIndicator(value:mean.clamp(0,1).toDouble()),Text(rows.length.toString()+' observations · '+rows.map((d)=>d.data()?['studentId']).toSet().length.toString()+' students'),
      ]))),
      for(final d in rows)ListTile(title:Text(syllabusText(d.data()?['studentName'])),subtitle:Text(syllabusText(d.data()?['date'])),trailing:Text(syllabusText(d.data()?['score'])+' / '+syllabusText(d.data()?['maxMarks']))),
    ]));
  }
}
