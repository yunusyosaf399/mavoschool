import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'school_print_assets.dart';
import 'school_print_identity.dart';
import 'student_documents_repository.dart';

enum StudentIdLayout { individual, a4Duplex }
enum StudentIdFlip { longEdge, shortEdge }

/// CR80 portrait, identical physical dimensions on both sides.
abstract final class StudentIdGeometry {
  static const width=54*PdfPageFormat.mm;
  static const height=85.6*PdfPageFormat.mm;
  static const perSheet=6;
  static const gapX=10*PdfPageFormat.mm;
  static const gapY=5*PdfPageFormat.mm;
  static double get left=> (PdfPageFormat.a4.width-2*width-gapX)/2;
  static double get top=> (PdfPageFormat.a4.height-3*height-2*gapY)/2;
  /// Keep empty positions on the last sheet, reflecting slots, not the list.
  static ({double x,double y}) slot(int i,{bool back=false,StudentIdFlip flip=StudentIdFlip.longEdge}){
    if(i<0||i>=perSheet)throw ArgumentError('Invalid card slot');
    var col=i%2,row=i~/2;
    if(back){if(flip==StudentIdFlip.longEdge){col=1-col;}else{row=2-row;}}
    return (x:left+col*(width+gapX),y:top+row*(height+gapY));
  }
  static int pageCount(int count,StudentIdLayout layout)=>layout==StudentIdLayout.individual?count*2:((count+perSheet-1)~/perSheet)*2;
}

class StudentIdOptions {
  const StudentIdOptions({required this.issued,required this.validUntil,
    this.layout=StudentIdLayout.individual,this.flip=StudentIdFlip.longEdge,this.principalName='',this.schoolHours=''});
  final DateTime issued,validUntil;
  final StudentIdLayout layout;
  final StudentIdFlip flip;
  final String principalName,schoolHours;
}

/// Printed code contains only the admission reference, never DOB, name, phone,
/// Firebase UID, auth token or a public endpoint exposing a student profile.
String studentIdQr(StudentDocumentFolder student)=>'SUFFAH-ID:'+student.registrationNo.trim();

const _green=PdfColor.fromInt(0xff07584b);
const _deep=PdfColor.fromInt(0xff06483d);
const _gold=PdfColor.fromInt(0xffe6c576);
const _ink=PdfColor.fromInt(0xff142e29);
const _muted=PdfColor.fromInt(0xff49625d);
const _pale=PdfColor.fromInt(0xffedf5f2);

