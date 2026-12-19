import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'school_print_assets.dart';
import 'school_print_identity.dart';
import 'student_documents_repository.dart';
import 'admission_repository.dart';
import 'bilingual_admission_pdf.dart';

enum StudentAdminKind {
  admission('Admission application form','Confidential blank application for prospective students',1,true,false),
  profile('Student profile','Personal, guardian and academic record',1,false,true),
  register('Class enrollment register','Active students or blank handwriting register',2,true,true),
  history('Promotion & enrollment history','Recorded transitions between classes',2,false,true),
  verification('Student verification certificate','Enrollment verification / bonafide certificate',3,false,true),
  clearance('No-dues clearance form','Manual accounts and department clearance',3,true,true),
  leave('Student leave approval letter','Manually verify the approved request and dates',3,true,true),
  meeting('Parent–teacher meeting notice','Meeting date, venue and discussion details',3,true,true),
  warning('Student warning letter','Record the facts and authorized follow-up',3,true,true);
  const StudentAdminKind(this.title,this.description,this.tab,this.blankAllowed,this.autoAllowed);
  final String title,description;
  final int tab;
  final bool blankAllowed,autoAllowed;
}
typedef AdminField=({String label,String value});
typedef AdminSection=({String title,List<AdminField> fields});
class StudentAdminPrintData {
  const StudentAdminPrintData({required this.kind,required this.blank,required this.sections,
    this.columns=const [],this.rows=const [],this.note='',this.statement='',this.signatures=const [],
    this.landscape=false,this.subtitle='',this.generated=''});
  final StudentAdminKind kind;
  final bool blank,landscape;
  final List<AdminSection> sections;
  final List<String> columns,signatures;
  final List<List<String>> rows;
  final String note,statement,subtitle,generated;
}
String _text(Object? value)=>value?.toString().trim()??'';
String _or(String a,String b)=>a.isEmpty?b:a;
String _day(Object? value)=>_text(value);
/// Only the explicitly selected administrative fields are included.
StudentAdminPrintData makeStudentAdminDocument(StudentAdminKind kind,{
  required bool blank, StudentDocumentFolder? student,Map<String,dynamic> record=const {},
  List<StudentDocumentFolder> roster=const [],List<Map<String,dynamic>> history=const [],
  String classLabel='',String generated='',
}){
  if(kind==StudentAdminKind.admission&&!blank)throw ArgumentError('Admission applications are blank only. Use enrollment verification for existing students.');
  if(blank&&!kind.blankAllowed)throw ArgumentError('This document requires an existing school record.');
  if(!blank&&kind!=StudentAdminKind.register&&(student==null||student.status=='draft'||student.status.isEmpty))throw ArgumentError('Select an admitted student.');
  if(kind==StudentAdminKind.verification&&student?.active!=true)throw ArgumentError('Enrollment verification requires an active student.');
  if(kind==StudentAdminKind.register&&!blank&&(classLabel.isEmpty||roster.isEmpty))throw ArgumentError('Select a class with admitted students.');
  final details=blank?const <String,Map<String,String>>{}:AdmissionRecord.parseDetails(record);
  String field(String s,String k)=>_text(details[s]?[k]);
  AdminField item(String label,String? value)=> (label:label,value:blank?'':value??'');
  AdminField manual(String label)=>(label:label,value:'');
  AdminSection section(String title,List<AdminField> fields)=>(title:title,fields:fields);
  final identity=section('Student identity',[
    item('Full name',student?.name),item('Admission / registration no.',student?.registrationNo),
    item('Roll number',student?.rollNo),item('Class & section',student?.classLabel),
    item('Date of birth',_or(field('student','dateOfBirth'),student?.dateOfBirth??'')),
    item('Gender',_or(field('student','gender'),_text(record['gender']))),
  ]);
  final guardian=section('Parent / guardian',[
    item('Guardian name',student?.guardianName),item('Relationship',field('guardian','relationship')),
    item('Primary phone',_or(field('guardian','phone'),_text(record['guardianPhone']))),
    item('Emergency phone',field('guardian','emergencyPhone')),item('Guardian email',field('guardian','email')),
    item('Occupation',field('guardian','occupation')),
  ]);
  final address=section('Contact & residence',[
    item('Street / house',field('contact','street')),item('Area / neighborhood',field('contact','neighborhood')),
    item('City',field('contact','city')),item('Postal code',field('contact','postalCode')),
    item('Country',field('contact','country')),item('Student phone',field('contact','phone')),
    item('Student email',field('contact','email')),item('Nationality',field('student','nationality')),
  ]);
  final academic=section('Academic placement',[
    item('Academic year',field('academic','academicYear')),item('Term',field('academic','term')),
    item('Campus',_or(field('academic','campus'),student?.campus??'')),item('Admission date',field('academic','admissionDate')),
    item('Previous school',field('academic','previousSchool')),item('Previous grade',field('academic','previousGrade')),
  ]);
  final brief=section('Student details',[
    item('Student name',student?.name),item('Admission no.',student?.registrationNo),
    item('Class & section',student?.classLabel),item('Parent / guardian',student?.guardianName),
  ]);
  StudentAdminPrintData result(List<AdminSection> sections,{List<String> columns=const [],List<List<String>> rows=const [],
    String note='',String statement='',List<String> signatures=const ['Prepared by','Principal / authorized officer'],bool landscape=false,String subtitle=''})=>
    StudentAdminPrintData(kind:kind,blank:blank,sections:sections,columns:columns,rows:rows,note:note,statement:statement,signatures:signatures,
      landscape:landscape,subtitle:subtitle,generated:generated);
  switch(kind){
    case StudentAdminKind.admission:
      return result([
        section('Student identity',[
          for(final label in ['First name','Middle name','Last name','Date of birth','Gender','Nationality','ID document type','Student ID / passport number'])manual(label),
        ]),
        section('Parent / guardian',[
          for(final label in ['Guardian first name','Guardian middle name','Guardian last name','Relationship','Primary phone','Guardian WhatsApp','Emergency phone','Guardian email','Guardian ID / passport number','Occupation'])manual(label),
        ]),
        section('Contact & residence',[
          for(final label in ['Street / house','Area / neighborhood','City','Postal code','Country','Student phone','Student email','Student WhatsApp','Additional emergency phone'])manual(label),
        ]),
        section('Academic placement',[
          for(final label in ['Requested class & section','Campus','Academic year','Term','Previous school','Previous grade','Previous results / transcripts'])manual(label),
        ]),
        section('Health & learning support',[
          for(final label in ['Medical conditions','Allergies / medication alerts','Blood group','Learning needs / accommodations'])manual(label),
        ]),
        section('Office use / document checklist',[
          for(final label in ['Birth certificate / identity checked','Previous school record checked','Transfer certificate checked','Medical report (if relevant)','Student photograph received','Admission decision','Review date'])manual(label),
        ]),
      ],note:'Confidential application only. Admission and roll numbers are assigned by the school application after approval; printing does not enroll a student.',
        statement:'I confirm that the information provided is accurate to the best of my knowledge.',
        signatures:['Parent / guardian','Admissions officer']);
    case StudentAdminKind.profile:
      return result([identity,guardian,address,academic,section('Record status',[item('Status',student!.active?'Active':'Archived'),item('Record reference',student.id)])],
        note:'Internal administrative profile. Blank fields were not recorded. Medical information, identity-document numbers, attached files, financial and marks details are not included.');
    case StudentAdminKind.register:
      final active=blank?<StudentDocumentFolder>[]:roster.where((s)=>s.active&&s.status!='draft').toList()
        ..sort((a,b)=>a.rollNo.compareTo(b.rollNo));
      if(!blank&&active.isEmpty)throw ArgumentError('No active admitted students in this class.');
      if(!blank&&active.any((s)=>s.classLabel!=classLabel))throw ArgumentError('Roster contains a different class.');
      return result([section('Register details',[item('Class & section',classLabel),item('Active enrolled students','${active.length}')])],
        columns:['No.','Admission no.','Roll no.','Student name','Parent / guardian','Remarks'],
        rows:blank?List.generate(25,(i)=>['${i+1}','','','','','']):[
          for(var i=0;i<active.length;i++)['${i+1}',active[i].registrationNo,active[i].rollNo,active[i].name,active[i].guardianName,'']],
        landscape:true,note:blank?'Blank register. Complete by hand.':'Current active enrollment only; archived and draft records excluded.',
        signatures:['Class teacher','Principal / office']);
    case StudentAdminKind.history:
      return result([brief,academic],columns:['Previous class','Previous year','Promoted to','New year','Term','Promotion date'],
        rows:[for(final h in history)[_text(h['fromClassName']),_text((h['previousAcademic'] is Map?h['previousAcademic']['academicYear']:null)),
          _text(h['toClassName']),_text(h['academicYear']),_text(h['term']),_day(h['printClosedDate'])]],
        landscape:true,note:history.isEmpty?'No recorded promotions. Earlier history is not inferred.':'Recorded promotion events only. Original attendance, marks and financial records remain in their respective modules.');
    case StudentAdminKind.verification:
      return result([brief,section('Enrollment information',[
        item('Academic year',field('academic','academicYear')),item('Admission date',field('academic','admissionDate')),
        manual('Purpose / addressee'),manual('Office reference'),
      ])],statement:'According to the current school record, the student identified above is enrolled at The Suffah High School. This verification is valid only after review, signature and school stamp.',
        note:'For verification by the school office; not a leaving certificate or issued result.');
    case StudentAdminKind.clearance:
      return result([brief,section('Department checks — complete after verification',[
        manual('Fee balance / accounts officer'),manual('Library / learning materials'),manual('Inventory / school property'),manual('Other obligations'),
        manual('Final clearance decision'),manual('Date of decision'),
      ])],note:'This is a clearance review form, not proof of no dues. Check all applicable balances and obligations before signing.',
        signatures:['Accounts officer','Principal / authorized officer']);
    case StudentAdminKind.leave:
      return result([brief,section('Leave decision — complete from approved record',[
        manual('Leave request reference'),manual('From date'),manual('To date'),manual('Approved by'),manual('Approval date'),manual('Conditions / remarks'),
      ])],statement:'Complete the details from the authorized leave decision and provide a signed copy to the parent or guardian.',
        note:'This template does not approve leave or modify the attendance record.',signatures:['Prepared by','Authorized reviewer']);
    case StudentAdminKind.meeting:
      return result([brief,section('Meeting arrangements',[
        manual('Date'),manual('Time'),manual('Venue'),manual('Teacher / coordinator'),manual('Meeting purpose'),manual('Contact / confirmation'),
      ])],statement:'Dear Parent / Guardian, you are invited to attend a parent–teacher meeting at the time and place recorded above to discuss your child’s progress and support needs.',
        signatures:['Class teacher','Principal / coordinator']);
    case StudentAdminKind.warning:
      return result([brief,section('School office — complete with verified facts',[
        manual('Date of concern'),manual('Reference'),manual('Observed conduct / concern'),manual('Support and required improvement'),
        manual('Follow-up date'),manual('Parent response / acknowledgment'),
      ])],note:'Use only verified facts and approved school procedures. This template does not record a disciplinary decision in the app.',
        signatures:['Parent / guardian acknowledgment','Principal / authorized officer']);
  }
}

