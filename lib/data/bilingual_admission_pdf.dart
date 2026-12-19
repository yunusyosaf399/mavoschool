import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'school_print_assets.dart';
import 'school_print_identity.dart';
import 'teacher_contract_policy.dart';

/// Shared field names for typed and handwritten contracts. No directory lookup.
const contractIdentityFields=<String,String>{
  'Employee name':'ملازم کا نام','Father / guardian name':'والد / سرپرست کا نام',
  'CNIC / identity number':'شناختی کارڈ نمبر','Date of birth':'تاریخ پیدائش',
  'Phone':'فون نمبر','Email':'ای میل',
  'Address':'رہائشی پتہ','Emergency contact':'ہنگامی رابطہ',
  'Designation':'عہدہ','Subject / department':'مضمون / شعبہ',
  'Campus / place of work':'کیمپس / جائے کار','Employment type':'ملازمت کی نوعیت',
  'Joining date':'تاریخ تقرری','End date / ongoing status':'اختتام / جاری ملازمت',
  'Contract reference':'معاہدہ نمبر','Agreement date':'تاریخ معاہدہ',
};
const contractPayFields=<String,String>{
  'Basic salary (PKR)':'بنیادی تنخواہ (روپے)','Allowances / benefits':'الاؤنس / مراعات',
  'Pay date / frequency':'ادائیگی کی تاریخ / مدت','Working hours / days':'اوقات / ایام کار',
  'Reporting officer':'نگران افسر','Contract duration':'معاہدے کی مدت',
};
const contractExtraFields=<String,String>{
  'Probation / review period':'آزمائشی مدت / جائزہ','Leave entitlement':'چھٹی کا استحقاق',
  'Notice period':'نوٹس کی مدت','Additional duties / overtime':'اضافی فرائض / اوور ٹائم',
};

typedef AdmissionPrintSection=({String title,List<({String label,String value})> fields});

/// All labels are paired with Urdu; do not silently substitute English.
const admissionUrduLabels=<String,String>{
  'First name':'پہلا نام',
  'Middle name':'درمیانی نام',
  'Last name':'آخری نام',
  'ID document type':'شناختی دستاویز کی قسم',
  'Student ID / passport number':'طالب علم کا شناختی / پاسپورٹ نمبر',
  'Guardian first name':'سرپرست کا پہلا نام',
  'Guardian middle name':'سرپرست کا درمیانی نام',
  'Guardian last name':'سرپرست کا آخری نام',
  'Guardian WhatsApp':'سرپرست کا واٹس ایپ',
  'Guardian ID / passport number':'سرپرست کا شناختی / پاسپورٹ نمبر',
  'Student WhatsApp':'طالب علم کا واٹس ایپ',
  'Additional emergency phone':'اضافی ہنگامی فون',
  'Requested class & section':'مطلوبہ جماعت اور سیکشن',
  'Previous results / transcripts':'سابقہ نتائج / تعلیمی ریکارڈ',
  'Health & learning support':'صحت اور تعلیمی معاونت',
  'Medical conditions':'طبی مسائل',
  'Allergies / medication alerts':'الرجی / ادویات کی احتیاط',
  'Blood group':'خون کا گروپ',
  'Learning needs / accommodations':'تعلیمی ضروریات / سہولیات',
  'Transfer certificate checked':'منتقلی سرٹیفکیٹ کی تصدیق',
  'Medical report (if relevant)':'طبی رپورٹ (اگر متعلقہ ہو)',
  'Student photograph received':'طالب علم کی تصویر موصول',
  'Student identity':'طالب علم کی ذاتی معلومات',
  'Full name':'پورا نام',
  'Admission / registration no.':'داخلہ / رجسٹریشن نمبر',
  'Roll number':'رول نمبر',
  'Class & section':'جماعت اور سیکشن',
  'Date of birth':'تاریخ پیدائش',
  'Gender':'جنس',
  'Parent / guardian':'والدین / سرپرست',
  'Guardian name':'سرپرست کا نام',
  'Relationship':'رشتہ',
  'Primary phone':'بنیادی فون نمبر',
  'Emergency phone':'ہنگامی رابطہ نمبر',
  'Guardian email':'سرپرست کا ای میل',
  'Occupation':'پیشہ',
  'Contact & residence':'رابطہ اور رہائش',
  'Street / house':'گلی / مکان',
  'Area / neighborhood':'علاقہ / محلہ',
  'City':'شہر',
  'Postal code':'پوسٹل کوڈ',
  'Country':'ملک',
  'Student phone':'طالب علم کا فون',
  'Student email':'طالب علم کا ای میل',
  'Nationality':'قومیت',
  'Academic placement':'تعلیمی معلومات',
  'Academic year':'تعلیمی سال',
  'Term':'تعلیمی مدت',
  'Campus':'کیمپس',
  'Admission date':'تاریخ داخلہ',
  'Previous school':'سابقہ اسکول',
  'Previous grade':'سابقہ جماعت',
  'Office use / document checklist':'دفتری استعمال / دستاویزات کی جانچ',
  'Birth certificate / identity checked':'پیدائش / شناختی دستاویز کی تصدیق',
  'Previous school record checked':'سابقہ اسکول کے ریکارڈ کی تصدیق',
  'Admission decision':'داخلے کا فیصلہ',
  'Review date':'تاریخ جانچ',
};
String admissionUrduLabel(String label)=>admissionUrduLabels[label]??(throw StateError('Missing Urdu admission label: '+label));

