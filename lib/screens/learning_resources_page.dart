import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';

const maxLearningResourceBytes=256*1024;
String? learningResourceType(Uint8List data){
  if(data.length>=5&&String.fromCharCodes(data.take(5))=='%PDF-')return 'pdf';
  if(data.length>=8&&[137,80,78,71,13,10,26,10].asMap().entries.every((e)=>data[e.key]==e.value))return 'png';
  if(data.length>=3&&data[0]==255&&data[1]==216&&data[2]==255)return 'jpg';
  return null;
}
class LearningResourcesPage extends StatefulWidget{
  const LearningResourcesPage({super.key,required this.repo,required this.plan,required this.canEdit});
  final SyllabusRepository repo;final SyllabusRecord plan;final bool canEdit;
  @override State<LearningResourcesPage> createState()=>_LearningResourcesPageState();
}
class _LearningResourcesPageState extends State<LearningResourcesPage>{
  late final collection=widget.plan.reference.collection('resources');
  late final files=widget.plan.reference.collection('resource_files');
  List<SyllabusRecord> rows=[];bool busy=false;String? error;
  @override void initState(){super.initState();_run(_load);}
  Future<void> _load()async{rows=(await widget.repo.list(collection.orderBy('createdAt',descending:true))).toList();}
  Future<void> _run(Future<void> Function() f)async{
    if(busy)return;setState((){busy=true;error=null;});
    try{await f();}catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _add()=>_run(()async{
    final selected=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['pdf','png','jpg','jpeg'],withData:true);
    if(selected==null||!mounted)return;
    final file=selected.files.single,data=file.bytes;
    if(data==null||data.isEmpty||data.length>maxLearningResourceBytes)throw StateError('Choose a PDF or image up to 256 KB.');
    final type=learningResourceType(data);
    if(type==null)throw StateError('Unsupported PDF or image content.');
    final name=file.name.replaceAll(RegExp(r'[/\\\r\n]'),'_');
    final safeName=name.length>120?name.substring(0,120):name;
    final controller=TextEditingController(text:safeName);
    final label=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Learning resource title'),
      content:TextField(controller:controller,maxLength:120),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('Upload'))]));
    controller.dispose();
    if(label==null||label.isEmpty||!mounted)return;
    final ref=collection.doc();
    final batch=widget.repo.db.batch();
    batch.set(ref,{'title':label,'name':safeName,'type':type,'size':data.length,'createdBy':widget.repo.uid,'createdAt':FieldValue.serverTimestamp()});
    batch.set(files.doc(ref.id),{'data':Blob(data),'createdAt':FieldValue.serverTimestamp()});
    await batch.commit().timeout(const Duration(seconds:30));
    await _load();
  });
  Future<void> _download(SyllabusRecord row)=>_run(()async{
    final value=(await widget.repo.get(files.doc(row.id))).data()?['data'];
    if(value is! Blob)throw StateError('The attachment is unavailable.');
    final data=Uint8List.fromList(value.bytes),type=learningResourceType(data);
    if(type==null||type!=row.data()?['type'])throw StateError('Attachment content does not match its type.');
    final name=syllabusText(row.data()?['name']).replaceAll(RegExp(r'[/\\\r\n]'),'_');
    await FilePicker.platform.saveFile(dialogTitle:'Save learning resource',fileName:name.toLowerCase().endsWith('.'+type)?name:name+'.'+type,bytes:data);
  });
  Future<void> _remove(SyllabusRecord row)async{
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Remove learning resource?'),content:const Text('This deletes only the selected resource.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Remove'))]));
    if(ok!=true||!mounted)return;
    await _run(()async{final batch=widget.repo.db.batch();batch.delete(row.reference);batch.delete(files.doc(row.id));await batch.commit();await _load();});
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Learning resources'),actions:[IconButton(onPressed:busy?null:()=>_run(_load),icon:const Icon(Icons.refresh))]),body:ListView(padding:const EdgeInsets.all(16),children:[
    Text(syllabusText(widget.plan.data()?['subject'])+' · '+syllabusText(widget.plan.data()?['className'])),
    const Text('PDF worksheets and reference images. Each attachment is limited to 256 KB. Do not upload private student documents.'),
    if(widget.canEdit)FilledButton.icon(onPressed:busy?null:_add,icon:const Icon(Icons.attach_file),label:const Text('Attach resource')),
    if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!),
    for(final row in rows)Card(child:ListTile(leading:const Icon(Icons.description_outlined),title:Text(syllabusText(row.data()?['title'])),
      subtitle:Text(((row.data()?['size'] as int? ?? 0)/1024).toStringAsFixed(1)+' KB · '+syllabusText(row.data()?['type']).toUpperCase()),
      onTap:busy?null:()=>_download(row),trailing:widget.canEdit?IconButton(onPressed:busy?null:()=>_remove(row),icon:const Icon(Icons.delete_outline)):const Icon(Icons.download))),
  ]));
}
