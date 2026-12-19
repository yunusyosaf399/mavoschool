import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';
import 'school_automation_page.dart';

class AcademicNoticesPage extends StatefulWidget{
  const AcademicNoticesPage({super.key});
  @override State<AcademicNoticesPage> createState()=>_AcademicNoticesPageState();
}
class _AcademicNoticesPageState extends State<AcademicNoticesPage>{
  final repo=SyllabusRepository();
  late final ref=repo.db.collection('academic_inboxes').doc(repo.uid).collection('academic_notices');
  List<SyllabusRecord> rows=[];bool busy=false;String? error;
  @override void initState(){super.initState();_load();}
  Future<void> _load()async{
    setState(()=>busy=true);
    try{final result=await repo.list(ref.orderBy('createdAt',descending:true).limit(100));if(mounted)setState((){rows=result.toList();error=null;});}
    catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _read(SyllabusRecord row)async{
    if(row.data()?['read']==true)return;
    try{await row.reference.update({'read':true,'readAt':FieldValue.serverTimestamp()});if(mounted)await _load();}
    catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Academic notices'),actions:[IconButton(onPressed:busy?null:_load,icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(16),children:[
    FilledButton.icon(onPressed:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolAutomationNoticesPage())),icon:const Icon(Icons.notifications_outlined),label:const Text('Open automatic notices')),
    const Text('Historical academic notices from the previous scheduler. New reminders appear in Automatic notices.'),
    if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!),
    if(rows.isEmpty&&!busy)const Text('No academic notices yet.'),
    for(final row in rows)Card(child:ListTile(
      leading:Icon(row.data()?['read']==true?Icons.notifications_none:Icons.notifications_active_outlined),
      title:Text(syllabusText(row.data()?['title'])),
      subtitle:Text([syllabusText(row.data()?['className'])+' · '+syllabusText(row.data()?['subject']),syllabusText(row.data()?['detail']),if(row.data()?['due']!=null)'Due '+syllabusText(row.data()?['due'])].join('\n')),
      trailing:row.data()?['read']==true?const Icon(Icons.check):TextButton(onPressed:busy?null:()=>_read(row),child:const Text('Mark read')))),
  ]));
}
