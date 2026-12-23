import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/school_errors.dart';
import '../data/tenant_exam_member.dart';
import '../data/examination_repository.dart';

/// Temporary verified entry until the complete original parent dashboard is restored.
class TenantParentResultsPage extends StatefulWidget {
 const TenantParentResultsPage({super.key,required this.member});
 final TenantExamMember member;
 @override State<TenantParentResultsPage> createState()=>_TenantParentResultsPageState();
}
class _TenantParentResultsPageState extends State<TenantParentResultsPage>{
 List<Map<String,dynamic>> children=[],items=[];
 String? selected,error;
 bool busy=true;
 bool get same=>FirebaseAuth.instance.currentUser?.uid==widget.member.accountUid;
 @override void initState(){super.initState();_load();}
 Future<void> _load([String? child])async{
  if(!mounted)return;setState((){busy=true;error=null;items=[];});
  try{
   final verified=await widget.member.list('examParentChildren',{},'children');
   final id=verified.any((c)=>c['id']==child)?child:verified.firstOrNull?['id'] as String?;
   final results=id==null?<Map<String,dynamic>>[]:await widget.member.list('examParentResults',{'studentId':id});
   if(!mounted||!same)return;
   results.sort((a,b)=>(b['examDate']??'').toString().compareTo((a['examDate']??'').toString()));
   setState((){children=verified;selected=id;items=results;});
  }catch(e){if(mounted)setState((){children=[];selected=null;items=[];error=schoolErrorMessage(e);});}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Examination results'),actions:[IconButton(onPressed:busy?null:()=>_load(selected),icon:const Icon(Icons.refresh),tooltip:'Refresh')]),
 body:ListView(padding:const EdgeInsets.all(14),children:[
  if(busy)const LinearProgressIndicator(),
  if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
  if(children.isNotEmpty&&same)DropdownButtonFormField<String>(key:ValueKey(selected),initialValue:selected,isExpanded:true,decoration:const InputDecoration(labelText:'Student'),items:[for(final c in children)DropdownMenuItem(value:c['id'] as String,child:Text((c['name']??c['id']).toString()))],onChanged:busy?null:(v)=>_load(v)),
  if(!busy&&error==null&&items.isEmpty)const Text('No released class tests or declared term results.'),
  if(same)for(final p in items)Card(child:ListTile(leading:const Icon(Icons.fact_check_outlined),title:Text((p['title']??p['subject']??'Examination').toString()),subtitle:Text('${p['className']} · ${p['category']}\n${p['examDate']} · ${examTiming(p)}'),isThreeLine:true,trailing:Text('${p['score']} / ${p['maxMarks']}',style:const TextStyle(fontWeight:FontWeight.w700)))),
 ]));
}
