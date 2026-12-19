import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/staff_admin_documents.dart';
import '../data/staff_repository.dart';
import '../data/student_documents_repository.dart';
import '../data/school_errors.dart';
import 'school_print_wizard.dart';
import 'school_letter_editor.dart';
import '../data/bilingual_admission_pdf.dart';
import '../data/admission_storage.dart';
import '../data/school_user_service.dart';

class StaffDocumentGeneratorPage extends StatefulWidget{
  const StaffDocumentGeneratorPage({super.key,required this.role,this.initialGenerator=''});
  final String role,initialGenerator;
  @override State<StaffDocumentGeneratorPage> createState()=>_StaffDocumentGeneratorPageState();
}
class _StaffDocumentGeneratorPageState extends State<StaffDocumentGeneratorPage>{
  late StaffDocumentKind? _selected=StaffDocumentKind.values.where((k)=>k.name==widget.initialGenerator).firstOrNull;
  bool _busy=false;String? _error;
  static const _server=GetOptions(source:Source.server);
  Future<List<StaffMember>> _load(bool activeOnly)async{
    final base=FirebaseFirestore.instance.collection('staff');
    final query=activeOnly?base.where('active',isEqualTo:true):base;
    final rows=await query.limit(1001).get(_server).timeout(const Duration(seconds:25));
    if(rows.docs.length>1000)throw StateError('Staff directory exceeds the safe selection limit.');
    return rows.docs.map(StaffMember.fromSnapshot).where((m)=>!activeOnly||m.active).toList()
      ..sort((a,b)=>a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));
  }
  Future<List<StaffMember>?> _pick(List<StaffMember> rows,{required bool multiple})async{
    if(rows.isEmpty)throw StateError('No eligible staff records found.');
    String q='';final selected=<String>{};
    return showDialog<List<StaffMember>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:Text(multiple?'Select staff (up to 60)':'Choose staff member'),
      content:SizedBox(width:490,height:370,child:Column(children:[
        TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Name, employee number or role'),onChanged:(v)=>refresh(()=>q=v.toLowerCase().trim())),
        const SizedBox(height:6),
        if(multiple)Text('${selected.length} selected'),
        Expanded(child:ListView(children:[for(final m in rows.where((m)=>'${m.fullName} ${m.staffNo} ${m.designation} ${staffTypes[m.roleType]??m.roleType}'.toLowerCase().contains(q)))
          if(multiple)CheckboxListTile(dense:true,value:selected.contains(m.id),title:Text(m.fullName),subtitle:Text('${m.staffNo} · ${m.designation}'),
            onChanged:(v)=>refresh((){if(v==true&&selected.length<60){selected.add(m.id);}else if(v==false){selected.remove(m.id);}}))
          else ListTile(dense:true,title:Text(m.fullName),subtitle:Text('${m.staffNo} · ${m.designation}${m.active?'':' · Inactive'}'),
            onTap:()=>Navigator.pop(ctx,[m])),
        ])),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        if(multiple)FilledButton(onPressed:selected.isEmpty?null:()=>Navigator.pop(ctx,rows.where((m)=>selected.contains(m.id)).toList()),child:const Text('Continue')),
      ])));
  }
  Future<void> _signedContract({required bool upload})async{
    if(_busy||widget.role!='owner'||FirebaseAuth.instance.currentUser?.uid!=schoolOwnerUid)return;
    setState((){_busy=true;_error=null;});
    final storage=AdmissionStorage();
    try{
      final rows=await _load(false);
      if(!mounted||FirebaseAuth.instance.currentUser?.uid!=schoolOwnerUid)return;
      final picked=await _pick(rows,multiple:false);
      if(picked==null||!mounted)return;
      final staff=picked.single;
      if(upload){
        final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
          title:const Text('Upload signed contract'),content:Text('Upload the signed PDF for '+staff.fullName+'. This replaces any previous signed contract for this employee. Keep a separate archive if needed.'),
          actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Choose PDF'))]));
        if(confirmed!=true||!mounted||FirebaseAuth.instance.currentUser?.uid!=schoolOwnerUid)return;
      }
      final done=upload?await storage.uploadSignedContract(staff.id):await storage.saveSignedContract(staff.id);
      if(done&&mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(upload?'Signed contract uploaded.':'Signed contract saved.')));
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{storage.close();if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _generate(StaffDocumentKind kind,bool blank,{bool electronic=false})async{
    if(_busy||!canManageStudentDocuments(widget.role)||(kind==StaffDocumentKind.contract&&!blank)||kind==StaffDocumentKind.idCard)return;
    final uid=FirebaseAuth.instance.currentUser?.uid;if(uid==null)return;
    bool same()=>mounted&&FirebaseAuth.instance.currentUser?.uid==uid;
    setState((){_busy=true;_error=null;});
    try{
      List<StaffMember> selected=[];
      if(!blank&&kind!=StaffDocumentKind.appointment){
        final rows=await _load(kind==StaffDocumentKind.verification);
        if(!same())return;
        final picked=await _pick(rows,multiple:false);
        if(picked==null||!same())return;
        // Re-read each selected record from the server before printing.
        for(final m in picked){
          final row=await FirebaseFirestore.instance.collection('staff').doc(m.id).get(_server).timeout(const Duration(seconds:15));
          if(!same())return;
          if(!row.exists)throw StateError('Staff record is no longer available.');
          selected.add(StaffMember.fromSnapshot(row));
        }
      }
      final m=selected.firstOrNull;
      final letter=kind==StaffDocumentKind.appointment||kind==StaffDocumentKind.experience||
        kind==StaffDocumentKind.verification||kind==StaffDocumentKind.leave||
        kind==StaffDocumentKind.resignation||kind==StaffDocumentKind.relieving||
        (kind==StaffDocumentKind.contract&&electronic);
      Uint8List? bytes;
      if(letter){
        final title=switch(kind){
          StaffDocumentKind.appointment=>'تقرری کا خط',
          StaffDocumentKind.experience=>'تجربے کا سرٹیفکیٹ',
          StaffDocumentKind.contract=>'معاہدہ ملازمت',
          StaffDocumentKind.resignation=>'استعفیٰ',
          StaffDocumentKind.leave=>'چھٹی کی منظوری',
          StaffDocumentKind.verification=>'ملازمت کی تصدیق',
          _=>'فراغت کا سرٹیفکیٹ',
        };
        bytes=await Navigator.of(context).push<Uint8List>(MaterialPageRoute(builder:(_)=>SchoolLetterEditor(
          title:kind.title,urduTitle:title,experience:kind==StaffDocumentKind.experience,
          contract:kind==StaffDocumentKind.contract,employeeSigned:kind==StaffDocumentKind.resignation,
          fields:kind==StaffDocumentKind.contract?{for(final key in [...contractIdentityFields.keys,...contractPayFields.keys,...contractExtraFields.keys])key:''}:{'Employee name':m?.fullName??'','Designation':m?.designation??'',
            if(kind==StaffDocumentKind.appointment||kind==StaffDocumentKind.contract)...{
              'Email':'','Phone':'','Address':'','Joining date':'','Employment type':'',
              'Salary / pay frequency':'','Working hours':'','Reporting officer':'',
            }else if(kind==StaffDocumentKind.experience)...{
              'Service start':m?.joinDate??'','Service end / through':'','Father / guardian name':m?.guardianName??'','Address':m?.presentAddress.isNotEmpty==true?m!.presentAddress:m?.address??'',
            }else if(m!=null)'Employee number':m.staffNo,
            if(kind==StaffDocumentKind.resignation)'Last working day':'',
            if(kind!=StaffDocumentKind.experience)'Reference':'',
          })));
      }else{
        bytes=await StaffAdminPdf.build(makeStaffDocument(kind,blank:blank,staff:m));
      }
      if(bytes==null||!same())return;
      final output=bytes;
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:output,
        name:kind.title+(blank?' - Manual':m!=null?' - '+m.staffNo:''))));
    }catch(e){if(same())setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context){
    final theme=Theme.of(context),c=theme.colorScheme;
    if(!canManageStudentDocuments(widget.role))return const Center(child:Text('Staff documents require owner or principal access.'));
    return ListView(padding:const EdgeInsets.fromLTRB(12,10,12,24),children:[
      Text('Staff identity & employment',style:theme.textTheme.titleSmall),
      const SizedBox(height:4),
      Text('Generate forms and letters. New appointment and contract details are entered manually.',style:theme.textTheme.bodySmall),
      if(_busy)const Padding(padding:EdgeInsets.symmetric(vertical:6),child:LinearProgressIndicator()),
      if(_error!=null)Text(_error!,style:TextStyle(color:c.error)),
      for(final k in StaffDocumentKind.values.where((k)=>k!=StaffDocumentKind.idCard))...[
        if(k==StaffDocumentKind.appointment)Padding(padding:const EdgeInsets.only(top:12,bottom:4),child:Text('Employment & correspondence',style:theme.textTheme.titleSmall)),
        Card(margin:const EdgeInsets.only(bottom:8),child:Column(children:[
          ListTile(dense:true,leading:Container(width:38,height:38,decoration:BoxDecoration(color:c.primaryContainer,borderRadius:BorderRadius.circular(10)),
            child:Icon(k==StaffDocumentKind.idCard?Icons.badge_outlined:k==StaffDocumentKind.registration?Icons.assignment_outlined:Icons.description_outlined,color:c.onPrimaryContainer,size:21)),
            title:Text(k.title,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text(k.description),
            trailing:Icon(_selected==k?Icons.expand_less:Icons.expand_more),onTap:_busy?null:()=>setState(()=>_selected=_selected==k?null:k)),
          if(_selected==k)Padding(padding:const EdgeInsets.fromLTRB(12,0,12,10),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Divider(height:8),
            Wrap(spacing:8,runSpacing:4,children:[
              if(k.blankAllowed||k==StaffDocumentKind.experience)OutlinedButton.icon(onPressed:_busy?null:()=>_generate(k,true),icon:const Icon(Icons.description_outlined,size:17),label:Text(k==StaffDocumentKind.contract?'Handwritten contract':k==StaffDocumentKind.registration?'Blank PDF':'Write manually')),
              if(k==StaffDocumentKind.contract)FilledButton.tonalIcon(onPressed:_busy?null:()=>_generate(k,true,electronic:true),icon:const Icon(Icons.edit_outlined),label:const Text('Type contract')),
              if(k==StaffDocumentKind.contract&&widget.role=='owner')...[
                FilledButton.tonalIcon(onPressed:_busy?null:()=>_signedContract(upload:true),icon:const Icon(Icons.upload_file),label:const Text('Upload signed PDF')),
                OutlinedButton.icon(onPressed:_busy?null:()=>_signedContract(upload:false),icon:const Icon(Icons.download),label:const Text('Download signed PDF')),
              ],
              if(k!=StaffDocumentKind.contract&&k!=StaffDocumentKind.appointment)FilledButton.tonalIcon(onPressed:_busy?null:()=>_generate(k,false),icon:const Icon(Icons.picture_as_pdf_outlined,size:17),
                label:Text(k==StaffDocumentKind.registration||k==StaffDocumentKind.service?'Auto-fill PDF':'Select staff & write')),
            ]),
            if(k==StaffDocumentKind.experience)Text('Select verified dates and a performance template, or write your own paragraph. Preview and sign the letter before issuing.',style:theme.textTheme.bodySmall)
            else if(k!=StaffDocumentKind.idCard)Text('Review and complete office fields before signing. No database changes.',style:theme.textTheme.bodySmall),
          ])),
        ])),
      ],
    ]);
  }
}