/// Proposed wording for the school to approve; no fees, penalties or legal
/// waivers are invented. The pairs intentionally have the same meaning.
const admissionTerms=<({String english,String urdu})>[
  (english:'Admission is subject to verification of the application, required documents, class placement and school approval.',
    urdu:'داخلہ درخواست، مطلوبہ دستاویزات اور جماعت کے تعین کی تصدیق اور اسکول کی منظوری سے مشروط ہے۔'),
  (english:'The student should attend school regularly and arrive on time. The guardian should inform the school of absences and request leave through the approved procedure.',
    urdu:'طالب علم باقاعدگی سے اسکول آئے اور وقت کی پابندی کرے۔ غیر حاضری کی صورت میں سرپرست اسکول کو اطلاع دے اور مقررہ طریقے سے چھٹی کی درخواست دے۔'),
  (english:'School uniform, cleanliness and the published school rules should be observed. Students must treat staff and other students with respect.',
    urdu:'اسکول کی وردی، صفائی اور جاری کردہ قواعد کی پابندی کی جائے۔ طلبہ اساتذہ، عملے اور دوسرے طلبہ کے ساتھ احترام سے پیش آئیں۔'),
  (english:'Students should complete assigned work and take part in assessments. Guardians should cooperate with teachers and attend scheduled meetings when possible.',
    urdu:'طلبہ تفویض کردہ کام مکمل کریں اور امتحانات میں حصہ لیں۔ سرپرست اساتذہ سے تعاون کریں اور ممکن ہو تو مقررہ ملاقاتوں میں شرکت کریں۔'),
  (english:'Fees and other approved charges are payable according to the fee schedule communicated by the school. Any concession or payment arrangement requires school approval.',
    urdu:'فیس اور دیگر منظور شدہ واجبات اسکول کی جانب سے بتائے گئے شیڈول کے مطابق ادا کیے جائیں۔ رعایت یا ادائیگی کے کسی انتظام کے لیے اسکول کی منظوری ضروری ہے۔'),
  (english:'Students should care for school books, equipment and property. Loss or damage should be reported to the school office.',
    urdu:'طلبہ اسکول کی کتابوں، سامان اور املاک کی حفاظت کریں۔ کسی نقصان یا گمشدگی کی اطلاع اسکول کے دفتر کو دیں۔'),
  (english:'Guardians should keep contact and emergency information up to date and inform the school of relevant health or support needs.',
    urdu:'سرپرست رابطے اور ہنگامی معلومات تازہ رکھیں اور صحت یا اضافی معاونت کی متعلقہ ضروریات سے اسکول کو آگاہ کریں۔'),
  (english:'The guardian should follow the school’s authorized arrival, collection and safety procedures. Changes to authorized collection arrangements should be reported.',
    urdu:'سرپرست اسکول آنے، بچے کو لے جانے اور حفاظت کے منظور شدہ طریقوں کی پابندی کریں۔ بچے کو لے جانے کے مجاز انتظام میں تبدیلی کی اطلاع دیں۔'),
  (english:'Transfer, withdrawal and school leaving documents are handled through the school’s published procedures. The guardian should contact the office for the applicable requirements.',
    urdu:'منتقلی، اسکول چھوڑنے اور متعلقہ دستاویزات کا عمل اسکول کے جاری کردہ طریقہ کار کے مطابق ہوگا۔ متعلقہ شرائط کے لیے سرپرست دفتر سے رابطہ کریں۔'),
];
const admissionDeclaration=(english:'I confirm that the information supplied is accurate to the best of my knowledge. I have read and understood the school-approved admission conditions and will cooperate with the school.',
  urdu:'میں تصدیق کرتا / کرتی ہوں کہ فراہم کردہ معلومات میرے علم کے مطابق درست ہیں۔ میں نے اسکول کی منظور شدہ شرائط داخلہ پڑھ اور سمجھ لی ہیں اور اسکول سے تعاون کروں گا / گی۔');

