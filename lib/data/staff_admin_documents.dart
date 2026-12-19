import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'school_print_assets.dart';
import 'school_print_identity.dart';
import 'staff_repository.dart';
import 'student_id_cards.dart';
import 'bilingual_admission_pdf.dart';

enum StaffDocumentKind {
  idCard('Staff ID cards','Active staff, QR reference and duplex printing',false),
  registration('Staff registration form','Personal, contact and professional information',true),
  appointment('Appointment letter','Designation and joining details; office completes offer',true),
  contract('Employment contract','Proposed employment terms and signature fields',true),
  experience('Experience certificate','Formal letter with verified dates and editable performance wording',false),
  verification('Employment verification letter','Current active staff details',false),
  leave('Staff leave approval letter','Complete from an authorized leave decision',true),
  resignation('Employee resignation letter','Employee writes, prints and signs for office submission',true),
  relieving('Relieving certificate','Verify release date and clearance first',true),
  service('Staff service summary','Recorded joining date and current profile status',false);
  const StaffDocumentKind(this.title,this.description,this.blankAllowed);
  final String title,description;
  final bool blankAllowed;
}
typedef StaffPrintField=({String label,String value});
typedef StaffPrintSection=({String title,List<StaffPrintField> fields});
class StaffPrintData{
  const StaffPrintData(this.kind,this.blank,this.sections,this.note,this.signatures);
  final StaffDocumentKind kind;
  final bool blank;
  final List<StaffPrintSection> sections;
  final String note;
  final List<String> signatures;
}
StaffPrintData makeStaffDocument(StaffDocumentKind kind,{required bool blank,StaffMember? staff}){
  if(kind==StaffDocumentKind.idCard)throw ArgumentError('Use the ID card generator.');
  if(kind==StaffDocumentKind.contract&&!blank)throw ArgumentError('Employment contracts are manual only.');
  if(blank&&!kind.blankAllowed)throw ArgumentError('Select an existing staff record.');
  if(!blank&&(staff==null||staff.fullName.trim().isEmpty))throw ArgumentError('Select a valid staff record.');
  if(kind==StaffDocumentKind.verification&&staff?.active!=true)throw ArgumentError('Current employment verification requires active staff.');
  StaffPrintField field(String label,String? value)=>(label:label,value:blank?'':value??'');
  StaffPrintField manual(String label)=>(label:label,value:'');
  StaffPrintSection section(String title,List<StaffPrintField> fields)=>(title:title,fields:fields);
  final identity=section('Employee details',[
    field('Full name',staff?.fullName),field('Employee number',staff?.staffNo),
    field('Staff category',staffTypes[staff?.roleType]??staff?.roleType),
    field('Designation',staff?.designation),field('Recorded joining date',staff?.joinDate),
    field('Record status',staff==null?'':staff.active?'Active':'Inactive'),
  ]);
  StaffPrintData result(List<StaffPrintSection> sections,String note,{List<String> signatures=const ['Employee','Principal / authorized officer']})=>
    StaffPrintData(kind,blank,sections,note,signatures);
  switch(kind){
    case StaffDocumentKind.registration:
      return result([identity,section('Personal & contact information',[
        field('Parent / guardian',staff?.guardianName),field('Date of birth',staff?.dateOfBirth),
        field('Gender',staff?.gender),field('Nationality',staff?.nationality),
        field('Phone',staff?.phone),field('Email',staff?.email),
        field('WhatsApp',staff?.whatsapp),field('Alternate email',staff?.alternateEmail),
        field('Present address',staff?.presentAddress.isNotEmpty==true?staff!.presentAddress:staff?.address),
        field('Permanent address',staff?.permanentAddress),
        field('City',staff?.city),field('Postal code',staff?.postalCode),field('Country',staff?.country),
        field('Emergency contact',staff?.emergencyContactName),field('Emergency phone',staff?.emergencyContactPhone),
      ]),section('Qualifications & experience',[
        field('Highest qualification',staff?.highestQualification.isNotEmpty==true?staff!.highestQualification:staff?.qualification),
        field('Specialization',staff?.subjectSpecialization),field('Prior experience (as recorded)',staff?.experienceYears),
        field('Education details',staff?.educationDetails),
        field('Previous employer',staff?.previousEmployer),manual('Documents verified'),manual('Office decision'),
      ])],'Registration and review only. Printing does not create or alter an employee record.');
    case StaffDocumentKind.appointment:
      return result([identity,section('Appointment details — office to complete',[
        manual('Appointment reference'),manual('Appointment / effective date'),manual('Employment type'),
        manual('Agreed salary and pay frequency'),manual('Reporting officer'),manual('Probation / review terms'),
        manual('Duties and working hours'),manual('Offer acceptance date'),
      ])],'Proposed appointment details. The school must confirm all terms and obtain signatures before issuing an appointment. This form is not an appointment decision.');
    case StaffDocumentKind.contract:
      return result([identity,section('Employment agreement — agreed terms to complete',[
        manual('Contract reference'),manual('Start date'),manual('End date / ongoing status'),manual('Employment type'),
        manual('Salary / currency / payment frequency'),manual('Allowances and benefits'),manual('Working hours / location'),
        manual('Assigned responsibilities'),manual('Leave entitlement and procedure'),manual('Probation / review arrangements'),
        manual('Notice and termination procedure'),manual('Applicable school policies / attachments'),
        manual('Additional agreed conditions'),manual('Date of agreement'),
      ])],'Draft agreement template only. The parties must review and agree the complete terms, applicable law and school policy before signing. No automatic salary, penalty, notice period or waiver is imposed.');
    case StaffDocumentKind.experience:
      throw ArgumentError('Prepare the experience letter with verified service dates and wording.');
    case StaffDocumentKind.verification:
      return result([identity,section('Verification purpose',[
        manual('Addressee / purpose'),manual('Office reference'),manual('Issue date'),
      ])],'The current staff record identifies the named employee as active. Review and signature by an authorized officer are required before use as an employment verification letter.',signatures:['Prepared by','Principal / authorized officer']);
    case StaffDocumentKind.leave:
      return result([identity,section('Authorized leave decision',[
        manual('Request reference'),manual('Approved from'),manual('Approved to'),manual('Leave category'),
        manual('Approval date'),manual('Approved by'),manual('Conditions / remarks'),
      ])],'Complete using the existing authorized leave decision. Printing does not approve leave or change attendance.',signatures:['Prepared by','Authorized reviewer']);
    case StaffDocumentKind.resignation:
      return result([identity,section('Resignation acceptance — office review',[
        manual('Resignation reference / received date'),manual('Acceptance decision date'),manual('Effective last working day'),
        manual('Handover arrangements'),manual('Outstanding matters'),manual('Authorized decision'),
      ])],'Complete after the school has made its authorized decision. This form does not accept a resignation or deactivate an employee.',signatures:['Employee acknowledgment','Principal / authorized officer']);
    case StaffDocumentKind.relieving:
      return result([identity,section('Release verification',[
        manual('Verified last working day'),manual('Release reference'),manual('Handover verified by'),
        manual('Accounts / property clearance'),manual('Issue date'),manual('Authorized release decision'),
      ])],'Review actual release and clearance records before signing. This template does not certify clearance automatically.',signatures:['Prepared by','Principal / authorized officer']);
    case StaffDocumentKind.service:
      return result([identity,section('Recorded professional details',[
        field('Qualification',staff?.qualification),field('Specialization',staff?.subjectSpecialization),
        field('Prior experience (as recorded)',staff?.experienceYears),field('Previous employer',staff?.previousEmployer),
        manual('Verified service dates / interruptions'),manual('Office remarks'),
      ])],'Current directory snapshot, not a complete employment history. Prior appointments, contract changes and service duration are not inferred.',signatures:['Prepared by','Principal / authorized officer']);
    case StaffDocumentKind.idCard:throw StateError('Use the ID card generator.');
  }
}
typedef _Assets=({ByteData regular,ByteData bold,ByteData arabic,ByteData icon});
abstract final class StaffAdminPdf{
  static const _navy=PdfColor.fromInt(0xff183853);
  static const _teal=PdfColor.fromInt(0xff207976);
  static const _pale=PdfColor.fromInt(0xffedf5f5);
  static Future<Uint8List> build(StaffPrintData data)async=>data.kind==StaffDocumentKind.contract?BilingualAdmissionPdf.buildEmploymentContract():compute(_render,(data:data,assets:await SchoolPrintAssets.standard()),debugLabel:'staff-admin-pdf');
  static pw.Widget _field(StaffPrintField f)=>pw.Expanded(child:pw.Container(
    margin:const pw.EdgeInsets.only(right:5,bottom:5),padding:const pw.EdgeInsets.all(7),
    constraints:const pw.BoxConstraints(minHeight:40),
    decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey300,width:.55),borderRadius:pw.BorderRadius.circular(4)),
    child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
      pw.Text(f.label,style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)),
      pw.SizedBox(height:5),pw.Text(f.value.isEmpty?' ':f.value,style:const pw.TextStyle(fontSize:10)),
    ])));
  static Future<Uint8List> _render(({StaffPrintData data,_Assets assets}) input)async{
    final r=input.data,a=input.assets;
    final doc=pw.Document(title:r.kind.title,author:SchoolPrintIdentity.name,
      theme:pw.ThemeData.withFont(base:pw.Font.ttf(a.regular),bold:pw.Font.ttf(a.bold),fontFallback:[pw.Font.ttf(a.arabic)]));
    final logo=pw.MemoryImage(a.icon.buffer.asUint8List(a.icon.offsetInBytes,a.icon.lengthInBytes));
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(28),maxPages:100,
      header:(_)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        pw.Container(height:4,color:_teal),pw.SizedBox(height:8),
        pw.Row(children:[pw.Image(logo,width:44,height:44),pw.SizedBox(width:10),pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          pw.Text(SchoolPrintIdentity.name,style:pw.TextStyle(fontSize:18,color:_navy,fontWeight:pw.FontWeight.bold)),
          pw.Text(SchoolPrintIdentity.address+' | '+SchoolPrintIdentity.phones,style:const pw.TextStyle(fontSize:8)),
          pw.Text(SchoolPrintIdentity.email,style:const pw.TextStyle(fontSize:8)),
        ]))]),
        pw.Divider(color:_teal),
        pw.Text(r.kind.title,style:pw.TextStyle(fontSize:19,color:_navy,fontWeight:pw.FontWeight.bold)),
        pw.Text(r.blank?'BLANK OFFICE FORM | Complete by hand':'PRE-FILLED | Review and authorize before signing',style:const pw.TextStyle(fontSize:9,color:_teal)),
      ]),
      footer:(c)=>pw.Column(children:[pw.Divider(color:PdfColors.grey300),
        pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
          pw.Text('Confidential | School administration',style:const pw.TextStyle(fontSize:8)),
          pw.Text('Page ${c.pageNumber} of ${c.pagesCount}',style:const pw.TextStyle(fontSize:8)),
        ])]),
      build:(_)=>[
        for(final s in r.sections)...[
          pw.Container(margin:const pw.EdgeInsets.only(top:9,bottom:5),padding:const pw.EdgeInsets.all(6),color:_pale,
            child:pw.Text(s.title,style:pw.TextStyle(fontSize:11,color:_navy,fontWeight:pw.FontWeight.bold))),
          for(var i=0;i<s.fields.length;i+=2)pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            _field(s.fields[i]),if(i+1<s.fields.length)_field(s.fields[i+1])else pw.Expanded(child:pw.SizedBox()),
          ]),
        ],
        pw.SizedBox(height:9),pw.Text(r.note,style:const pw.TextStyle(fontSize:9,color:PdfColors.grey700)),
        pw.SizedBox(height:30),
        pw.Row(children:[for(final s in r.signatures)pw.Expanded(child:pw.Container(margin:const pw.EdgeInsets.only(right:12),child:pw.Column(children:[
          pw.Divider(color:_navy),pw.Text(s,style:const pw.TextStyle(fontSize:9)),pw.Text('Date: __________________',style:const pw.TextStyle(fontSize:8)),
        ])))]),
        pw.SizedBox(height:12),pw.Text('School stamp: __________________________',style:const pw.TextStyle(fontSize:9)),
      ],
    ));
    return doc.save();
  }
}

