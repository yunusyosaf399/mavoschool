import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../data/award_certificate_pdf.dart';
import '../data/student_documents_repository.dart';
import '../data/school_errors.dart';
import 'school_print_wizard.dart';

class AwardCertificatePage extends StatefulWidget {
  const AwardCertificatePage({super.key,required this.student,required this.role,required this.type});
  final StudentDocumentFolder student;
  final String role;
  final AwardCertificateType type;
  @override
  State<AwardCertificatePage> createState()=>_AwardCertificatePageState();
}

class _AwardCertificatePageState extends State<AwardCertificatePage>{
  AwardCertificateTemplate? _template;
  late final _award=TextEditingController(text:widget.type.defaultAwardName);
  final _context=TextEditingController();
  final _form=GlobalKey<FormState>();
  late DateTime _date=DateTime.now().toUtc().add(const Duration(hours:5));
  bool _verified=false,_busy=false;

  @override
  void dispose(){_award.dispose();_context.dispose();super.dispose();}
  String get _dateLabel=>'${_date.day.toString().padLeft(2,'0')}-${_date.month.toString().padLeft(2,'0')}-${_date.year}';
  void _message(String value){
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));
  }
  Future<void> _pickDate()async{
    final day=await showDatePicker(context:context,initialDate:DateTime(_date.year,_date.month,_date.day),
      firstDate:DateTime(2000),lastDate:DateTime(2100));
    if(day!=null&&mounted)setState((){_date=day;_verified=false;});
  }
  Future<void> _generate()async{
    final template=_template;
    if(_busy||template==null||!_verified||!canManageStudentDocuments(widget.role)||
      !(_form.currentState?.validate()??false))return;
    setState(()=>_busy=true);
    try{
      final uid=FirebaseAuth.instance.currentUser?.uid;
      if(uid==null)throw StateError('Sign in again.');
      final db=FirebaseFirestore.instance;
      const server=GetOptions(source:Source.server);
      final doc=await db.collection('students').doc(widget.student.id).get(server).timeout(const Duration(seconds:20));
      final d=doc.data();
      if(d==null||doc.metadata.isFromCache||doc.metadata.hasPendingWrites||
        d['status']=='draft'||(d['fullName']??'').toString().trim().isEmpty||
        (d['fullName']??'').toString().trim()!=widget.student.name){
        throw StateError('Student details changed or are not verified. Refresh Student Documents.');
      }
      final classId=(d['classId']??'').toString();
      final classes=<String,String>{};
      if(classId.isNotEmpty){
        final klass=await db.collection('classes').doc(classId).get(server).timeout(const Duration(seconds:15));
        if(klass.metadata.isFromCache||klass.metadata.hasPendingWrites)throw StateError('Class records are not verified.');
        final k=klass.data();
        if(k!=null)classes[classId]=[k['name'],k['section']].where((v)=>v!=null&&v.toString().trim().isNotEmpty).join(' – ');
      }
      final fresh=StudentDocumentFolder.fromData(doc.id,d,classes);
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      final data=AwardCertificateData(type:widget.type,studentName:fresh.name,className:fresh.classLabel,
        registrationNo:fresh.registrationNo,awardName:_award.text.trim(),context:_context.text.trim(),date:_dateLabel);
      final bytes=await AwardCertificatePdf.build(template,data);
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=uid)return;
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(
        bytes:bytes,name:widget.type.label+' - '+fresh.registrationNo)));
    }catch(error){_message(schoolErrorMessage(error));}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Widget _templateCard(AwardCertificateTemplate template){
    final active=_template?.id==template.id;
    final theme=Theme.of(context);
    return Card(clipBehavior:Clip.antiAlias,shape:RoundedRectangleBorder(
      borderRadius:BorderRadius.circular(12),side:BorderSide(color:active?theme.colorScheme.primary:theme.colorScheme.outlineVariant,
        width:active?2:1)),
      child:InkWell(onTap:_busy?null:()=>setState((){_template=template;_verified=false;}),
        child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Expanded(child:Padding(padding:const EdgeInsets.all(6),child:Image.asset(template.asset,fit:BoxFit.contain,
            errorBuilder:(_,__,___)=>const Center(child:Text('Template unavailable'))))),
          Padding(padding:const EdgeInsets.fromLTRB(10,4,10,8),child:Row(children:[
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(template.name,style:theme.textTheme.titleSmall,maxLines:1,overflow:TextOverflow.ellipsis),
              Text(template.portrait?'A4 portrait':'A4 landscape',style:theme.textTheme.bodySmall),
            ])),
            Icon(active?Icons.check_circle:Icons.radio_button_unchecked,color:active?theme.colorScheme.primary:null),
          ])),
        ])));
  }

  @override
  Widget build(BuildContext context){
    if(!canManageStudentDocuments(widget.role))return const Scaffold(body:Center(child:Text('Access denied.')));
    final type=widget.type;
    return Scaffold(appBar:AppBar(title:Text(type.label)),body:SafeArea(child:ListView(
      padding:const EdgeInsets.all(16),children:[
        Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1100),
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text(widget.student.name,style:Theme.of(context).textTheme.titleLarge),
            Text(widget.student.classLabel+' · '+widget.student.registrationNo),
            const SizedBox(height:16),
            Text('1. Choose a certificate design',style:Theme.of(context).textTheme.titleMedium),
            const SizedBox(height:8),
            LayoutBuilder(builder:(context,c)=>GridView.count(
              crossAxisCount:c.maxWidth>=850?3:c.maxWidth>=350?2:1,
              childAspectRatio:c.maxWidth>=850?1.36:1.04,
              crossAxisSpacing:8,mainAxisSpacing:8,shrinkWrap:true,
              physics:const NeverScrollableScrollPhysics(),
              children:awardCertificateTemplates.map(_templateCard).toList())),
            const SizedBox(height:20),
            Text('2. Confirm award details',style:Theme.of(context).textTheme.titleMedium),
            const SizedBox(height:10),
            Form(key:_form,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              TextFormField(controller:_award,enabled:!_busy,maxLength:80,
                readOnly:const [AwardCertificateType.first,AwardCertificateType.second,AwardCertificateType.third].contains(type),
                decoration:const InputDecoration(labelText:'Award name',border:OutlineInputBorder()),
                validator:(v)=>(v??'').trim().isEmpty?'Enter an award name':null,
                onChanged:(_)=>setState(()=>_verified=false)),
              const SizedBox(height:8),
              TextFormField(controller:_context,enabled:!_busy,maxLength:140,maxLines:2,
                decoration:InputDecoration(labelText:type==AwardCertificateType.character?'Period / occasion (optional)':'Subject, competition, event or achievement',
                  border:const OutlineInputBorder()),
                validator:(v)=>type!=AwardCertificateType.character&&(v??'').trim().isEmpty?'Enter verified achievement details':null,
                onChanged:(_)=>setState(()=>_verified=false)),
              ListTile(contentPadding:EdgeInsets.zero,title:const Text('Date of issue'),subtitle:Text(_dateLabel),
                trailing:const Icon(Icons.calendar_today_outlined),onTap:_busy?null:_pickDate),
              CheckboxListTile(contentPadding:EdgeInsets.zero,value:_verified,
                title:const Text('I confirm that the conduct, achievement or position stated is verified.'),
                subtitle:const Text('Awards are reviewed by the issuer; positions are not calculated automatically.'),
                onChanged:_busy?null:(v)=>setState(()=>_verified=v??false)),
              if(_busy)const LinearProgressIndicator(),
              const SizedBox(height:12),
              FilledButton.icon(onPressed:_busy||_template==null||!_verified?null:_generate,
                icon:const Icon(Icons.picture_as_pdf_outlined),
                label:Text(_busy?'Preparing certificate…':'Generate certificate & preview')),
              const SizedBox(height:6),
              const Text('A4 PDF. Your original school leaving and enrollment certificates remain separate. Award PDFs are generated on demand; no new issuance record is saved.'),
            ])),
          ]))),
      ])));
  }
}