abstract final class StudentIdCards {
  static Future<Uint8List> build(List<StudentDocumentFolder> students,{
    required StudentIdOptions options,Map<String,Uint8List> photos=const {},
  })async{
    if(students.isEmpty||students.length>60)throw ArgumentError('Select 1–60 students per print job.');
    if(students.any((s)=>!s.active||s.status=='draft'||s.registrationNo.trim().isEmpty||s.registrationNo.length>120))throw ArgumentError('Only active students with valid admission references can receive cards.');
    if(students.map((s)=>s.id).toSet().length!=students.length||students.map((s)=>studentIdQr(s)).toSet().length!=students.length)throw ArgumentError('Duplicate student or admission reference.');
    if(options.validUntil.isBefore(DateTime(options.issued.year,options.issued.month,options.issued.day)))throw ArgumentError('Validity cannot end before issue date.');
    final assets=await SchoolPrintAssets.standard();
    final script=await SchoolPrintAssets.load('assets/fonts/Allura-Regular.ttf');
    // Strip attachments and storage paths before passing snapshots to renderer.
    final selected=[for(final s in students)StudentDocumentFolder(id:s.id,name:s.name,registrationNo:s.registrationNo,
      guardianName:s.guardianName,rollNo:s.rollNo,classLabel:s.classLabel,dateOfBirth:s.dateOfBirth,campus:s.campus)];
    return compute(_render,(students:selected,options:options,photos:{for(final s in selected)if(photos[s.id]!=null)s.id:photos[s.id]!},
      regular:assets.regular,bold:assets.bold,arabic:assets.arabic,logo:assets.icon,script:script),debugLabel:'school-student-id');
  }
  static String _date(DateTime d)=>d.toIso8601String().substring(0,10);
  static pw.Widget _text(String value,{double size=7,bool bold=false,PdfColor color=_ink,pw.TextAlign align=pw.TextAlign.left,pw.Font? font,int? maxLines})=>pw.Text(value,style:pw.TextStyle(font:font,fontSize:size,color:color,fontWeight:bold?pw.FontWeight.bold:pw.FontWeight.normal),textAlign:align,maxLines:maxLines);
  static pw.Widget _fit(String value,{double size=7,bool bold=false,PdfColor color=_ink})=>pw.FittedBox(fit:pw.BoxFit.scaleDown,alignment:pw.Alignment.centerLeft,child:_text(value,size:size,bold:bold,color:color,maxLines:1));
  static pw.Widget _field(String label,String value)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
    _text(label,size:5.6,color:_muted),
    pw.SizedBox(height:10,child:pw.Align(alignment:pw.Alignment.centerLeft,child:_fit(value.trim().isEmpty?'—':value,size:7.8,bold:true))),
  ]);
  static pw.Widget _front(StudentDocumentFolder s,StudentIdOptions o,pw.MemoryImage logo,Uint8List? bytes){
    return pw.Container(width:StudentIdGeometry.width,height:StudentIdGeometry.height,
      decoration:pw.BoxDecoration(color:PdfColors.white,border:pw.Border.all(color:_green,width:.65)),
      child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        pw.Container(height:39,color:_green,padding:const pw.EdgeInsets.symmetric(horizontal:6,vertical:5),child:pw.Row(children:[
          pw.Image(logo,width:25,height:25),pw.SizedBox(width:5),
          pw.Expanded(child:pw.Column(mainAxisAlignment:pw.MainAxisAlignment.center,crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            _fit('THE SUFFAH',size:11,bold:true,color:_gold),_fit('HIGH SCHOOL',size:10,bold:true,color:_gold),
            _fit('Sakhra, Swat',size:6,color:PdfColors.white),
          ])),
        ])),
        pw.Container(height:2,color:_gold),
        pw.Padding(padding:const pw.EdgeInsets.fromLTRB(7,5,7,0),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
          pw.Center(child:_text('STUDENT ID CARD',size:10,bold:true,color:_green)),
          pw.SizedBox(height:4),
          pw.SizedBox(height:18,child:pw.Align(alignment:pw.Alignment.centerLeft,child:_text(s.name,size:10.2,bold:true,maxLines:2))),
          pw.SizedBox(height:4),
          pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            pw.Container(width:47,height:60,color:_pale,alignment:pw.Alignment.center,
              child:bytes==null?_text('PHOTO',size:7,color:_muted):pw.Image(pw.MemoryImage(bytes),fit:pw.BoxFit.cover)),
            pw.SizedBox(width:5),
            pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
              _field('Father / guardian',s.guardianName),_field('Class',s.classLabel),_field('Roll number',s.rollNo),
            ])),
          ]),
          pw.SizedBox(height:4),
          pw.Row(children:[pw.Expanded(child:_field('Date of birth',s.dateOfBirth)),pw.SizedBox(width:3),pw.Expanded(child:_field(o.schoolHours.trim().isEmpty?'Campus':'School hours',o.schoolHours.trim().isEmpty?s.campus:o.schoolHours))]),
          pw.SizedBox(height:5),
          pw.Divider(color:_gold,height:1,thickness:.6),
          pw.SizedBox(height:4),
          pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.center,children:[
            // White quiet zone around the QR for reliable camera reading.
            pw.Container(width:49,height:49,padding:const pw.EdgeInsets.all(6),color:PdfColors.white,
              child:pw.BarcodeWidget(barcode:pw.Barcode.qrCode(),data:studentIdQr(s),drawText:false,color:PdfColors.black)),
            pw.SizedBox(width:4),
            pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
              _field('Admission / ID',s.registrationNo),
              _field('Valid until',_date(o.validUntil)),
              _text('Scan ID reference',size:5.5,color:_muted),
            ])),
          ]),
        ])),
        pw.Spacer(),
        pw.Container(height:11,color:_green,alignment:pw.Alignment.center,child:_text('Issued: '+_date(o.issued),size:6,color:PdfColors.white)),
      ]));
  }
  static pw.Widget _back(StudentDocumentFolder s,StudentIdOptions o,pw.Font script){
    pw.Widget gold(String value)=>_text(value,size:8,bold:true,color:_gold,align:pw.TextAlign.center);
    pw.Widget white(String value,{double size=7})=>_text(value,size:size,color:PdfColors.white,align:pw.TextAlign.center);
    return pw.Container(width:StudentIdGeometry.width,height:StudentIdGeometry.height,color:_deep,
      padding:const pw.EdgeInsets.fromLTRB(9,9,9,7),child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        pw.Center(child:gold('IMPORTANT INFORMATION')),
        pw.SizedBox(height:4),pw.Divider(color:_gold,height:1,thickness:.7),pw.SizedBox(height:5),
        gold('School address'),white(SchoolPrintIdentity.address),
        pw.SizedBox(height:5),gold('School contact'),white(SchoolPrintIdentity.phones,size:6.5),
        pw.SizedBox(height:5),gold('RULES & REGULATIONS'),
        pw.SizedBox(height:4),
        for(final rule in const [
          '1. Carry this card while at school.',
          '2. This card is non-transferable.',
          '3. Report loss to the school office.',
          '4. Valid only while enrolled.',
          '5. Return the card when requested.',
        ])pw.Padding(padding:const pw.EdgeInsets.only(bottom:2),child:_text(rule,size:6.8,color:PdfColors.white)),
        pw.Spacer(),
        gold('Principal / authorized signature'),
        pw.SizedBox(height:17,child:pw.Center(child:o.principalName.trim().isEmpty?_text('Principal',size:15,font:script,color:_gold):pw.FittedBox(fit:pw.BoxFit.scaleDown,child:_text(o.principalName.trim(),size:17,font:script,color:_gold)))),
        pw.Divider(color:_gold,height:1,thickness:.55),
        white('Sign above',size:5.5),
        pw.SizedBox(height:5),
        pw.Center(child:pw.FittedBox(fit:pw.BoxFit.scaleDown,child:_text('www.suffahhighschool.ifree.page',size:7.4,bold:true,color:_gold))),
        pw.SizedBox(height:3),white('If found, return to the school office.',size:6),
        pw.SizedBox(height:2),
        pw.Center(child:pw.FittedBox(fit:pw.BoxFit.scaleDown,child:white('ID: '+s.registrationNo,size:6))),
      ]));
  }
  static Future<Uint8List> _render(({List<StudentDocumentFolder> students,StudentIdOptions options,Map<String,Uint8List> photos,
    ByteData regular,ByteData bold,ByteData arabic,ByteData logo,ByteData script}) x)async{
    final regular=pw.Font.ttf(x.regular),bold=pw.Font.ttf(x.bold),arabic=pw.Font.ttf(x.arabic),script=pw.Font.ttf(x.script);
    final logo=pw.MemoryImage(x.logo.buffer.asUint8List(x.logo.offsetInBytes,x.logo.lengthInBytes));
    final doc=pw.Document(theme:pw.ThemeData.withFont(base:regular,bold:bold,fontFallback:[arabic]));
    pw.Widget card(StudentDocumentFolder s,bool back)=>back?_back(s,x.options,script):_front(s,x.options,logo,x.photos[s.id]);
    if(x.options.layout==StudentIdLayout.individual){
      for(final s in x.students){
        for(final back in [false,true])doc.addPage(pw.Page(pageFormat:const PdfPageFormat(StudentIdGeometry.width,StudentIdGeometry.height),margin:pw.EdgeInsets.zero,build:(_)=>card(s,back)));
      }
    }else{
      for(var start=0;start<x.students.length;start+=StudentIdGeometry.perSheet){
        final group=x.students.skip(start).take(StudentIdGeometry.perSheet).toList();
        for(final back in [false,true]){
          doc.addPage(pw.Page(pageFormat:PdfPageFormat.a4,margin:pw.EdgeInsets.zero,build:(_)=>pw.Stack(children:[
            for(var i=0;i<group.length;i++)pw.Positioned(left:StudentIdGeometry.slot(i,back:back,flip:x.options.flip).x,
              top:StudentIdGeometry.slot(i,back:back,flip:x.options.flip).y,child:card(group[i],back)),
          ])));
        }
      }
    }
    return doc.save();
  }
}
