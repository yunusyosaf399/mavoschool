import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/homework_submission_repository.dart';
import '../data/school_errors.dart';
import 'homework_submissions_page.dart';

/// Temporary school-scoped entry to the original homework submission screen.
class TenantParentHomeworkPage extends StatefulWidget {
 const TenantParentHomeworkPage({super.key,required this.schoolId,required this.accountUid});
 final String schoolId,accountUid;
 @override State<TenantParentHomeworkPage> createState()=>_TenantParentHomeworkPageState();
}
class _TenantParentHomeworkPageState extends State<TenantParentHomeworkPage>{
 late final repo=HomeworkSubmissionRepository(memberSchoolId:widget.schoolId,accountUid:widget.accountUid);
 List<Map<String,dynamic>> children=[],work=[];
 String? selected,error;
 bool busy=true;
 bool get same=>FirebaseAuth.instance.currentUser?.uid==widget.accountUid;
 @override void initState(){super.initState();_load();}
 Future<void> _load([String? child])async{
  if(!mounted)return;
  setState((){busy=true;error=null;work=[];});
  try{
   final verified=await repo.children();
   final id=verified.any((c)=>c['id']==child)?child:verified.firstOrNull?['id'] as String?;
   final items=id==null?<Map<String,dynamic>>[]:await repo.publishedWork(id);
   if(!mounted||!same)return;
   items.sort((a,b)=>(b['dueDate']??'').toString().compareTo((a['dueDate']??'').toString()));
   setState((){children=verified;selected=id;work=items;});
  }catch(e){if(mounted)setState((){children=[];selected=null;work=[];error=schoolErrorMessage(e);});}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Homework & assignments'),actions:[IconButton(onPressed:busy?null:()=>_load(selected),icon:const Icon(Icons.refresh),tooltip:'Refresh')]),
 body:ListView(padding:const EdgeInsets.all(14),children:[
  if(busy)const LinearProgressIndicator(),
  if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
  if(children.isNotEmpty&&same)DropdownButtonFormField<String>(key:ValueKey(selected),initialValue:selected,isExpanded:true,decoration:const InputDecoration(labelText:'Student'),items:[for(final c in children)DropdownMenuItem(value:c['id'] as String,child:Text((c['name']??c['id']).toString()))],onChanged:busy?null:(v)=>_load(v)),
  if(!busy&&error==null&&work.isEmpty)const Text('No published homework or assignments for this enrollment.'),
  if(same)for(final w in work)Card(child:ExpansionTile(title:Text((w['title']??'Classwork').toString()),subtitle:Text('${w['subject']} · Due ${w['dueDate']}'),children:[
   Padding(padding:const EdgeInsets.all(12),child:Text((w['instructions']??'').toString())),
   if((w['syllabusCoverage']??'').toString().isNotEmpty)Padding(padding:const EdgeInsets.all(12),child:Text(w['syllabusCoverage'].toString())),
   FilledButton.tonalIcon(onPressed:busy||selected==null?null:()async{
    if(!same)return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>ParentHomeworkSubmissionPage(workId:w['id'] as String,studentId:selected!,work:w,memberSchoolId:widget.schoolId,accountUid:widget.accountUid)));
    if(mounted)await _load(selected);
   },icon:const Icon(Icons.assignment_turned_in_outlined),label:const Text('Open / submit work')),
  ])),
 ]));
}