typedef _Assets=({ByteData regular,ByteData bold,ByteData arabic,ByteData icon});
abstract final class StudentAdminPdf {
  static const _navy=PdfColor.fromInt(0xff183853);
  static const _teal=PdfColor.fromInt(0xff207976);
  static const _pale=PdfColor.fromInt(0xffedf5f5);
  static Future<Uint8List> build(StudentAdminPrintData data)async{
    if(data.kind==StudentAdminKind.admission)return BilingualAdmissionPdf.build(
      sections:data.sections,blank:data.blank,generated:data.generated);
    return compute(_render,(data:data,assets:await SchoolPrintAssets.standard()),debugLabel:'student-admin-pdf');
  }
  static pw.Widget _field(AdminField f)=>pw.Expanded(child:pw.Container(
    margin:const pw.EdgeInsets.only(right:5,bottom:5),padding:const pw.EdgeInsets.fromLTRB(7,5,7,5),
    constraints:const pw.BoxConstraints(minHeight:33),
    decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey300,width:.55),borderRadius:pw.BorderRadius.circular(3)),
    child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
      pw.Text(f.label,style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)),
      pw.SizedBox(height:4),pw.Text(f.value.isEmpty?' ':f.value,style:const pw.TextStyle(fontSize:10)),
    ])));
  static pw.Widget _heading(String name)=>pw.Container(
    margin:const pw.EdgeInsets.only(top:9,bottom:5),padding:const pw.EdgeInsets.symmetric(horizontal:8,vertical:5),
    decoration:const pw.BoxDecoration(color:_pale),child:pw.Text(name,style:pw.TextStyle(fontSize:11,color:_navy,fontWeight:pw.FontWeight.bold)));
  static Future<Uint8List> _render(({StudentAdminPrintData data,_Assets assets}) input)async{
    final r=input.data,a=input.assets;
    final doc=pw.Document(title:r.kind.title,author:SchoolPrintIdentity.name,
      theme:pw.ThemeData.withFont(base:pw.Font.ttf(a.regular),bold:pw.Font.ttf(a.bold),fontFallback:[pw.Font.ttf(a.arabic)]));
    final logo=pw.MemoryImage(a.icon.buffer.asUint8List(a.icon.offsetInBytes,a.icon.lengthInBytes));
    doc.addPage(pw.MultiPage(pageFormat:r.landscape?PdfPageFormat.a4.landscape:PdfPageFormat.a4,
      margin:const pw.EdgeInsets.all(28),maxPages:300,
      header:(_)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        pw.Container(height:4,color:_teal),pw.SizedBox(height:9),
        pw.Row(children:[pw.Image(logo,width:45,height:45),pw.SizedBox(width:10),
          pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            pw.Text(SchoolPrintIdentity.name,style:pw.TextStyle(fontSize:18,color:_navy,fontWeight:pw.FontWeight.bold)),
            pw.Text(SchoolPrintIdentity.address+' | '+SchoolPrintIdentity.phones,style:const pw.TextStyle(fontSize:8)),
            pw.Text(SchoolPrintIdentity.email,style:const pw.TextStyle(fontSize:8)),
          ])),
        ]),
        pw.SizedBox(height:9),pw.Divider(color:_teal),pw.Text(r.kind.title,style:pw.TextStyle(fontSize:18,color:_navy,fontWeight:pw.FontWeight.bold)),
        pw.Text(r.blank?'BLANK FORM  |  Complete by hand':'PRE-FILLED  |  Review before signing',style:const pw.TextStyle(fontSize:9,color:_teal)),
        if(r.generated.isNotEmpty)pw.Text('Prepared: '+r.generated+' PKT',style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)),
        pw.SizedBox(height:3),
      ]),
      footer:(context)=>pw.Column(children:[pw.Divider(color:PdfColors.grey300),
        pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
          pw.Text(r.blank?'School office form':'Confidential - authorized school use',style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)),
          pw.Text('Page ${context.pageNumber} of ${context.pagesCount}',style:const pw.TextStyle(fontSize:8)),
        ])]),
      build:(_)=>[
        for(final s in r.sections)...[
          _heading(s.title),
          for(var i=0;i<s.fields.length;i+=2)pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            _field(s.fields[i]),if(i+1<s.fields.length)_field(s.fields[i+1])else pw.Expanded(child:pw.SizedBox()),
          ]),
        ],
        if(r.columns.isNotEmpty&&r.rows.isNotEmpty)...[
          _heading('Register'),
          pw.TableHelper.fromTextArray(headers:r.columns,data:r.rows,
            headerStyle:pw.TextStyle(fontSize:9,color:PdfColors.white,fontWeight:pw.FontWeight.bold),
            headerDecoration:const pw.BoxDecoration(color:_navy),cellStyle:const pw.TextStyle(fontSize:9),
            cellPadding:pw.EdgeInsets.symmetric(horizontal:6,vertical:r.blank?9:5),
            oddRowDecoration:const pw.BoxDecoration(color:PdfColors.grey100),
            border:pw.TableBorder.all(color:PdfColors.grey300,width:.5)),
        ],
        if(r.statement.isNotEmpty)...[pw.SizedBox(height:9),pw.Text(r.statement,style:const pw.TextStyle(fontSize:10))],
        if(r.note.isNotEmpty)...[pw.SizedBox(height:8),pw.Text(r.note,style:const pw.TextStyle(fontSize:9,color:PdfColors.grey700))],
        pw.SizedBox(height:26),
        pw.Row(children:[for(final name in r.signatures)pw.Expanded(child:pw.Container(margin:const pw.EdgeInsets.only(right:16),child:pw.Column(children:[
          pw.Divider(color:_navy),pw.Text(name,style:const pw.TextStyle(fontSize:9)),
          pw.Text('Date: __________________',style:const pw.TextStyle(fontSize:8)),
        ])))]),
        pw.SizedBox(height:10),pw.Text('School stamp: __________________________',style:const pw.TextStyle(fontSize:9)),
      ],
    ));
    return doc.save();
  }
}
