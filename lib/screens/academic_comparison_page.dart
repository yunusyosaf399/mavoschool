import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';

class AcademicComparisonPage extends StatefulWidget{
  const AcademicComparisonPage({super.key,this.tenant});
  final SchoolTenantScope? tenant;
  @override State<AcademicComparisonPage> createState()=>_AcademicComparisonPageState();
}
class _AcademicComparisonPageState extends State<AcademicComparisonPage>{
  late final repo=SyllabusRepository(tenant:widget.tenant);
  List<SyllabusRecord> years=[];
  String? a,b,error;bool busy=false;
  List<SyllabusData>? left,right;
  @override void initState(){super.initState();_load();}
  Future<void> _load()async{
    setState(()=>busy=true);
    try{
      years=(await repo.list(repo.years)).toList()..sort((a,b)=>syllabusText(b.data()['start']).compareTo(syllabusText(a.data()['start'])));
      a=years.firstOrNull?.id;b=years.skip(1).firstOrNull?.id;
    }catch(e){error=schoolErrorMessage(e);}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _compare()async{
    if(a==null||b==null||a==b)return;
    setState((){busy=true;error=null;left=null;right=null;});
    try{final values=await Future.wait([repo.analytics(a!),repo.analytics(b!)]);if(mounted)setState((){left=values[0];right=values[1];});}
    catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  String label(String? id)=>syllabusText(years.where((d)=>d.id==id).firstOrNull?.data()?['title']);
  double? pct(Iterable<SyllabusData> rows){
    final total=rows.fold<num>(0,(n,d)=>n+(d['total'] as num? ?? 0));
    return total==0?null:rows.fold<num>(0,(n,d)=>n+(d['completed'] as num? ?? 0))/total;
  }
  Widget bar(String label,double? value)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Expanded(child:Text(label)),Text(value==null?'No published plan':(value*100).toStringAsFixed(1)+'%')]),
    if(value!=null)LinearProgressIndicator(value:value.clamp(0,1).toDouble()),
  ]);
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Compare academic years')),body:ListView(padding:const EdgeInsets.all(16),children:[
    DropdownButtonFormField<String>(key:ValueKey(a),initialValue:a,decoration:const InputDecoration(labelText:'Academic year A'),items:[for(final y in years)DropdownMenuItem(value:y.id,child:Text(label(y.id)))],onChanged:busy?null:(v)=>setState((){a=v;left=null;right=null;})),
    DropdownButtonFormField<String>(key:ValueKey(b),initialValue:b,decoration:const InputDecoration(labelText:'Academic year B'),items:[for(final y in years)DropdownMenuItem(value:y.id,child:Text(label(y.id)))],onChanged:busy?null:(v)=>setState((){b=v;left=null;right=null;})),
    FilledButton(onPressed:busy||a==null||b==null||a==b?null:_compare,child:const Text('Compare progress')),
    if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!),
    if(left!=null&&right!=null)...[
      Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[const Text('School-wide completion'),bar(label(a),pct(left!)),const SizedBox(height:8),bar(label(b),pct(right!))]))),
      for(final name in {...left!.map((d)=>syllabusText(d['class'])),...right!.map((d)=>syllabusText(d['class']))}.toList()..sort())
        Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(children:[Text(name,style:const TextStyle(fontWeight:FontWeight.bold)),bar(label(a),pct(left!.where((d)=>d['class']==name))),const SizedBox(height:8),bar(label(b),pct(right!.where((d)=>d['class']==name)))]))),
      const Text('Compares recorded completion weighted by planned teaching periods, not student examination grades. Different curricula and incomplete historical tracking can affect comparability.'),
    ],
  ]));
}
