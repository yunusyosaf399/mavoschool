import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/student_admin_documents.dart';
import '../data/student_documents_repository.dart';
import '../data/student_promotion_repository.dart';
import '../data/school_errors.dart';
import 'school_print_wizard.dart';
import 'school_letter_editor.dart';

class StudentAdminGeneratorPage extends StatefulWidget {
  const StudentAdminGeneratorPage({super.key,required this.role,required this.tab,required this.folders,
    this.scoped=false,this.initialGenerator='',this.onRefresh});
  final String role,initialGenerator;
  final int tab;
  final bool scoped;
  final Future<List<StudentDocumentFolder>> folders;
  final VoidCallback? onRefresh;
  @override State<StudentAdminGeneratorPage> createState()=>_StudentAdminGeneratorPageState();
}
class _StudentAdminGeneratorPageState extends State<StudentAdminGeneratorPage>{
  bool _busy=false;
  String? _error;
  late StudentAdminKind? _selected=StudentAdminKind.values.where((k)=>k.name==widget.initialGenerator&&k.tab==widget.tab).firstOrNull;
  static const _server=GetOptions(source:Source.server);
  IconData _icon(StudentAdminKind k)=>switch(k){
    StudentAdminKind.admission=>Icons.assignment_outlined,StudentAdminKind.profile=>Icons.person_outline,
    StudentAdminKind.register=>Icons.groups_outlined,StudentAdminKind.history=>Icons.history_edu_outlined,
    StudentAdminKind.verification=>Icons.verified_outlined,StudentAdminKind.clearance=>Icons.fact_check_outlined,
    StudentAdminKind.leave=>Icons.event_available_outlined,StudentAdminKind.meeting=>Icons.event_note_outlined,
    StudentAdminKind.warning=>Icons.report_gmailerrorred_outlined,
  };
  Future<StudentDocumentFolder?> _pickStudent(List<StudentDocumentFolder> folders,StudentAdminKind kind)async{
    final rows=folders.where((f)=>f.status!='draft'&&(kind!=StudentAdminKind.verification||f.active)).toList();
    if(rows.isEmpty)throw StateError('No eligible students found.');
    if(widget.scoped&&rows.length==1)return rows.single;
    String q='';
    return showDialog<StudentDocumentFolder>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('Choose student'),content:SizedBox(width:500,height:370,child:Column(children:[
        TextField(autofocus:true,decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Name, admission or class'),onChanged:(v)=>refresh(()=>q=v)),
        const SizedBox(height:8),
        Expanded(child:ListView(children:[for(final s in rows.where((s)=>s.matches(q)))ListTile(
          dense:true,title:Text(s.name),subtitle:Text('${s.registrationNo} · ${s.classLabel}${s.active?'':' · Archived'}'),
          onTap:()=>Navigator.pop(ctx,s))])),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))])));
  }
  Future<String?> _pickClass(List<StudentDocumentFolder> folders)async{
    final classes={for(final s in folders)if(s.active&&s.status!='draft'&&s.classId.isNotEmpty)s.classId:s.classLabel};
    if(classes.isEmpty)throw StateError('No active classes with admitted students.');
    return showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Choose class'),
      content:SizedBox(width:440,height:330,child:ListView(children:[for(final entry in classes.entries)ListTile(
        title:Text(entry.value),subtitle:Text('${folders.where((s)=>s.classId==entry.key&&s.active&&s.status!='draft').length} students'),
        onTap:()=>Navigator.pop(ctx,entry.key))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))]));
  }
  Future<void> _generate(StudentAdminKind kind,bool blank)async{
    if(_busy||(kind==StudentAdminKind.admission&&!blank)||!canManageStudentDocuments(widget.role)||(!blank&&kind==StudentAdminKind.history&&widget.role!='owner'))return;
    final account=FirebaseAuth.instance.currentUser?.uid;
    if(account==null){setState(()=>_error='Sign in again before generating documents.');return;}
    bool same()=>mounted&&FirebaseAuth.instance.currentUser?.uid==account;
    setState((){_busy=true;_error=null;});
    try{
      StudentDocumentFolder? student;
      Map<String,dynamic> record={};
      List<StudentDocumentFolder> roster=[];
      List<Map<String,dynamic>> history=[];
      String classLabel='';
      if(!blank){
        final folders=await widget.folders;
        if(!same())return;
        final db=FirebaseFirestore.instance;
        if(kind==StudentAdminKind.register){
          if(widget.scoped)throw StateError('Open Documents Center from the dashboard for the complete class register.');
          final id=await _pickClass(folders);if(id==null||!same())return;
          final c=await db.collection('classes').doc(id).get(_server).timeout(const Duration(seconds:15));
          if(c.data()?['active']!=true)throw StateError('Class is no longer active.');
          classLabel=StudentPromotionRepository.label(c.data()!,id);
          final page=await db.collection('students').where('classId',isEqualTo:id).limit(1001).get(_server).timeout(const Duration(seconds:25));
          if(page.docs.length>1000)throw StateError('Class exceeds the safe print limit.');
          roster=page.docs.map((d)=>StudentDocumentFolder.fromData(d.id,d.data(),{id:classLabel})).where((s)=>s.active&&s.status!='draft').toList();
        }else{
          final selected=await _pickStudent(folders,kind);if(selected==null||!same())return;
          final row=await db.collection('students').doc(selected.id).get(_server).timeout(const Duration(seconds:15));
          record=row.data()??(throw StateError('Student record is unavailable.'));
          final id=(record['classId']??'').toString();
          if(id.isNotEmpty){
            final c=await db.collection('classes').doc(id).get(_server).timeout(const Duration(seconds:15));
            classLabel=StudentPromotionRepository.label(c.data()??{},id);
          }
          student=StudentDocumentFolder.fromData(row.id,record,{if(id.isNotEmpty)id:classLabel});
          if(kind==StudentAdminKind.history){
            final entries=await StudentPromotionRepository().history(student.id);
            history=[for(final h in entries){...h,'printClosedDate':StudentPromotionRepository.day(h['closedAt'])}];
          }
        }
      }
      if(!same())return;
      if(kind.tab==3||kind==StudentAdminKind.verification){
        final title=switch(kind){
          StudentAdminKind.warning=>'طالب علم کو تنبیہی خط',
          StudentAdminKind.leave=>'طالب علم کی چھٹی کی منظوری',
          StudentAdminKind.meeting=>'والدین اور اساتذہ کی ملاقات',
          StudentAdminKind.verification=>'طالب علم کی تصدیق',
          _=>'واجبات کی کلیئرنس',
        };
        final bytes=await Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder:(_)=>SchoolLetterEditor(
          title:kind.title,urduTitle:title,fields:{'Student name':student?.name??'',
            'Admission number':student?.registrationNo??'','Class':student?.classLabel??'',
            'Parent / guardian':student?.guardianName??'','Reference':''})));
        if(bytes==null||!same())return;
        await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:kind.title)));
        return;
      }
      final data=makeStudentAdminDocument(kind,blank:blank,student:student,record:record,roster:roster,history:history,classLabel:classLabel,
        generated:DateTime.now().toUtc().add(const Duration(hours:5)).toIso8601String().substring(0,16).replaceFirst('T',' '));
      final bytes=await StudentAdminPdf.build(data);
      if(!same())return;
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,
        name:kind.title+(blank?' - Blank':student!=null?' - '+student.registrationNo:classLabel.isNotEmpty?' - '+classLabel:''))));
    }catch(e){if(same())setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context){
    final theme=Theme.of(context),colors=theme.colorScheme;
    final kinds=StudentAdminKind.values.where((k)=>k.tab==widget.tab&&(k!=StudentAdminKind.history||widget.role=='owner')).toList();
    return ListView(padding:const EdgeInsets.fromLTRB(12,10,12,24),children:[
      Text(switch(widget.tab){1=>'Application forms and student records',2=>'Enrollment and promotion records',_=>'Official correspondence templates'},
        style:theme.textTheme.titleSmall),
      const SizedBox(height:3),
      Text('Choose a document. Print a blank form or fill it from verified school records.',style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant)),
      if(_busy)const Padding(padding:EdgeInsets.symmetric(vertical:6),child:LinearProgressIndicator()),
      if(_error!=null)Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Text(_error!,style:TextStyle(color:colors.error))),
      const SizedBox(height:6),
      for(final k in kinds)Card(margin:const EdgeInsets.only(bottom:8),clipBehavior:Clip.antiAlias,child:Column(children:[
        ListTile(dense:true,leading:Container(width:38,height:38,decoration:BoxDecoration(color:colors.primaryContainer,borderRadius:BorderRadius.circular(10)),
          child:Icon(_icon(k),color:colors.onPrimaryContainer,size:21)),
          title:Text(k.title,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text(k.description),
          trailing:Icon(_selected==k?Icons.expand_less:Icons.expand_more),onTap:_busy?null:()=>setState(()=>_selected=_selected==k?null:k)),
        if(_selected==k)Padding(padding:const EdgeInsets.fromLTRB(12,0,12,10),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          const Divider(height:8),
          Wrap(spacing:8,runSpacing:4,children:[
            if(k.blankAllowed)OutlinedButton.icon(onPressed:_busy?null:()=>_generate(k,true),icon:const Icon(Icons.description_outlined,size:17),label:Text(k.tab==3?'Write letter manually':'Blank PDF')),
            if(k.autoAllowed)FilledButton.tonalIcon(onPressed:_busy||(widget.scoped&&k==StudentAdminKind.register)?null:()=>_generate(k,false),
              icon:const Icon(Icons.picture_as_pdf_outlined,size:17),label:Text(k==StudentAdminKind.register?'Select class':(k.tab==3||k==StudentAdminKind.verification)?'Select student & write':'Auto-fill PDF')),
          ]),
          if(k==StudentAdminKind.admission)Text('Confidential blank application for new students. Admission and roll numbers are issued by the app; use enrollment verification for admitted students.',style:theme.textTheme.bodySmall),
          if(widget.scoped&&k==StudentAdminKind.register)const Text('For a complete class register, open Documents Center from the dashboard.'),
          if([StudentAdminKind.clearance,StudentAdminKind.leave,StudentAdminKind.warning,StudentAdminKind.meeting].contains(k))
            Text('Only identity fields are filled. Write and verify all letter text in the shared editor.',style:theme.textTheme.bodySmall),
        ])),
      ])),
      if(widget.tab==2&&widget.role!='owner')const Text('Promotion history is available to the owner under existing permissions.'),
      if(widget.onRefresh!=null)TextButton.icon(onPressed:_busy?null:widget.onRefresh,icon:const Icon(Icons.refresh),label:const Text('Refresh student records')),
    ]);
  }
}
