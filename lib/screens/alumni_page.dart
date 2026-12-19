import 'package:flutter/material.dart';
import '../data/school_admin_client.dart';
import '../data/school_errors.dart';

typedef AlumniRow=Map<String,dynamic>;
List<AlumniRow> _rows(dynamic v)=>v is List?v.whereType<Map>().map((r)=>Map<String,dynamic>.from(r)).toList():[];
String _text(dynamic v)=>v?.toString()??'';
String _shown(dynamic v)=>_text(v).isEmpty?'Not recorded':_text(v);
String _date(dynamic v)=>_text(v).split('T').first;

class AlumniPage extends StatefulWidget{
 const AlumniPage({super.key});
 @override State<AlumniPage> createState()=>_AlumniPageState();
}
class _AlumniPageState extends State<AlumniPage>{
 final _client=SchoolAdminClient();
 late Future<List<AlumniRow>> _future=_load();
 String _search='',_year='',_classId='';
 Future<List<AlumniRow>> _load()async=>_rows((await _client.request('alumniList'))['rows']);
 void _refresh()=>setState(()=>_future=_load());
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(title:const Text('Alumni management'),actions:[IconButton(tooltip:'Refresh alumni',onPressed:_refresh,icon:const Icon(Icons.refresh))]),
  body:FutureBuilder(future:_future,builder:(context,snapshot){
   if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
   if(snapshot.hasError)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[Text(schoolErrorMessage(snapshot.error!)),TextButton(onPressed:_refresh,child:const Text('Retry'))]));
   final all=snapshot.data??[];
   final years=all.map((r)=>_text(r['academicYear'])).where((v)=>v.isNotEmpty).toSet().toList()..sort((a,b)=>b.compareTo(a));
   final classes=<String,String>{for(final r in all)if(_text(r['classId']).isNotEmpty)_text(r['classId']):_text(r['className'])};
   final rows=all.where((r)=>(_year.isEmpty||r['academicYear']==_year)&&(_classId.isEmpty||r['classId']==_classId)&&['name','id','admissionNo','rollNo','className','graduationDate','academicYear'].map((k)=>_text(r[k])).join(' ').toLowerCase().contains(_search)).toList();
   return Column(children:[
    Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Text('${all.length} graduates · ${rows.length} shown',style:Theme.of(context).textTheme.titleMedium),
     const SizedBox(height:8),
     TextField(decoration:const InputDecoration(isDense:true,prefixIcon:Icon(Icons.search),hintText:'Search name, admission number, class or year'),onChanged:(v)=>setState(()=>_search=v.trim().toLowerCase())),
     const SizedBox(height:8),
     Row(children:[
      Expanded(child:DropdownButtonFormField<String>(key:ValueKey('year-$_year-${years.join()}'),initialValue:years.contains(_year)?_year:'',isExpanded:true,decoration:const InputDecoration(labelText:'Academic session',isDense:true),items:[const DropdownMenuItem(value:'',child:Text('All sessions')),for(final y in years)DropdownMenuItem(value:y,child:Text(y,overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState(()=>_year=v??''))),
      const SizedBox(width:8),
      Expanded(child:DropdownButtonFormField<String>(key:ValueKey('class-$_classId-${classes.keys.join()}'),initialValue:classes.containsKey(_classId)?_classId:'',isExpanded:true,decoration:const InputDecoration(labelText:'Last class',isDense:true),items:[const DropdownMenuItem(value:'',child:Text('All classes')),for(final e in classes.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState(()=>_classId=v??''))),
     ]),
    ])),
    const Divider(height:1),
    Expanded(child:rows.isEmpty?const Center(child:Text('No matching graduated students.')):ListView.builder(itemCount:rows.length,itemBuilder:(context,i){
     final r=rows[i];
     return ListTile(leading:const CircleAvatar(child:Icon(Icons.school_outlined)),title:Text(_shown(r['name'])),subtitle:Text("${r['admissionNo']} · ${_shown(r['className'])}\n${_shown(r['academicYear'])} · Graduated: ${_shown(r['graduationDate'])}"),isThreeLine:true,trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_AlumniDetail(id:_text(r['id']),name:_text(r['name'])))));
    })),
   ]);
  }));
}
class _AlumniDetail extends StatefulWidget{
 const _AlumniDetail({required this.id,required this.name});
 final String id,name;
 @override State<_AlumniDetail> createState()=>_AlumniDetailState();
}
class _AlumniDetailState extends State<_AlumniDetail>{
 final _client=SchoolAdminClient();
 late Future<AlumniRow> _detail=_client.request('alumniDetail',{'studentId':widget.id});
 Future<List<AlumniRow>>? _results;
 final _reference=TextEditingController();
 bool _verifying=false;
 String? _verification;
 @override void dispose(){_reference.dispose();super.dispose();}
 Future<void> _verify()async{
  if(_verifying||_reference.text.trim().isEmpty)return;
  setState((){_verifying=true;_verification=null;});
  try{
   final r=await _client.request('alumniVerifyCertificate',{'studentId':widget.id,'reference':_reference.text.trim()});
   final c=r['certificate'];
   if(mounted)setState(()=>_verification=r['verified']==true&&c is Map?"Register match: ${c['type']} · ${c['name']} · ${c['date']}\nCompare the printed document with the original record.":'No matching issued certificate for this alumnus.');
  }catch(e){if(mounted)setState(()=>_verification=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>_verifying=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.name)),body:FutureBuilder(future:_detail,builder:(context,snapshot){
  if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
  if(snapshot.hasError)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[Text(schoolErrorMessage(snapshot.error!)),TextButton(onPressed:()=>setState(()=>_detail=_client.request('alumniDetail',{'studentId':widget.id})),child:const Text('Retry'))]));
  final data=snapshot.data!,s=Map<String,dynamic>.from(data['student'] as Map),history=_rows(data['history']),certs=_rows(data['certificates']);
  return DefaultTabController(length:4,child:Column(children:[
   const TabBar(isScrollable:true,tabs:[Tab(text:'Graduation'),Tab(text:'Enrollment history'),Tab(text:'Results'),Tab(text:'Certificates')]),
   Expanded(child:TabBarView(children:[
    ListView(padding:const EdgeInsets.all(16),children:[
     const ListTile(leading:Icon(Icons.school),title:Text('Graduated'),subtitle:Text('Former student · read-only academic record')),
     for(final e in {'Student name':s['name'],'Admission number':s['admissionNo'],'Roll number':s['rollNo'],'Last class':s['className'],'Academic session':s['academicYear'],'Graduation date':s['graduationDate']}.entries)ListTile(title:Text(e.key),subtitle:Text(_shown(e.value))),
     ListTile(leading:Icon(data['clearanceVerified']==true?Icons.verified_outlined:Icons.info_outline),title:Text(data['clearanceVerified']==true?'Approved graduation clearance on record':'No matching approved clearance on record'),subtitle:Text(data['clearanceVerified']==true?_shown(data['clearanceReference']):'Historical status is not proof of financial or departmental clearance.')),
    ]),
    ListView(padding:const EdgeInsets.all(12),children:[
     if(history.isEmpty)const Text('No saved enrollment transitions.'),
     for(final h in history)Card(child:ListTile(title:Text("${h['fromClass']} → ${h['toClass']}"),subtitle:Text("${_shown(h['previousYear'])} → ${_shown(h['year'])}\n${_shown(h['decision'])} · ${_date(h['date'])}"))),
    ]),
    ListView(padding:const EdgeInsets.all(12),children:[
     const Text('Released examination marks only. Historical records may be incomplete.'),
     const SizedBox(height:8),
     if(_results==null)OutlinedButton.icon(onPressed:()=>setState(()=>_results=_client.request('alumniResults',{'studentId':widget.id}).then((r)=>_rows(r['rows']))),icon:const Icon(Icons.download_outlined),label:const Text('Load released results')),
     if(_results!=null)FutureBuilder(future:_results,builder:(context,result){
      if(result.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
      if(result.hasError)return Column(children:[Text(schoolErrorMessage(result.error!)),TextButton(onPressed:()=>setState(()=>_results=null),child:const Text('Retry'))]);
      final rows=result.data??[];
      return Column(children:[if(rows.isEmpty)const Text('No released examination records found.'),for(final r in rows)ListTile(title:Text(_shown(r['subject'])),subtitle:Text("${r['title']} · ${r['className']} · ${r['date']}"),trailing:Text("${r['score']??'—'} / ${r['maxMarks']??'—'}"))]);
     })
    ]),
    ListView(padding:const EdgeInsets.all(12),children:[
     const Text('Internal certificate register verification. A matching reference does not authenticate a physical signature or PDF.'),
     const SizedBox(height:8),
     TextField(controller:_reference,enabled:!_verifying,onChanged:(_)=>setState(()=>_verification=null),decoration:const InputDecoration(labelText:'Printed serial / certificate number')),
     const SizedBox(height:8),
     FilledButton.icon(onPressed:_verifying?null:_verify,icon:const Icon(Icons.verified_outlined),label:Text(_verifying?'Checking…':'Verify reference')),
     if(_verification!=null)Padding(padding:const EdgeInsets.all(8),child:SelectableText(_verification!)),
     const Divider(),
     if(certs.isEmpty)const Text('No issued DMC or leaving certificate found.'),
     for(final c in certs)Card(child:ListTile(title:Text(_shown(c['type'])),subtitle:Text("${c['serial']}\n${_shown(c['date'])} · ${_shown(c['className'])}${c['grade']==null||c['grade']==''?'':' · Grade ${c['grade']}'}"),trailing:const Icon(Icons.search),onTap:_verifying?null:(){setState(()=>_reference.text=_text(c['serial']));_verify();})),
    ]),
   ]))
  ]));
 }));
}
