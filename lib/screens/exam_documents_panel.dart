import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../data/exam_documents_repository.dart';
import '../data/exam_document_print.dart';
import '../data/school_errors.dart';
import '../data/admission_storage.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import 'student_avatar.dart';
import 'school_print_wizard.dart';

class ExamDocumentsPanel extends StatefulWidget {
  const ExamDocumentsPanel({super.key,required this.role,required this.kind,this.tenant});
  final SchoolTenantScope? tenant;
  final String role;
  final ExamDocumentKind kind;
  @override
  State<ExamDocumentsPanel> createState()=>_ExamDocumentsPanelState();
}
class _ExamDocumentsPanelState extends State<ExamDocumentsPanel>{
  late final _repo=ExamDocumentsRepository(tenant:widget.tenant);
  late Future<List<ExamDocumentPaper>> _papers=_repo.papers(widget.role);
  String? _session,_classId,_paperId;
  bool _busy=false;
  String _progress='';
  bool get _blank=>widget.kind==ExamDocumentKind.marks;
  ExamDocumentData? _data;
  final _selected=<String>{};
  String get _title=>switch(widget.kind){
    ExamDocumentKind.marks=>'Marks sheet',
    ExamDocumentKind.attendance=>'Exam attendance sheet',
    ExamDocumentKind.slips=>'Roll number slips',
  };
  bool get _slips=>widget.kind==ExamDocumentKind.slips;
  void _message(String value){
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));
  }
  void _clear(){_data=null;_selected.clear();}
  void _refresh()=>setState((){
    _session=null;_classId=null;_paperId=null;_clear();
    _papers=_repo.papers(widget.role);
  });
  Future<void> _load(List<ExamDocumentPaper> papers)async{
    if(_busy)return;
    final uid=FirebaseAuth.instance.currentUser?.uid;
    setState((){_busy=true;_clear();});
    try{
      final data=_slips?await _repo.loadSlips(widget.role,papers.map((p)=>p.id).toList()):
        await _repo.loadPaper(widget.role,_paperId!,widget.kind,blankMarks:_blank);
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      setState((){_data=data;_selected.addAll(data.students.map((s)=>s.id));});
    }catch(error){_message(schoolErrorMessage(error));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<Map<String,Uint8List>> _loadSlipPhotos(String uid,List<ExamDocumentStudent> students)async{
    final photos=<String,Uint8List>{};
    final storage=AdmissionStorage(tenant:widget.tenant);
    if(!storage.configured){storage.close();return photos;}
    try{
      // Fetch fresh photos only for selected students, via the authorized
      // photo-only endpoint. Never copy images into Firestore or a public URL.
      for(var i=0;i<students.length;i+=4){
        if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School account changed.');
        final group=students.skip(i).take(4);
        setState(()=>_progress='Loading student photos: '+i.toString()+' / '+students.length.toString());
        await Future.wait(group.map((student)async{
          try{
            final Uint8List bytes;
            if(widget.tenant!=null){final path=await _repo.photoPath(widget.role,student.id);if(path==null)return;bytes=await storage.downloadFile(path);}
            else{bytes=await storage.downloadStudentPhoto(student.id);}
            if(FirebaseAuth.instance.currentUser?.uid==uid&&bytes.isNotEmpty&&
                bytes.length<=AdmissionStorage.maxPhotoBytes)photos[student.id]=bytes;
          }catch(_){/* Missing or unavailable photo: print a placeholder. */}
        }));
      }
      if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('School account changed.');
      return photos;
    }finally{storage.close();}
  }
  Future<void> _print()async{
    final source=_data;
    if(_busy||source==null||(_slips&&_selected.isEmpty))return;
    final uid=FirebaseAuth.instance.currentUser?.uid;
    setState(()=>_busy=true);
    try{
      final fresh=_slips?await _repo.loadSlips(widget.role,source.papers.map((p)=>p.id).toList()):
        await _repo.loadPaper(widget.role,source.paper.id,widget.kind,blankMarks:_blank);
      if(!mounted||uid==null||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      final selected=fresh.students.where((s)=>!_slips||_selected.contains(s.id)).toList();
      if(selected.isEmpty||(_slips&&selected.length!=_selected.length))throw StateError('Student roster changed. Load the document again.');
      final output=ExamDocumentData(papers:fresh.papers,students:selected,scores:fresh.scores,
        remarks:fresh.remarks,policy:fresh.policy,warnings:fresh.warnings,blankMarks:fresh.blankMarks);
      RegisteredPrintIdentity? branding;Uint8List? logo;
      if(widget.tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:widget.tenant!.schoolId);if(verified.uid!=uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
      final photos=_slips?await _loadSlipPhotos(uid,selected):<String,Uint8List>{};
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      setState(()=>_progress='Generating PDF…');
      if(widget.tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:widget.tenant!.schoolId);if(verified.uid!=uid)throw StateError('School session changed.');}
      final bytes=await ExamDocumentPrint.build(widget.kind,output,photos:photos,branding:branding,registeredLogo:logo);
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      if(_slips&&photos.length<selected.length){
        _message((selected.length-photos.length).toString()+' student photo(s) unavailable. Placeholder boxes will be printed.');
      }
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(
        bytes:bytes,name:_title+' - '+fresh.paper.className)));
    }catch(error){_message(schoolErrorMessage(error));}
    finally{if(mounted)setState((){_busy=false;_progress='';});}
  }
  Widget _choice(String label,String? value,Map<String,String> items,ValueChanged<String?> changed)=>
    DropdownButtonFormField<String>(
      key:ValueKey(label+(value??'')+items.keys.join('|')),
      initialValue:items.containsKey(value)?value:null,isExpanded:true,
      decoration:InputDecoration(labelText:label,border:const OutlineInputBorder(),isDense:true),
      items:[for(final e in items.entries)DropdownMenuItem(value:e.key,
        child:Text(e.value,overflow:TextOverflow.ellipsis,maxLines:1))],
      onChanged:_busy||items.isEmpty?null:changed,
    );
  @override Widget build(BuildContext context)=>FutureBuilder<List<ExamDocumentPaper>>(
    future:_papers,builder:(context,snapshot){
      if(widget.tenant!=null&&FirebaseAuth.instance.currentUser?.uid!=widget.tenant!.uid)return const Center(child:Text('School session changed.'));
      if(snapshot.hasError)return Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
        Text(schoolErrorMessage(snapshot.error!)),TextButton(onPressed:_refresh,child:const Text('Retry')),
      ]));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final all=snapshot.data!.where((p)=>!_slips||p.available).toList();
      final sessions=<String,String>{for(final p in all)p.session:p.title+' ('+p.date+')'};
      final scoped=all.where((p)=>p.session==_session).toList();
      final classes=<String,String>{for(final p in scoped)p.classId:p.className};
      final papers=scoped.where((p)=>p.classId==_classId).toList();
      final labels={for(final p in papers)p.id:p.subject+' • '+p.date+' • '+examDocText(p.data['paperType'])};
      final data=_data;
      return ListView(padding:const EdgeInsets.fromLTRB(14,12,14,24),children:[
        Row(children:[
          Expanded(child:Text(_title,style:Theme.of(context).textTheme.titleLarge)),
          IconButton(onPressed:_busy?null:_refresh,icon:const Icon(Icons.refresh),tooltip:'Refresh examination list'),
        ]),
        Text(_slips?'Select a class examination to print each student’s complete scheduled papers, two slips per A4 page.':
          widget.kind==ExamDocumentKind.marks?'Select a paper to print a blank marks register for the subject teacher to complete by hand.':
          'Select a paper to print its invigilation attendance and signature register.'),
        const SizedBox(height:12),
        if(all.isEmpty)const Text('No examinations available. Create and publish a paper first.'),
        _choice('Examination / session',_session,sessions,(v)=>setState((){
          _session=v;_classId=null;_paperId=null;_clear();
        })),
        const SizedBox(height:8),
        _choice('Class',_classId,classes,(v)=>setState((){_classId=v;_paperId=null;_clear();})),
        if(!_slips)...[
          const SizedBox(height:8),
          _choice('Subject / paper',_paperId,labels,(v)=>setState((){_paperId=v;_clear();})),
        ],
        if(widget.kind==ExamDocumentKind.marks)const Padding(
          padding:EdgeInsets.symmetric(vertical:8),
          child:Text('Student details and total marks are prefilled. Obtained marks, weightage, grades and remarks remain blank for handwritten marking.')),
        const SizedBox(height:10),
        FilledButton.icon(onPressed:_busy||(_slips?papers.isEmpty:_paperId==null)?null:()=>_load(papers),
          icon:const Icon(Icons.fact_check_outlined),label:const Text('Load school records')),
        if(_busy)const Padding(padding:EdgeInsets.symmetric(vertical:10),child:LinearProgressIndicator()),
        if(_busy&&_progress.isNotEmpty)Text(_progress),
        if(data!=null)...[
          const SizedBox(height:12),
          Text(data.paper.title+' · '+data.paper.className,style:Theme.of(context).textTheme.titleMedium),
          Text(data.students.length.toString()+' students · '+data.papers.length.toString()+' paper(s)'),
          for(final warning in data.warnings)Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Text(warning,style:Theme.of(context).textTheme.bodySmall)),
          if(_slips)...[
            Row(children:[
              Expanded(child:Text(_selected.length.toString()+' selected · '+((_selected.length+1)~/2).toString()+' A4 pages')),
              TextButton(onPressed:_busy?null:()=>setState((){
                if(_selected.length==data.students.length){_selected.clear();}
                else{_selected.addAll(data.students.map((s)=>s.id));}
              }),child:Text(_selected.length==data.students.length?'Clear all':'Select all')),
            ]),
            for(final student in data.students)CheckboxListTile(
              dense:true,contentPadding:EdgeInsets.zero,title:Text(student.name),
              secondary:StudentAvatar(studentId:student.id,name:student.name,tenant:widget.tenant),
              subtitle:Text('Roll No. '+student.roll),value:_selected.contains(student.id),
              onChanged:_busy?null:(v)=>setState((){
                if(v==true){_selected.add(student.id);}else{_selected.remove(student.id);}
              })),
          ]else...[
            if(widget.kind==ExamDocumentKind.marks)const Text('Manual marking register'),
            SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(
              columns:[
                const DataColumn(label:Text('Roll No.')),const DataColumn(label:Text('Student')),
                if(widget.kind==ExamDocumentKind.marks)...[
                  const DataColumn(label:Text('Class')),const DataColumn(label:Text('Subject')),
                  const DataColumn(label:Text('Obtained')),const DataColumn(label:Text('Total')),
                  const DataColumn(label:Text('Weightage (%)')),
                  const DataColumn(label:Text('Grade')),const DataColumn(label:Text('Remarks')),
                ],
              ],
              rows:[for(final student in data.students)DataRow(cells:[
                DataCell(Text(student.roll)),DataCell(Text(student.name)),
                if(widget.kind==ExamDocumentKind.marks)...[
                  DataCell(Text(data.paper.className)),DataCell(Text(data.paper.subject)),
                  const DataCell(Text('')),
                  DataCell(Text(examDocNumber(data.paper.maximum))),const DataCell(Text('')),
                  const DataCell(Text('')),const DataCell(Text('')),
                ],
              ])],
            )),
          ],
          const SizedBox(height:12),
          FilledButton.icon(onPressed:_busy||(_slips&&_selected.isEmpty)?null:_print,
            icon:const Icon(Icons.picture_as_pdf_outlined),label:const Text('Generate PDF & print')),
        ],
      ]);
    });
}