class _UrduBlock {
  const _UrduBlock(this.image,this.width,this.height);
  final pw.MemoryImage image;
  final double width,height;
  pw.Widget widget()=>pw.Align(alignment:pw.Alignment.centerRight,child:pw.Image(image,width:width,height:height));
}
/// Use Flutter's paragraph engine as in the exam-paper generator, because
/// Nastaliq requires contextual glyph shaping. Only Urdu runs become images.
abstract final class BilingualAdmissionPdf {
  static const _navy=PdfColor.fromInt(0xff183853);
  static const _teal=PdfColor.fromInt(0xff207976);
  static const _pale=PdfColor.fromInt(0xffedf5f5);
  static const _family='AdmissionNastaliqPdf';
  static Future<void>? _fontLoad;
  static Future<void> _ensureFont()async{
    final pending=_fontLoad??=_loadFont();
    try{await pending;}catch(_){if(identical(_fontLoad,pending))_fontLoad=null;rethrow;}
  }
  static Future<void> _loadFont()async{
    final loader=FontLoader(_family);
    loader.addFont(SchoolPrintAssets.load('assets/fonts/NotoNastaliqUrdu-Regular.ttf'));
    loader.addFont(SchoolPrintAssets.load('assets/fonts/NotoNastaliqUrdu-Bold.ttf'));
    await loader.load();
  }
  static Future<_UrduBlock> _urdu(String text,{required double width,double size=10,bool bold=false})async{
    final builder=ui.ParagraphBuilder(ui.ParagraphStyle(
      textDirection:ui.TextDirection.rtl,textAlign:ui.TextAlign.right,
      fontFamily:_family,fontSize:size,height:1.75,locale:const ui.Locale('ur','PK')));
    builder.pushStyle(ui.TextStyle(fontFamily:_family,fontSize:size,
      color:const ui.Color(0xff183853),locale:const ui.Locale('ur','PK'),
      fontWeight:bold?ui.FontWeight.w700:ui.FontWeight.w400));
    builder.addText(text);builder.pop();
    final paragraph=builder.build()..layout(ui.ParagraphConstraints(width:width));
    final height=paragraph.height+4;
    if(height>400){paragraph.dispose();throw const FormatException('Admission text is too long to print safely.');}
    const scale=4.0;
    final recorder=ui.PictureRecorder();
    final canvas=ui.Canvas(recorder)..scale(scale);
    canvas.drawParagraph(paragraph,const ui.Offset(0,1));
    final picture=recorder.endRecording();
    ui.Image? image;
    try{
      image=await picture.toImage((width*scale).ceil(),(height*scale).ceil());
      final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
      if(bytes==null)throw StateError('Urdu rendering failed.');
      return _UrduBlock(pw.MemoryImage(bytes.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes)),width,height);
    }finally{image?.dispose();picture.dispose();paragraph.dispose();}
  }
  static pw.Widget _english(String value,{double size=9,bool bold=false,PdfColor color=_navy})=>pw.Text(value,
    textDirection:pw.TextDirection.ltr,textAlign:pw.TextAlign.left,
    style:pw.TextStyle(fontSize:size,color:color,fontWeight:bold?pw.FontWeight.bold:pw.FontWeight.normal));
  static Future<pw.Widget> _heading(String english,String urdu)async{
    final right=await _urdu(urdu,width:240,size:11,bold:true);
    return pw.Container(margin:const pw.EdgeInsets.only(top:5,bottom:3),padding:const pw.EdgeInsets.symmetric(horizontal:6,vertical:2),
      color:_pale,child:pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.center,children:[
        pw.Expanded(child:_english(english,size:10,bold:true)),right.widget(),
      ]));
  }
  static Future<pw.Widget> _field(String label,String value)async{
    final right=await _urdu(admissionUrduLabel(label),width:140,size:9.5);
    return pw.Container(margin:const pw.EdgeInsets.symmetric(vertical:2),padding:const pw.EdgeInsets.all(5),
      decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.5),borderRadius:pw.BorderRadius.circular(3)),
      child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
        pw.Row(children:[pw.Expanded(child:_english(label,size:9,bold:true)),right.widget()]),
        pw.Container(constraints:pw.BoxConstraints(minHeight:['Street / house','Medical conditions','Allergies / medication alerts','Learning needs / accommodations','Previous results / transcripts'].contains(label)?30:19),child:_english(value,size:10)),
      ]));
  }
  static Future<pw.Widget> _parallel(String english,String urdu,{bool bold=false})async{
    final right=await _urdu(urdu,width:252,size:10.5,bold:bold);
    return pw.Container(padding:const pw.EdgeInsets.symmetric(vertical:3),decoration:const pw.BoxDecoration(
      border:pw.Border(bottom:pw.BorderSide(color:PdfColors.grey300,width:.45))),
      child:pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
        pw.Expanded(child:_english(english,size:8.5,bold:bold)),
        pw.SizedBox(width:12),right.widget(),
      ]));
  }
  /// Separate manual-only employment agreement; no staff data is loaded.
  static Future<Uint8List> buildEmploymentContract({
    Map<String,String> values=const {},List<pw.Widget> extraTerms=const [],
  })async{
    await _ensureFont();
    final a=await SchoolPrintAssets.standard();
    final doc=pw.Document(title:'Teacher employment contract',author:SchoolPrintIdentity.name,
      theme:pw.ThemeData.withFont(base:pw.Font.ttf(a.regular),bold:pw.Font.ttf(a.bold),fontFallback:[pw.Font.ttf(a.arabic)]));
    final crest=await rootBundle.load('assets/certificates/logo_2.png');
    final logo=pw.MemoryImage(crest.buffer.asUint8List(crest.offsetInBytes,crest.lengthInBytes));
    final title=await _urdu('معاہدہ ملازمت برائے اساتذہ',width:225,size:13,bold:true);
    final englishHead=await _urdu('اردو — شرائط و ضوابط',width:248,size:10,bold:true);
    Future<pw.Widget> cell(MapEntry<String,String> f)async{
      final label=await _urdu(f.value,width:125,size:8.5);
      final value=(values[f.key]??'').trim();
      final rtl=RegExp(r'[\u0600-\u06ff\u0750-\u077f\u08a0-\u08ff]').hasMatch(value);
      final answer=rtl?(await _urdu(value,width:245,size:9.5)).widget():_english(value,size:10);
      return pw.Expanded(child:pw.Container(
        margin:const pw.EdgeInsets.all(2),padding:const pw.EdgeInsets.symmetric(horizontal:5,vertical:2),
        decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.5),
          borderRadius:pw.BorderRadius.circular(3)),
        child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
          pw.Row(children:[pw.Expanded(child:_english(f.key,size:7.5,bold:true)),label.widget()]),
          pw.Container(constraints:const pw.BoxConstraints(minHeight:20),
            padding:const pw.EdgeInsets.symmetric(horizontal:2,vertical:2),child:answer),
        ])));
    }
    Future<List<pw.Widget>> grid(Map<String,String> fields)async{
      final entries=fields.entries.toList(),rows=<pw.Widget>[];
      for(var i=0;i<entries.length;i+=2){
        rows.add(pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          await cell(entries[i]),if(i+1<entries.length)await cell(entries[i+1])else pw.Expanded(child:pw.SizedBox()),
        ]));
      }
      return rows;
    }
    final identity=<pw.Widget>[
      await _heading('A. Employee & appointment particulars','الف۔ ملازم اور تقرری کی تفصیلات'),
      ...await grid(contractIdentityFields),
      await _heading('B. Salary, benefits & working arrangements','ب۔ تنخواہ، مراعات اور اوقات کار'),
      ...await grid(contractPayFields),
    ];
    final negotiated=<pw.Widget>[
      await _heading('C. Other agreed employment particulars','ج۔ دیگر متفقہ شرائط ملازمت'),
      ...await grid(contractExtraFields),
      await _heading('D. Assigned duties / additional agreed conditions','د۔ تفویض کردہ فرائض / اضافی متفقہ شرائط'),
      if(extraTerms.isNotEmpty)...extraTerms else pw.Container(height:230,
        decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.6),borderRadius:pw.BorderRadius.circular(3))),
      pw.SizedBox(height:8),
      await _parallel('Complete all agreed particulars before signing. Both parties should retain a signed copy.',
        'دستخط کرنے سے پہلے تمام متفقہ تفصیلات مکمل کریں۔ دونوں فریق دستخط شدہ نقل اپنے پاس رکھیں۔'),
    ];
    final policies=<pw.Widget>[
      await _heading('School policy & teacher terms and conditions','اسکول کی پالیسیاں، قواعد و ضوابط اور اساتذہ کی شرائط'),
      pw.Container(color:_pale,padding:const pw.EdgeInsets.all(5),child:pw.Row(children:[
        pw.Expanded(child:_english('English | Policies & terms',bold:true)),englishHead.widget(),
      ])),
    ];
    for(final row in teacherPolicy){
      if(row.heading){policies.add(await _heading(row.en,row.ur));continue;}
      final right=await _urdu(row.ur,width:248,size:10);
      policies.add(pw.Container(decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey300,width:.45)),
        child:pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          pw.Expanded(child:pw.Padding(padding:const pw.EdgeInsets.all(5),child:_english(row.en,size:9))),
          pw.Container(width:260,padding:const pw.EdgeInsets.all(5),decoration:const pw.BoxDecoration(border:pw.Border(left:pw.BorderSide(color:PdfColors.grey300,width:.45))),child:right.widget()),
        ])));
    }
    policies.addAll([
      await _heading('Teacher acknowledgment and agreement','استاد کا اقرار اور معاہدہ'),
      await _parallel(teacherAcknowledgment.en,teacherAcknowledgment.ur),
      pw.SizedBox(height:8),
      pw.Row(children:[for(final label in ['Teacher signature / thumb impression','Principal signature','Director / school stamp'])
        pw.Expanded(child:pw.Container(height:56,margin:const pw.EdgeInsets.all(3),padding:const pw.EdgeInsets.all(5),
          decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.6)),
          child:_english(label,size:8,bold:true)))]),
      pw.Container(height:32,padding:const pw.EdgeInsets.all(5),decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.6)),child:_english('Date of acknowledgment',size:8)),
    ]);
    pw.Widget header(pw.Context context)=>pw.Column(children:[
      pw.Row(children:[
        pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          _english('HUMAN RESOURCES | CONFIDENTIAL',size:8,bold:true),
          _english(SchoolPrintIdentity.name,size:16,bold:true),
          _english(SchoolPrintIdentity.address+' | '+SchoolPrintIdentity.phones,size:8),
        ])),pw.Image(logo,width:50,height:50,fit:pw.BoxFit.contain),
      ]),
      pw.Divider(color:_teal,height:7),
      pw.Row(children:[pw.Expanded(child:_english('TEACHER EMPLOYMENT CONTRACT',size:13,bold:true)),title.widget()]),
    ]);
    pw.Widget footer(pw.Context context)=>pw.Column(children:[
      pw.SizedBox(height:5),
      pw.Row(children:[for(final label in ['Employee signature','Principal / authorized officer signature'])
        pw.Expanded(child:pw.Container(height:37,margin:const pw.EdgeInsets.all(3),padding:const pw.EdgeInsets.all(4),
          decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.6)),child:_english(label,size:8,bold:true)))]),
      pw.Divider(color:PdfColors.grey300,height:5),
      pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
        _english(SchoolPrintIdentity.name+' | Confidential',size:7),
        _english('Page '+context.pageNumber.toString()+' of '+context.pagesCount.toString(),size:7),
      ]),
    ]);
    for(final content in [identity,negotiated,policies])doc.addPage(pw.MultiPage(
      pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.fromLTRB(24,22,24,22),
      maxPages:30,header:header,footer:footer,build:(_)=>content));
    return doc.save();
  }
  static Future<Uint8List> build({required List<AdmissionPrintSection> sections,required bool blank,String generated=''})async{
    if(!blank)throw ArgumentError('Admission applications must be blank.');
    await _ensureFont();
    final assets=await SchoolPrintAssets.standard();
    final doc=pw.Document(title:'Bilingual admission form',author:SchoolPrintIdentity.name,
      theme:pw.ThemeData.withFont(base:pw.Font.ttf(assets.regular),bold:pw.Font.ttf(assets.bold),fontFallback:[pw.Font.ttf(assets.arabic)]));
    final crest=await rootBundle.load('assets/certificates/logo_2.png');
    final logo=pw.MemoryImage(crest.buffer.asUint8List(crest.offsetInBytes,crest.lengthInBytes));
    final title=await _urdu('درخواست برائے داخلہ',width:200,size:16,bold:true);
    final school=await _urdu('دی صفہ ہائی اسکول، سخرا، سوات',width:190,size:11,bold:true);
    final mode=await _urdu('خفیہ — صرف نئے داخلے کے لیے',width:240,size:9.5);
    final pageOne=<pw.Widget>[
      await _parallel('Complete by hand. Required identifiers are assigned by the school app; this is not proof of enrollment. Health details are optional and confidential.',
        'ہاتھ سے پُر کریں۔ رجسٹریشن اور رول نمبر اسکول ایپ جاری کرے گی۔ یہ داخلے کا ثبوت نہیں ہے۔ طبی معلومات اختیاری اور خفیہ ہیں۔'),
    ];
    final office=<pw.Widget>[];
    for(final section in sections){
      final target=section.title=='Office use / document checklist'?office:pageOne;
      target.add(await _heading(section.title,admissionUrduLabel(section.title)));
      for(var i=0;i<section.fields.length;i+=2){
        final left=section.fields[i];
        target.add(pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          pw.Expanded(child:await _field(left.label,'')),pw.SizedBox(width:6),
          pw.Expanded(child:i+1<section.fields.length?await _field(section.fields[i+1].label,''):pw.SizedBox()),
        ]));
      }
    }
    final terms=<pw.Widget>[
      await _heading('Admission terms & conditions','داخلے کی شرائط و ضوابط'),
      await _parallel('Proposed school terms — management must approve the wording before official use.',
        'مجوزہ اسکول شرائط — سرکاری استعمال سے پہلے انتظامیہ ان کی منظوری دے۔',bold:true),
      for(var i=0;i<admissionTerms.length;i++)await _parallel(
        '${i+1}. ${admissionTerms[i].english}','${admissionTerms[i].urdu}  (${i+1})'),
      await _heading('Parent / guardian declaration','والدین / سرپرست کا اقرار نامہ'),
      await _parallel(admissionDeclaration.english,admissionDeclaration.urdu),
      ...office,
      pw.SizedBox(height:12),
      pw.Row(children:[for(final label in ['Parent / guardian signature','Admissions officer signature','School stamp / date'])pw.Expanded(child:pw.Container(height:55,margin:const pw.EdgeInsets.all(3),padding:const pw.EdgeInsets.all(5),decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.5)),child:_english(label,size:8,bold:true)))]),
    ];
    pw.Widget header(pw.Context context)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.stretch,children:[
      pw.Container(height:3,color:_teal),pw.SizedBox(height:5),
      pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.center,children:[
        pw.Image(logo,width:44,height:44),pw.SizedBox(width:7),
        pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          _english(SchoolPrintIdentity.name,size:15,bold:true),
          _english(SchoolPrintIdentity.address+' | '+SchoolPrintIdentity.phones,size:7.5),
          _english(SchoolPrintIdentity.email,size:7.5),
        ])),school.widget(),
      ]),
      pw.Divider(color:_teal,height:7),
      pw.Row(children:[pw.Expanded(child:_english('Admission application',size:17,bold:true)),title.widget()]),
      pw.Row(children:[pw.Expanded(child:_english('CONFIDENTIAL | NEW ADMISSION APPLICATION',size:8,bold:true,color:_teal)),mode.widget()]),
    ]);
    pw.Widget footer(pw.Context c)=>pw.Column(children:[
      pw.Divider(color:PdfColors.grey300,height:5),
      pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
        _english('Confidential | Authorized school office only',size:7.5),
        if(generated.isNotEmpty)_english('Prepared: '+generated+' PKT',size:7),
        _english('Page ${c.pageNumber} of ${c.pagesCount}',size:7.5),
      ]),
    ]);
    // Start the agreement on a new sheet. Multipage layout allows long saved
    // values or terms to wrap rather than shrink below legible print size.
    for(final content in [pageOne,terms]){
      doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(24),
        maxPages:12,header:header,footer:footer,build:(_)=>content));
    }
    return doc.save();
  }
}
