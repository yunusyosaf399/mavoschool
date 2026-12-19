import 'package:flutter/material.dart';
import '../data/assessment_integrity_repository.dart';
import '../data/school_errors.dart';

class AssessmentIntegrityPage extends StatefulWidget{
  const AssessmentIntegrityPage({super.key});
  @override State<AssessmentIntegrityPage> createState()=>_AssessmentIntegrityPageState();
}
class _AssessmentIntegrityPageState extends State<AssessmentIntegrityPage>{
  final repo=AssessmentIntegrityRepository();
  AssessmentAuditResult? result;bool busy=false;String? status;
  Future<void> _scan()async{
    setState((){busy=true;status=null;});
    try{final value=await repo.audit();if(mounted)setState(()=>result=value);}
    catch(e){if(mounted)setState(()=>status=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _reserve()async{
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Reserve existing assessment identifiers?'),
      content:const Text('Known historical assessment keys will be reserved to prevent new duplicates. No assessment, result or mark will be renamed, merged or deleted. Unresolved records require manual review.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Reserve keys'))]));
    if(ok!=true||!mounted)return;
    setState(()=>busy=true);
    try{
      final fresh=await repo.audit();
      final report=await repo.reserve(fresh);
      if(mounted)setState((){result=fresh;status='Reserved '+report.$1.toString()+' · Already reserved '+report.$2.toString()+' · Failed '+report.$3.length.toString()+'\n'+report.$3.join('\n');});
    }catch(e){if(mounted)setState(()=>status=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Assessment integrity')),body:ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Owner-only historical audit. Scan old examinations, tests and classwork before reserving their identifiers. Existing marks and results remain unchanged.'),
    Wrap(spacing:8,runSpacing:8,children:[
      FilledButton.icon(onPressed:busy?null:_scan,icon:const Icon(Icons.search),label:const Text('Scan assessments')),
      if(result!=null)OutlinedButton.icon(onPressed:busy?null:_reserve,icon:const Icon(Icons.lock_outline),label:const Text('Reserve legacy keys')),
    ]),
    if(busy)const LinearProgressIndicator(),
    if(status!=null)SelectableText(status!),
    if(result!=null)...[
      Text(result!.groups.length.toString()+' assessment identities · '+result!.groups.where((g)=>g.legacy).length.toString()+' legacy keys'),
      Text(result!.groups.where((g)=>g.duplicate).length.toString()+' possible duplicate groups · '+result!.unresolved.length.toString()+' unresolved records'),
      for(final g in result!.groups.where((g)=>g.duplicate))Card(child:ExpansionTile(title:Text(g.key),subtitle:Text(g.ids.length.toString()+' source records (review before any correction)'),children:[for(final id in g.ids)ListTile(title:SelectableText(id))])),
      for(final item in result!.unresolved)ListTile(leading:const Icon(Icons.warning_amber_outlined),title:SelectableText(item)),
    ],
  ]));
}
