import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../services/tenant_database.dart';

class TenantPeople extends StatefulWidget {
  const TenantPeople({super.key, required this.schoolId, required this.students});
  final String schoolId;
  final bool students;
  @override
  State<TenantPeople> createState() => _TenantPeopleState();
}
class _TenantPeopleState extends State<TenantPeople> {
  late final db = TenantDatabase(widget.schoolId);
  late final collection = widget.students ? db.students : db.staff;
  late final records = collection.orderBy('name').limit(100).snapshots(includeMetadataChanges: true);
  bool busy = false;
  String search = '';
  Future<void> edit([QueryDocumentSnapshot<Map<String,dynamic>>? doc]) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final classes = widget.students ? (await db.classes.orderBy('name').get(const GetOptions(source: Source.server))).docs : <QueryDocumentSnapshot<Map<String,dynamic>>>[];
      if (!mounted) return;
      if (widget.students && classes.isEmpty) throw StateError('Create a class first');
      final old = doc?.data() ?? <String,dynamic>{};
      final fields = <String,String>{'name':'Full name','contact':widget.students ? 'Guardian contact' : 'Phone / email','reference':widget.students ? 'Admission number' : 'Employee number',if (!widget.students) 'designation':'Designation'};
      final values = <String,dynamic>{};
      String? classId = old['classId'] as String?;
      if (!classes.any((c) => c.id == classId)) classId = null;
      final form = GlobalKey<FormState>();
      final ok = await showDialog<bool>(context: context,builder:(ctx)=>AlertDialog(
        title: Text(doc == null ? (widget.students ? 'Admit student' : 'Register staff') : 'Edit record'),
        content: SizedBox(width: 480,child: SingleChildScrollView(child: Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,children:[
          for(final field in fields.entries) TextFormField(initialValue:old[field.key]?.toString() ?? '',maxLength:200,decoration:InputDecoration(labelText:field.value),validator:(v)=>(v??'').trim().isEmpty?'Required':null,onSaved:(v)=>values[field.key]=(v??'').trim()),
          if(widget.students) DropdownButtonFormField<String>(initialValue:classId,isExpanded:true,decoration:const InputDecoration(labelText:'Class'),items:[for(final c in classes) DropdownMenuItem(value:c.id,child:Text(c.data()['name'].toString()))],onChanged:(v)=>classId=v,validator:(v)=>v==null?'Select class':null),
        ])))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:(){if(form.currentState!.validate()){form.currentState!.save();Navigator.pop(ctx,true);}},child:const Text('Save'))],
      ));
      if(ok!=true || !mounted)return;
      if(widget.students) values['classId']=classId;
      final ref=doc?.reference ?? collection.doc();
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final school=await tx.get(db.school);
        if(school.data()?['status']!='active')throw StateError('School inactive');
        if(doc!=null){
          final current=await tx.get(ref);
          if(!current.exists || current.data()?['updatedAt']!=old['updatedAt'])throw StateError('Record changed; refresh');
        }
        if(widget.students){
          final cls=await tx.get(db.classes.doc(classId!));
          if(!cls.exists)throw StateError('Class unavailable');
        }
        if(doc==null){tx.set(ref,{...values,'createdAt':FieldValue.serverTimestamp(),'updatedAt':FieldValue.serverTimestamp()});}
        else {tx.update(ref,{...values,'updatedAt':FieldValue.serverTimestamp()});}
      });
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Record saved')));
    } catch(e) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Unable to save: $e')));
    } finally {if(mounted)setState(()=>busy=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(widget.students?'Students':'Staff')),
    body:StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(stream:records,builder:(context,snap){
      final data=snap.data;
      if(snap.hasError)return const Center(child:Text('Access unavailable'));
      if(data==null||data.metadata.isFromCache||data.metadata.hasPendingWrites)return const Center(child:Text('Waiting for server verification'));
      final filtered=data.docs.where((d)=>d.data().values.any((v)=>v.toString().toLowerCase().contains(search)));
      return Column(children:[
        if(busy)const LinearProgressIndicator(),
        ListTile(title:Text(data.docs.length==100?'First 100 records':'${data.docs.length} records'),trailing:FilledButton(onPressed:busy?null:()=>edit(),child:Text(widget.students?'Admit student':'Add staff'))),
        Padding(padding:const EdgeInsets.all(12),child:TextField(decoration:const InputDecoration(labelText:'Search',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>search=v.trim().toLowerCase()))),
        Expanded(child:ListView(children:[for(final d in filtered)ListTile(title:Text(d.data()['name'].toString()),subtitle:Text(d.data()['reference'].toString()),trailing:IconButton(onPressed:busy?null:()=>edit(d),icon:const Icon(Icons.edit)))])),
      ]);
    }),
  );
}
