import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';

class AcademicClosuresPage extends StatefulWidget{
  const AcademicClosuresPage({super.key,required this.yearId,required this.year,required this.canEdit,this.tenant});
  final SchoolTenantScope? tenant;
  final String yearId;final SyllabusData year;final bool canEdit;
  @override State<AcademicClosuresPage> createState()=>_AcademicClosuresPageState();
}
class _AcademicClosuresPageState extends State<AcademicClosuresPage>{
  late final repo=SyllabusRepository(tenant:widget.tenant);
  late var future=_load();
  bool busy=false;String? error;
  Future<List<SyllabusRecord>> _load()async{
    final list=await repo.list(repo.years.doc(widget.yearId).collection('closures'));
    return list.toList()..sort((a,b)=>syllabusText(a.data()['startDate']).compareTo(syllabusText(b.data()['startDate'])));
  }
  Future<void> _edit([SyllabusRecord? doc])async{
    final start=DateTime.tryParse(syllabusText(widget.year['start'])),end=DateTime.tryParse(syllabusText(widget.year['end']));
    if(start==null||end==null)return;
    final name=TextEditingController(text:syllabusText(doc?.data()?['title']));
    final label=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Closure / vacation name'),
      content:TextField(controller:name,maxLength:100,decoration:const InputDecoration(labelText:'Name')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,name.text.trim()),child:const Text('Next'))]));
    name.dispose();
    if(label==null||label.isEmpty||!mounted)return;
    final choice=await showDateRangePicker(context:context,firstDate:start,lastDate:end,helpText:label);
    if(choice==null||!mounted)return;
    await _run(()async{await repo.save(doc?.reference??repo.years.doc(widget.yearId).collection('closures').doc(),{
      'title':label,'startDate':syllabusDate(choice.start),'endDate':syllabusDate(choice.end)},expectedUpdatedAt:doc?.data()?['updatedAt']);});
  }
  Future<void> _run(Future<void> Function() f)async{
    setState(()=>busy=true);
    try{await f();if(mounted)setState(()=>future=_load());}
    catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _remove(SyllabusRecord doc)async{
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Remove closure?'),
      content:const Text('Teaching capacity will be recalculated. Published examination papers are not changed.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Remove'))]));
    if(ok==true&&mounted)await _run(()=>repo.removeClosure(doc));
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Holidays & vacations')),
    body:FutureBuilder<List<SyllabusRecord>>(future:future,builder:(context,snapshot)=>ListView(padding:const EdgeInsets.all(16),children:[
      Text(syllabusText(widget.year['title'])),
      const Text('Record actual school holidays and vacation ranges for teaching capacity. Existing published examination calendars are not automatically moved.'),
      if(widget.canEdit)FilledButton.icon(onPressed:busy?null:()=>_edit(),icon:const Icon(Icons.add),label:const Text('Add closure / vacation')),
      if(busy||snapshot.connectionState==ConnectionState.waiting)const LinearProgressIndicator(),
      if(error!=null)Text(error!),
      if(snapshot.hasError)Text(schoolErrorMessage(snapshot.error!)),
      for(final doc in snapshot.data??<SyllabusRecord>[])Card(child:ListTile(title:Text(syllabusText(doc.data()?['title'])),
        subtitle:Text(syllabusText(doc.data()?['startDate'])+' – '+syllabusText(doc.data()?['endDate'])),
        onTap:widget.canEdit&&!busy?()=>_edit(doc):null,
        trailing:widget.canEdit?IconButton(onPressed:busy?null:()=>_remove(doc),icon:const Icon(Icons.delete_outline)):null)),
    ])));
}