/// Non-secret employee reference; never include private profile information or
/// claim that the QR code proves identity or authenticates employment.
String staffIdQr(StaffMember member)=>'SUFFAH-STAFF:'+member.staffNo.trim();
class StaffCardOptions{
  const StaffCardOptions({required this.issued,required this.validUntil,this.layout=StudentIdLayout.a4Duplex,this.flip=StudentIdFlip.longEdge});
  final DateTime issued,validUntil;
  final StudentIdLayout layout;
  final StudentIdFlip flip;
}
abstract final class StaffIdCards{
  static const _navy=PdfColor.fromInt(0xff183853);
  static const _teal=PdfColor.fromInt(0xff207976);
  static const _gold=PdfColor.fromInt(0xffe6c576);
  static Future<Uint8List> build(List<StaffMember> members,StaffCardOptions options)async{
    if(members.isEmpty||members.length>60||members.any((m)=>!m.active||m.staffNo.trim().isEmpty||m.staffNo.length>120||m.fullName.trim().isEmpty))throw ArgumentError('Select 1–60 active staff with valid employee numbers.');
    if(members.map(staffIdQr).toSet().length!=members.length||members.map((m)=>m.id).toSet().length!=members.length)throw ArgumentError('Duplicate employee reference.');
    if(options.validUntil.isBefore(options.issued))throw ArgumentError('Validity cannot end before issue date.');
    final selected=[for(final m in members)StaffMember(id:m.id,staffNo:m.staffNo,fullName:m.fullName,roleType:m.roleType,
      designation:m.designation,phone:'',active:m.active)];
    return compute(_render,(members:selected,options:options,assets:await SchoolPrintAssets.standard()),debugLabel:'staff-id-pdf');
  }
  static String _day(DateTime d)=>d.toIso8601String().substring(0,10);
  static pw.Widget _fit(String text,{double size=9,PdfColor color=_navy,bool bold=false})=>pw.FittedBox(fit:pw.BoxFit.scaleDown,
    child:pw.Text(text,style:pw.TextStyle(fontSize:size,color:color,fontWeight:bold?pw.FontWeight.bold:pw.FontWeight.normal)));
  static Future<Uint8List> _render(({List<StaffMember> members,StaffCardOptions options,_Assets assets}) x)async{
    final a=x.assets,o=x.options;
    final doc=pw.Document(title:'Staff ID cards',author:SchoolPrintIdentity.name,
      theme:pw.ThemeData.withFont(base:pw.Font.ttf(a.regular),bold:pw.Font.ttf(a.bold),fontFallback:[pw.Font.ttf(a.arabic)]));
    final logo=pw.MemoryImage(a.icon.buffer.asUint8List(a.icon.offsetInBytes,a.icon.lengthInBytes));
    pw.Widget card(StaffMember m,bool back)=>pw.Container(width:StudentIdGeometry.width,height:StudentIdGeometry.height,
      decoration:pw.BoxDecoration(color:back?_navy:PdfColors.white,border:pw.Border.all(color:_navy,width:.6)),
      child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        pw.Container(color:_navy,height:42,padding:const pw.EdgeInsets.all(5),child:pw.Row(children:[
          pw.Image(logo,width:25,height:25),pw.SizedBox(width:5),pw.Expanded(child:pw.Column(mainAxisAlignment:pw.MainAxisAlignment.center,children:[
            _fit('THE SUFFAH',size:10,color:_gold,bold:true),_fit('HIGH SCHOOL',size:10,color:PdfColors.white,bold:true),
            _fit('Sakhra, Swat',size:6,color:PdfColors.white),
          ])),
        ])),
        pw.Container(height:3,color:_gold),
        if(!back)pw.Expanded(child:pw.Padding(padding:const pw.EdgeInsets.all(7),child:pw.Column(children:[
          _fit('STAFF IDENTITY CARD',size:10,bold:true),pw.SizedBox(height:5),
          pw.Container(width:51,height:58,decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400)),child:pw.Center(child:pw.Text('Photo',style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)))),
          pw.SizedBox(height:5),_fit(m.fullName,size:11,bold:true),_fit(m.designation,size:9),_fit(staffTypes[m.roleType]??m.roleType,size:8),
          pw.SizedBox(height:4),_fit(m.staffNo,size:10,bold:true),
          pw.SizedBox(height:5),_fit('Issued: '+_day(o.issued),size:7),_fit('Valid until: '+_day(o.validUntil),size:7),
          pw.Spacer(),pw.Divider(color:_teal,height:4),_fit('Authorized signature',size:7),
        ])))else pw.Expanded(child:pw.Padding(padding:const pw.EdgeInsets.all(8),child:pw.Column(children:[
          _fit('EMPLOYEE REFERENCE',color:_gold,bold:true),
          pw.SizedBox(height:6),pw.Container(color:PdfColors.white,padding:const pw.EdgeInsets.all(5),child:pw.BarcodeWidget(barcode:pw.Barcode.qrCode(),
            data:staffIdQr(m),width:58,height:58,drawText:false,color:PdfColors.black)),
          pw.SizedBox(height:5),_fit(m.staffNo,color:PdfColors.white,bold:true),
          pw.SizedBox(height:6),pw.Text('Non-transferable. Carry at school. Report loss to the office. Return when employment ends.',
            textAlign:pw.TextAlign.center,style:const pw.TextStyle(fontSize:7,color:PdfColors.white)),
          pw.SizedBox(height:5),_fit(SchoolPrintIdentity.phones,size:6.5,color:PdfColors.white),
          pw.Spacer(),_fit('QR is a reference, not authentication.',size:6.5,color:_gold),
        ]))),
      ]));
    if(o.layout==StudentIdLayout.individual){
      for(final m in x.members){for(final back in [false,true]){doc.addPage(pw.Page(
        pageFormat:const PdfPageFormat(StudentIdGeometry.width,StudentIdGeometry.height),margin:pw.EdgeInsets.zero,build:(_)=>card(m,back)));}}
    }else{
      for(var start=0;start<x.members.length;start+=StudentIdGeometry.perSheet){
        final group=x.members.skip(start).take(StudentIdGeometry.perSheet).toList();
        for(final back in [false,true])doc.addPage(pw.Page(pageFormat:PdfPageFormat.a4,margin:pw.EdgeInsets.zero,build:(_)=>pw.Stack(children:[
          for(var i=0;i<group.length;i++)pw.Positioned(left:StudentIdGeometry.slot(i,back:back,flip:o.flip).x,
            top:StudentIdGeometry.slot(i,back:back,flip:o.flip).y,child:card(group[i],back)),
        ])));
      }
    }
    return doc.save();
  }
}
