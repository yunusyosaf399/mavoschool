import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'school_print_assets.dart';
import 'school_print_identity.dart';

enum ExperiencePerformance {
  factual('Service verification only',''),
  satisfactory('Satisfactory','During the stated period, the employee performed the assigned responsibilities to a satisfactory standard.'),
  good('Good','During the stated period, the employee demonstrated good professional conduct, reliability and commitment to assigned responsibilities.'),
  veryGood('Very good','During the stated period, the employee demonstrated a high standard of professionalism, dedication and responsibility in carrying out assigned duties.'),
  excellent('Excellent','During the stated period, the employee consistently demonstrated excellent professional conduct, dedication and competence, making a valuable contribution to the school.'),
  custom('Custom paragraph','');
  const ExperiencePerformance(this.label,this.paragraph);
  final String label,paragraph;
}
DateTime experienceSchoolToday(){
  final now=DateTime.now().toUtc().add(const Duration(hours:5));
  return DateTime(now.year,now.month,now.day);
}
String experienceDate(DateTime date){
  const months=['January','February','March','April','May','June','July','August','September','October','November','December'];
  return '${date.day} ${months[date.month-1]} ${date.year}';
}
class StaffExperienceLetter {
  StaffExperienceLetter({required String name,required String designation,required this.from,required this.to,
    required this.issued,required this.performance,required this.confirmed,String paragraph='',String reference=''})
      :name=name.trim(),designation=designation.trim(),paragraph=paragraph.trim(),reference=reference.trim(){
    if(!confirmed)throw ArgumentError('Verify the service dates and letter wording before generating.');
    if(this.name.isEmpty||this.name.length>200||this.designation.isEmpty||this.designation.length>150)throw ArgumentError('Enter the verified employee name and designation.');
    if(from.year<1950||from.isAfter(to)||to.isAfter(issued)||issued.isAfter(experienceSchoolToday()))throw ArgumentError('Choose valid verified service dates.');
    if(this.reference.length>80||this.paragraph.length>1600)throw ArgumentError('The reference or paragraph is too long.');
    if(performance==ExperiencePerformance.custom&&this.paragraph.isEmpty)throw ArgumentError('Enter a custom paragraph.');
    if(performance==ExperiencePerformance.factual&&this.paragraph.isNotEmpty)throw ArgumentError('Select custom wording to add a performance paragraph.');
  }
  final String name,designation,paragraph,reference;
  final DateTime from,to,issued;
  final ExperiencePerformance performance;
  final bool confirmed;
  String get opening=>'This is to certify that $name served as $designation at ${SchoolPrintIdentity.name}, ${SchoolPrintIdentity.address}, from ${experienceDate(from)} through ${experienceDate(to)}.';
  String get assessment=>paragraph.isNotEmpty?paragraph:performance.paragraph;
  String get closing=>'This certificate is issued as a record of the above service. We wish the employee success in future endeavours.';
  List<String> get paragraphs=>[opening,if(assessment.isNotEmpty)assessment,closing];
}
typedef _Assets=({ByteData regular,ByteData bold,ByteData arabic,ByteData icon});
abstract final class StaffExperiencePdf{
  static const _navy=PdfColor.fromInt(0xff183853);
  static const _teal=PdfColor.fromInt(0xff207976);
  static Future<Uint8List> build(StaffExperienceLetter letter)async=>compute(_render,(letter:letter,assets:await SchoolPrintAssets.standard()),debugLabel:'staff-experience-letter');
  static Future<Uint8List> _render(({StaffExperienceLetter letter,_Assets assets}) input)async{
    final l=input.letter,a=input.assets;
    final doc=pw.Document(title:'Experience certificate',author:SchoolPrintIdentity.name,
      theme:pw.ThemeData.withFont(base:pw.Font.ttf(a.regular),bold:pw.Font.ttf(a.bold),fontFallback:[pw.Font.ttf(a.arabic)]));
    final logo=pw.MemoryImage(a.icon.buffer.asUint8List(a.icon.offsetInBytes,a.icon.lengthInBytes));
    final normal=pw.TextStyle(fontSize:11.5,color:_navy,lineSpacing:5);
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.fromLTRB(48,38,48,38),maxPages:8,
      header:(_)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        pw.Container(height:4,color:_navy),pw.SizedBox(height:14),
        pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.center,children:[
          pw.Image(logo,width:56,height:56),pw.SizedBox(width:13),
          pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            pw.Text(SchoolPrintIdentity.name.toUpperCase(),style:pw.TextStyle(fontSize:19,fontWeight:pw.FontWeight.bold,color:_navy)),
            pw.SizedBox(height:4),
            pw.Text(SchoolPrintIdentity.address,style:const pw.TextStyle(fontSize:10,color:_navy)),
            pw.Text(SchoolPrintIdentity.phones+' | '+SchoolPrintIdentity.email,style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)),
          ])),
        ]),
        pw.SizedBox(height:12),pw.Divider(color:_teal,thickness:1.2),pw.SizedBox(height:8),
      ]),
      footer:(c)=>pw.Column(children:[
        pw.Divider(color:_teal,thickness:.8),
        pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
          pw.Text(SchoolPrintIdentity.name,style:const pw.TextStyle(fontSize:8,color:_navy)),
          pw.Text('Page ${c.pageNumber} of ${c.pagesCount}',style:const pw.TextStyle(fontSize:8,color:PdfColors.grey700)),
        ]),
      ]),
      build:(_)=>[
        pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
          pw.Expanded(child:pw.Text('Ref: '+(l.reference.isEmpty?'________________':l.reference),style:const pw.TextStyle(fontSize:10,color:_navy))),
          pw.Text('Date: '+experienceDate(l.issued),style:const pw.TextStyle(fontSize:10,color:_navy)),
        ]),
        pw.SizedBox(height:35),
        pw.Center(child:pw.Text('EXPERIENCE CERTIFICATE',style:pw.TextStyle(fontSize:21,color:_navy,fontWeight:pw.FontWeight.bold,letterSpacing:1.1))),
        pw.SizedBox(height:9),pw.Center(child:pw.Container(width:68,height:2,color:_teal)),
        pw.SizedBox(height:24),
        pw.Center(child:pw.Text('TO WHOM IT MAY CONCERN',style:pw.TextStyle(fontSize:11,fontWeight:pw.FontWeight.bold,letterSpacing:.6,color:_navy))),
        pw.SizedBox(height:24),
        for(final paragraph in l.paragraphs)...[
          pw.Text(paragraph,textAlign:pw.TextAlign.justify,style:normal),
          pw.SizedBox(height:15),
        ],
        pw.SizedBox(height:30),
        pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.end,mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
          pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            pw.Container(width:165,height:1,color:_navy),pw.SizedBox(height:6),
            pw.Text('Principal / Authorized Officer',style:pw.TextStyle(fontSize:11,fontWeight:pw.FontWeight.bold,color:_navy)),
            pw.Text(SchoolPrintIdentity.name,style:const pw.TextStyle(fontSize:9,color:_navy)),
          ]),
          pw.Container(width:83,height:83,decoration:pw.BoxDecoration(shape:pw.BoxShape.circle,border:pw.Border.all(color:PdfColors.grey400,width:.6)),
            child:pw.Center(child:pw.Text('School stamp',style:const pw.TextStyle(fontSize:9,color:PdfColors.grey600)))),
        ]),
      ]));
    return doc.save();
  }
}
