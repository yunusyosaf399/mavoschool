import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../data/school_print_assets.dart';
import '../data/school_print_identity.dart';
import '../data/finance_document_reports.dart';
import '../data/bilingual_admission_pdf.dart';
import 'school_pdf_preview.dart';
import '../data/authorization_storage.dart';
import 'authorization_settings_page.dart';

/// Shared editor. Drafts are local and do not issue or approve personnel decisions.
class SchoolLetterEditor extends StatefulWidget {
  const SchoolLetterEditor({super.key,required this.title,required this.urduTitle,
    this.fields=const {},this.experience=false,this.contract=false,this.employeeSigned=false,this.finance,this.branding,this.registeredLogo,this.beforeGenerate}):assert(branding==null||(employeeSigned&&!experience&&!contract&&finance==null)),assert(registeredLogo==null||branding!=null);
  final String title,urduTitle;
  final Map<String,String> fields;
  final bool experience,contract,employeeSigned;
  final FinancePrintData? finance;
  final RegisteredPrintIdentity? branding;
  final Uint8List? registeredLogo;
  final Future<void> Function()? beforeGenerate;
  @override State<SchoolLetterEditor> createState()=>_SchoolLetterEditorState();
}
const _urduFields=<String,String>{'Employee name':'ملازم کا نام','Designation':'عہدہ','Employee number':'ملازم نمبر','Email':'ای میل','Phone':'فون','Address':'پتہ','Joining date':'تاریخ تقرری','Employment type':'ملازمت کی نوعیت','Salary / pay frequency':'تنخواہ اور ادائیگی','Working hours':'اوقات کار','Reporting officer':'نگران افسر','Service start':'ملازمت کی ابتدا','Service end / through':'ملازمت کی آخری تاریخ','Last working day':'آخری یوم کار','Reference':'حوالہ','Student name':'طالب علم کا نام','Registration number':'رجسٹریشن نمبر','Class':'جماعت','Guardian':'سرپرست','Father name':'والد کا نام'};
typedef LetterRun=({String text,bool bold,bool italic,bool underline});
List<LetterRun> letterRuns(String line){
  final runs=<LetterRun>[];
  final re=RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*|__(.+?)__');
  var last=0;
  for(final m in re.allMatches(line)){
    if(m.start>last)runs.add((text:line.substring(last,m.start),bold:false,italic:false,underline:false));
    runs.add((text:m.group(1)??m.group(2)??m.group(3)!,bold:m.group(1)!=null,italic:m.group(2)!=null,underline:m.group(3)!=null));
    last=m.end;
  }
  if(last<line.length)runs.add((text:line.substring(last),bold:false,italic:false,underline:false));
  return runs;
}
String letterRoman(int n){
  final out=StringBuffer();
  const values=[1000,900,500,400,100,90,50,40,10,9,5,4,1];
  const symbols=['M','CM','D','CD','C','XC','L','XL','X','IX','V','IV','I'];
  for(var i=0;i<values.length;i++){while(n>=values[i]){out.write(symbols[i]);n-=values[i];}}
  return out.toString();
}
typedef _Draft=({String title,Map<String,String> fields,String body,bool rtl,String family,double size,TextAlign alignment,bool contract,bool employeeSigned,FinancePrintData? finance,bool experience,String reference,AppliedAuthorization authorization,RegisteredPrintIdentity? branding,Uint8List? registeredLogo});
class _LetterPdf {
  static const _navy=PdfColor.fromInt(0xff183853);
  static Future<void>? _fonts;
  static Future<void> _ensureFonts()async{
    final loader=FontLoader('LetterNastaliq');
    loader.addFont(SchoolPrintAssets.load('assets/fonts/NotoNastaliqUrdu-Regular.ttf'));
    loader.addFont(SchoolPrintAssets.load('assets/fonts/NotoNastaliqUrdu-Bold.ttf'));
    await loader.load();
  }
  // Rasterize using Flutter's contextual Urdu shaping; split at line boundaries.
  static Future<List<pw.Widget>> _paragraph(String line,_Draft d,{bool bold=false,double? size})async{
    const width=499.0;
    final family=d.rtl?'LetterNastaliq':d.family;
    final builder=ui.ParagraphBuilder(ui.ParagraphStyle(
      textDirection:d.rtl?ui.TextDirection.rtl:ui.TextDirection.ltr,
      textAlign:d.alignment,fontFamily:family,fontSize:size??d.size,height:d.rtl?1.9:1.45));
    for(final r in letterRuns(line)){
      builder.pushStyle(ui.TextStyle(fontFamily:family,fontSize:size??d.size,
        color:const ui.Color(0xff18232b),fontWeight:bold||r.bold?ui.FontWeight.w700:ui.FontWeight.w400,
        fontStyle:r.italic?ui.FontStyle.italic:ui.FontStyle.normal,
        decoration:r.underline?ui.TextDecoration.underline:ui.TextDecoration.none));
      builder.addText(r.text);builder.pop();
    }
    final p=builder.build()..layout(const ui.ParagraphConstraints(width:width));
    final result=<pw.Widget>[];
    try{
      final lines=p.computeLineMetrics();
      var top=0.0;
      for(var i=0;i<lines.length;i++){
        final bottom=i+1<lines.length?lines[i+1].baseline-lines[i+1].ascent:p.height;
        if(i+1<lines.length&&bottom-top<300)continue;
        final height=(bottom-top+2).clamp(2.0,430.0).toDouble();
        const scale=4.0;
        final rec=ui.PictureRecorder();
        final canvas=ui.Canvas(rec)..scale(scale);
        canvas.clipRect(ui.Rect.fromLTWH(0,0,width,height));
        canvas.drawParagraph(p,ui.Offset(0,-top));
        final picture=rec.endRecording();
        ui.Image? image;
        try{
          image=await picture.toImage((width*scale).ceil(),(height*scale).ceil());
          final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
          if(bytes==null)throw StateError('Letter text could not be rendered.');
          result.add(pw.Image(pw.MemoryImage(bytes.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes)),width:width,height:height));
        }finally{image?.dispose();picture.dispose();}
        top=bottom;
      }
    }finally{p.dispose();}
    return result;
  }
  static Future<Uint8List> build(_Draft d)async{
    if(d.body.length>16000)throw const FormatException('Letter is too long.');
    await (_fonts??=_ensureFonts());
    if(d.contract){
      final extra=<pw.Widget>[];
      for(final line in d.body.split('\n')){
        if(line.trim().isEmpty){if(d.body.trim().isNotEmpty)extra.add(pw.SizedBox(height:8));}
        else{extra.addAll(await _paragraph(line,d));}
      }
      return BilingualAdmissionPdf.buildEmploymentContract(values:d.fields,extraTerms:extra);
    }
    final a=await SchoolPrintAssets.standard();
    pw.MemoryImage? logo;
    if(d.branding==null){
      final crest=await rootBundle.load('assets/certificates/logo_2.png');
      logo=pw.MemoryImage(crest.buffer.asUint8List(crest.offsetInBytes,crest.lengthInBytes));
    }else if(d.registeredLogo!=null){
      logo=pw.MemoryImage(d.registeredLogo!);
    }
    final name=d.branding?.name??SchoolPrintIdentity.name,address=d.branding?.address??SchoolPrintIdentity.address,
      phones=d.branding?.phones??SchoolPrintIdentity.phones,email=d.branding?.email??SchoolPrintIdentity.email;
    final doc=pw.Document(title:d.title,author:name,
      theme:pw.ThemeData.withFont(base:pw.Font.ttf(a.regular),bold:pw.Font.ttf(a.bold),fontFallback:[pw.Font.ttf(a.arabic)]));
    final finance=d.finance;
    final body=<pw.Widget>[
      if(d.experience)...[
        pw.SizedBox(height:18),
        pw.Text('Ref: '+d.reference,style:const pw.TextStyle(fontSize:10)),
        pw.Text('Date: '+(d.fields[d.rtl?'تاریخ':'Date']??''),style:const pw.TextStyle(fontSize:10)),
        pw.SizedBox(height:36),
        if(!d.rtl)pw.Center(child:pw.Text('EXPERIENCE CERTIFICATE',style:pw.TextStyle(fontSize:18,color:_navy,fontWeight:pw.FontWeight.bold)))else ...await _paragraph(d.title,d,bold:true,size:18),
        pw.SizedBox(height:10),
        if(!d.rtl)pw.Center(child:pw.Text('TO WHOM IT MAY CONCERN',style:pw.TextStyle(fontSize:13,fontWeight:pw.FontWeight.bold,decoration:pw.TextDecoration.underline)))else ...await _paragraph('جس سے متعلق ہو',d,bold:true,size:16),
        pw.SizedBox(height:24),
      ]else ...[
      ...await _paragraph(d.title,d,bold:true,size:18),
      pw.SizedBox(height:12),
      for(final e in d.fields.entries)
        if(e.value.trim().isNotEmpty)...await _paragraph(e.key+': '+e.value,d,size:10.5),
      pw.SizedBox(height:16),
      ],
      for(final line in d.body.split('\n'))
        if(line.trim().isEmpty)pw.SizedBox(height:10)else ...await _paragraph(line,d),
      if(finance!=null)...[
        pw.SizedBox(height:12),
        ...await _paragraph(finance.subtitle,d,bold:true,size:11),
        for(final m in finance.metrics)...await _paragraph(m.$1+': '+m.$2,d,size:10),
        if(finance.rows.isNotEmpty&&finance.headers.isNotEmpty)pw.TableHelper.fromTextArray(
          headers:finance.headers,data:finance.rows,
          headerStyle:pw.TextStyle(fontWeight:pw.FontWeight.bold,color:PdfColors.white,fontSize:8),
          headerDecoration:const pw.BoxDecoration(color:_navy),cellStyle:const pw.TextStyle(fontSize:8),
          cellPadding:const pw.EdgeInsets.all(4),border:pw.TableBorder.all(color:PdfColors.grey300,width:.4)),
        if(finance.rows.isEmpty)pw.Text('No matching records.',style:const pw.TextStyle(fontSize:10)),
        pw.SizedBox(height:8),
        ...await _paragraph(finance.note,d,size:9),
      ],
      pw.SizedBox(height:30),
      pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
        if(d.contract||d.employeeSigned)pw.Column(children:[pw.Text('______________________'),pw.Text('Employee signature')]),
        if(!d.employeeSigned)...[
          pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            if(d.authorization.signatureBytes!=null)pw.Image(pw.MemoryImage(d.authorization.signatureBytes!),width:115,height:42,fit:pw.BoxFit.contain)
            else pw.SizedBox(height:35),
            pw.Container(width:160,child:pw.Divider(color:PdfColors.grey600,height:4)),
            pw.Text(d.authorization.signature?.name??'Authorized officer',style:pw.TextStyle(fontWeight:pw.FontWeight.bold,fontSize:10)),
            pw.Text(d.authorization.signature?.role??'Signature',style:const pw.TextStyle(fontSize:9)),
          ])),
          pw.Column(children:[
            if(d.authorization.badgeBytes!=null)pw.Image(pw.MemoryImage(d.authorization.badgeBytes!),width:70,height:70,fit:pw.BoxFit.contain)
            else pw.Container(width:75,height:54,decoration:pw.BoxDecoration(border:pw.Border.all(color:PdfColors.grey400,width:.5))),
            pw.Text(d.authorization.badge?.name??'School stamp',style:const pw.TextStyle(fontSize:8)),
          ]),
        ],
      ]),
    ];
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.fromLTRB(48,38,48,38),maxPages:100,
      header:(_)=>pw.Column(children:[
        pw.Row(children:[
          if(!d.experience&&logo!=null)...[pw.Image(logo,width:65,height:65,fit:pw.BoxFit.contain),pw.SizedBox(width:13)],
          if(d.experience)pw.Expanded(child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[pw.Text('OFFICIAL CORRESPONDENCE',style:pw.TextStyle(fontSize:10,fontWeight:pw.FontWeight.bold,color:_navy)),pw.Text('Human Resources | Confidential',style:const pw.TextStyle(fontSize:9))])),
          pw.Expanded(child:pw.Column(crossAxisAlignment:d.experience?pw.CrossAxisAlignment.end:pw.CrossAxisAlignment.start,children:[
            pw.Text(name,textAlign:d.experience?pw.TextAlign.right:pw.TextAlign.left,style:pw.TextStyle(fontSize:d.experience?15:19,fontWeight:pw.FontWeight.bold,color:_navy)),
            pw.Text(address,style:const pw.TextStyle(fontSize:10)),
            pw.Text(phones,style:const pw.TextStyle(fontSize:9)),
            if(!d.experience)pw.Text(email,style:const pw.TextStyle(fontSize:9)),
          ])),
          if(d.experience&&logo!=null)...[pw.SizedBox(width:10),pw.Image(logo,width:65,height:65,fit:pw.BoxFit.contain)],
        ]),
        pw.SizedBox(height:8),pw.Divider(color:_navy),pw.SizedBox(height:10),
      ]),
      footer:(c)=>pw.Column(children:[pw.Divider(color:PdfColors.grey400),
        if(d.experience)pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[for(final item in [name,address,phones+'\n'+email])pw.Expanded(child:pw.Padding(padding:const pw.EdgeInsets.only(right:7),child:pw.Text(item,style:const pw.TextStyle(fontSize:8))))]),pw.Align(alignment:pw.Alignment.centerRight,
        child:pw.Text('Page '+c.pageNumber.toString()+' / '+c.pagesCount.toString(),style:const pw.TextStyle(fontSize:8)))]),
      build:(_)=>body));
    return doc.save();
  }
}
class _SchoolLetterEditorState extends State<SchoolLetterEditor>{
  late final _fields=<String,TextEditingController>{for(final e in widget.fields.entries)e.key:TextEditingController(text:e.value)};
  final _body=TextEditingController(),_focus=FocusNode();
  bool _rtl=false,_rendering=false,_exporting=false,_dirty=true;
  String _family='sans-serif',_performance='Service only';
  double _size=12;
  TextAlign _alignment=TextAlign.left;
  Timer? _timer;
  int _revision=0,_page=1;
  SchoolPdfPreviewPage? _frame;
  String? _error;
  String? _issuedReference;
  AppliedAuthorization _authorization=const AppliedAuthorization();
  late final _date=TextEditingController(text:DateTime.now().toUtc().add(const Duration(hours:5)).toIso8601String().substring(0,10));
  @override void initState(){super.initState();_changed();}
  @override void dispose(){
    _timer?.cancel();
    for(final c in _fields.values)c.dispose();
    _body.dispose();_date.dispose();_focus.dispose();
    final frame=_frame;if(frame!=null)unawaited(MemoryImage(frame.png).evict());
    super.dispose();
  }
  _Draft _snapshot()=>(title:_rtl?widget.urduTitle:widget.title,
    fields:{if(!widget.contract)(_rtl?'تاریخ':'Date'):_date.text,for(final e in _fields.entries)(widget.contract?e.key:(_rtl?(_urduFields[e.key]??e.key):e.key)):e.value.text},body:_body.text,
    rtl:_rtl,family:_family,size:_size,alignment:_alignment,contract:widget.contract,employeeSigned:widget.employeeSigned,finance:widget.finance,experience:widget.experience,reference:_issuedReference??'Assigned on issue',authorization:_authorization,branding:widget.branding,registeredLogo:widget.registeredLogo);
  void _changed({bool resetPage=true}){
    _revision++;_dirty=true;if(resetPage)_page=1;
    _timer?.cancel();_timer=Timer(const Duration(milliseconds:500),()=>unawaited(_preview()));
    if(mounted)setState(()=>_error=null);
  }
  Future<void> _preview()async{
    if(!mounted||_rendering||_exporting)return;
    final revision=_revision,draft=_snapshot(),page=_page;
    setState((){_rendering=true;_dirty=false;});
    try{
      final bytes=await _LetterPdf.build(draft);
      if(!mounted||revision!=_revision)return;
      final frame=await loadSchoolPdfPreview(bytes,page);
      if(!mounted||revision!=_revision)return;
      final old=_frame;if(old!=null)unawaited(MemoryImage(old.png).evict());
      setState((){_frame=frame;_page=frame.page;});
    }catch(e){if(mounted&&revision==_revision)setState(()=>_error='Preview unavailable. '+e.toString());}
    finally{if(mounted){setState(()=>_rendering=false);if(_dirty){_timer?.cancel();_timer=Timer(const Duration(milliseconds:250),()=>unawaited(_preview()));}}}
  }
  void _format(String mark){
    final selection=_body.selection;
    final a=selection.isValid?selection.start:_body.text.length,b=selection.isValid?selection.end:_body.text.length;
    final text=_body.text.substring(a,b);
    final formatted=text.split('\n').map((line)=>mark+line+mark).join('\n');
    _body.value=TextEditingValue(text:_body.text.replaceRange(a,b,formatted),
      selection:TextSelection(baseOffset:a+mark.length,extentOffset:a+formatted.length-mark.length));
    _focus.requestFocus();_changed();
  }
  void _list(String kind){
    final s=_body.selection,t=_body.text;
    final start=s.isValid?s.start:t.length,end=s.isValid?s.end:t.length;
    final a=start==0?0:t.lastIndexOf('\n',start-1)+1;
    final lines=t.substring(a,end).split('\n');
    final replacement=[for(var i=0;i<lines.length;i++) (kind=='bullet'?'• ':kind=='roman'?letterRoman(i+1)+'. ':(i+1).toString()+'. ')+lines[i]].join('\n');
    _body.value=TextEditingValue(text:t.replaceRange(a,end,replacement),selection:TextSelection.collapsed(offset:a+replacement.length));
    _focus.requestFocus();_changed();
  }
  Future<void> _template()async{
    final name=_fields['Employee name']?.text.trim()??'',designation=_fields['Designation']?.text.trim()??'',
      from=_fields['Service start']?.text.trim()??'',to=_fields['Service end / through']?.text.trim()??'';
    final now=DateTime.now().toUtc().add(const Duration(hours:5));
    final ongoing=to.toLowerCase()=='present'||to.toLowerCase()=='till date'||to=='تاحال';
    final start=DateTime.tryParse(from),end=ongoing?DateTime.tryParse(now.toIso8601String().substring(0,10)):DateTime.tryParse(to);
    if(name.isEmpty||designation.isEmpty||start==null||end==null||start.isAfter(end)||end.isAfter(now)){
      setState(()=>_error='Enter verified name, designation and service dates (YYYY-MM-DD); use Present for ongoing service.');return;
    }
    final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Verify template wording'),content:const Text('Confirm the service period and selected performance wording are accurate. This replaces the current body.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Use template'))]));
    if(accepted!=true||!mounted)return;
    final rating=_performance=='Service only'?'':_performance.toLowerCase();
    final urRating=switch(_performance){'Satisfactory'=>'تسلی بخش','Good'=>'اچھی','Very good'=>'بہت اچھی',_=>'عمدہ'};
    final guardian=_fields['Father / guardian name']?.text.trim()??'',address=_fields['Address']?.text.trim()??'';
    final identity=name+(guardian.isEmpty?'':', child of '+guardian)+(address.isEmpty?'':', residing at '+address);
    final urIdentity=name+(guardian.isEmpty?'':'، والد / سرپرست: '+guardian)+(address.isEmpty?'':'، رہائش: '+address);
    _body.text=_rtl?'تصدیق کی جاتی ہے کہ '+urIdentity+' نے '+SchoolPrintIdentity.name+' میں بطور '+designation+'، '+from+' سے '+(ongoing?'تاحال':to)+' تک خدمات انجام دیں۔'
      +(rating.isEmpty?'':'\n\nملازم کی کارکردگی '+urRating+' رہی۔')
      +'\n\nیہ سرٹیفکیٹ مذکورہ مدت ملازمت کی تصدیق کے لیے جاری کیا جاتا ہے۔'
      :'This is to certify that **'+identity+'** '+(ongoing?'has served':'served')+' as **'+designation+'** at '+SchoolPrintIdentity.name+' from '+from+(ongoing?' to the present date.':' through '+to+'.')
      +(rating.isEmpty?'':'\n\nDuring this period, the employee demonstrated '+rating+' performance in the assigned responsibilities.')
      +'\n\nThis certificate is issued for official use as a record of the verified service. We wish the employee success in future endeavours.';
    _changed();
  }
  Future<void> _finish()async{
    if(_exporting||_rendering)return;
    if(_body.text.trim().isEmpty&&widget.finance==null&&!widget.contract){setState(()=>_error='Write the letter before generating the PDF.');return;}
    if(widget.contract||widget.experience||widget.title=='Appointment letter'){
      if((_fields['Employee name']?.text.trim()??'').isEmpty){setState(()=>_error='Enter the employee name.');return;}
    }
    if(widget.experience){
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Review experience letter'),content:const Text('Confirm that the employee details, dates, and final letter wording are accurate.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));
      if(confirmed!=true||!mounted||_exporting)return;
    }
    _timer?.cancel();setState(()=>_exporting=true);
    try{
      if(!widget.employeeSigned&&!widget.contract){
        final auth=await chooseDocumentAuthorization(context,title:'Authorize '+widget.title);
        if(auth==null||!mounted)return;
        if(!auth.isEmpty&&!AuthorizationStorage.canApply)throw StateError('Owner authorization is no longer available.');
        _authorization=auth;
      }
      if(widget.experience){
        final uid=FirebaseAuth.instance.currentUser?.uid;
        if(uid==null)throw StateError('Sign in to issue a certificate.');
        final db=FirebaseFirestore.instance;
        final ref=db.collection('document_counters').doc('experience_certificate');
        final n=await db.runTransaction<int>((tx)async{
          final old=await tx.get(ref);
          final last=(old.data()?['lastNumber'] as int?)??0;
          if(FirebaseAuth.instance.currentUser?.uid!=uid)throw StateError('Account changed.');
          final next=last+1;
          tx.set(ref,{'lastNumber':next,'updatedBy':uid,'updatedAt':FieldValue.serverTimestamp()});
          return next;
        });
        if(FirebaseAuth.instance.currentUser?.uid!=uid||!mounted)throw StateError('Account changed or editor closed.');
        _issuedReference='EXP-'+n.toString().padLeft(4,'0');
      }
      await widget.beforeGenerate?.call();
      if(!mounted)return;
      final bytes=await _LetterPdf.build(_snapshot());
      if(!_authorization.isEmpty&&!AuthorizationStorage.canApply)throw StateError('Owner authorization is no longer available.');
      if(mounted)Navigator.pop(context,bytes);
    }catch(e){if(mounted)setState((){_issuedReference=null;_error='Could not generate letter: '+e.toString();});}
    finally{if(mounted){setState((){_exporting=false;_authorization=const AppliedAuthorization();});}}
  }
  Widget _editor()=>ListView(padding:const EdgeInsets.all(12),children:[
    DropdownButtonFormField<bool>(initialValue:_rtl,decoration:const InputDecoration(labelText:'Letter language'),
      items:const [DropdownMenuItem(value:false,child:Text('English')),DropdownMenuItem(value:true,child:Text('اردو (RTL)'))],
      onChanged:(v){if(v==null)return;setState((){_rtl=v;_alignment=v?TextAlign.right:TextAlign.left;});_changed();}),
    const SizedBox(height:8),
    if(!widget.contract)TextField(controller:_date,onChanged:(_)=>_changed(),decoration:const InputDecoration(labelText:'Issue date')),
    if(widget.contract)const Text('The approved English / Urdu policy is included automatically on separate pages. Language selection controls the additional agreed conditions only.'),
    for(final e in _fields.entries)Padding(padding:const EdgeInsets.only(top:6),child:TextField(controller:e.value,
      readOnly:widget.branding!=null&&const ['Employee name','Employee number','Designation'].contains(e.key),
      textDirection:_rtl?TextDirection.rtl:TextDirection.ltr,onChanged:(_)=>_changed(),decoration:InputDecoration(labelText:_rtl?(_urduFields[e.key]??contractIdentityFields[e.key]??contractPayFields[e.key]??contractExtraFields[e.key]??e.key):e.key,isDense:true))),
    if(widget.finance!=null)const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('Write an optional covering message. Recorded amounts, statement rows and accounting notes are included automatically and cannot be changed here.')),
    if(widget.experience)...[
      const SizedBox(height:8),
      DropdownButtonFormField<String>(initialValue:_performance,decoration:const InputDecoration(labelText:'Optional performance template'),
        items:[for(final v in ['Service only','Satisfactory','Good','Very good','Excellent'])DropdownMenuItem(value:v,child:Text(v))],
        onChanged:(v){if(v!=null)setState(()=>_performance=v);}),
      OutlinedButton(onPressed:_template,child:const Text('Insert verified experience template')),
    ],
    const SizedBox(height:12),
    Wrap(spacing:4,children:[
      IconButton(tooltip:'Bold',onPressed:()=>_format('**'),icon:const Icon(Icons.format_bold)),
      IconButton(tooltip:'Italic',onPressed:()=>_format('*'),icon:const Icon(Icons.format_italic)),
      IconButton(tooltip:'Underline',onPressed:()=>_format('__'),icon:const Icon(Icons.format_underlined)),
      IconButton(tooltip:'Bullet list',onPressed:()=>_list('bullet'),icon:const Icon(Icons.format_list_bulleted)),
      IconButton(tooltip:'Numbered list',onPressed:()=>_list('number'),icon:const Icon(Icons.format_list_numbered)),
      TextButton(onPressed:()=>_list('roman'),child:const Text('I. II. III.')),
      for(final a in [TextAlign.left,TextAlign.center,TextAlign.right,TextAlign.justify])IconButton(
        tooltip:a.name,onPressed:(){setState(()=>_alignment=a);_changed();},
        icon:Icon(switch(a){TextAlign.left=>Icons.format_align_left,TextAlign.center=>Icons.format_align_center,TextAlign.right=>Icons.format_align_right,_=>Icons.format_align_justify})),
    ]),
    Row(children:[
      Expanded(child:DropdownButtonFormField<String>(initialValue:_family,decoration:const InputDecoration(labelText:'Font'),
        items:const [DropdownMenuItem(value:'sans-serif',child:Text('Sans serif')),DropdownMenuItem(value:'serif',child:Text('Serif')),DropdownMenuItem(value:'monospace',child:Text('Monospace'))],
        onChanged:_rtl?null:(v){if(v!=null){setState(()=>_family=v);_changed();}})),
      const SizedBox(width:8),
      Expanded(child:DropdownButtonFormField<double>(initialValue:_size,decoration:const InputDecoration(labelText:'Font size'),
        items:[for(final v in [10.0,11.0,12.0,14.0,16.0,18.0])DropdownMenuItem(value:v,child:Text(v.toStringAsFixed(0)))],
        onChanged:(v){if(v!=null){setState(()=>_size=v);_changed();}})),
    ]),
    const SizedBox(height:8),
    const Text('Select text and use the formatting toolbar. Formatting markers are visible here; the PDF preview displays formatted text.'),
    TextField(controller:_body,focusNode:_focus,minLines:10,maxLines:24,maxLength:16000,
      textDirection:_rtl?TextDirection.rtl:TextDirection.ltr,textAlign:_alignment,
      style:TextStyle(fontFamily:_rtl?'PaperNastaliq':_family,fontSize:_size+2,height:_rtl?1.9:1.5),
      onChanged:(_)=>_changed(),decoration:InputDecoration(hintText:widget.contract?'Additional agreed duties or conditions (optional)':'Write your letter here…',border:OutlineInputBorder(),alignLabelWithHint:true)),
  ]);
  Widget _previewPane()=>Column(children:[
    if(_rendering||_dirty)const LinearProgressIndicator(),
    Row(mainAxisAlignment:MainAxisAlignment.center,children:[
      IconButton(onPressed:_rendering||_page<=1?null:(){_page--;_changed(resetPage:false);},icon:const Icon(Icons.chevron_left)),
      Text('A4 preview · '+_page.toString()+' / '+(_frame?.count??1).toString()),
      IconButton(onPressed:_rendering||_page>=(_frame?.count??1)?null:(){_page++;_changed(resetPage:false);},icon:const Icon(Icons.chevron_right)),
    ]),
    Expanded(child:ColoredBox(color:Colors.grey.shade300,child:Center(child:_frame==null?const Text('Preview will appear here'):InteractiveViewer(child:Image.memory(_frame!.png,fit:BoxFit.contain))))),
  ]);
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(widget.title),actions:[TextButton(onPressed:_exporting||_rendering?null:_finish,child:Text(widget.experience?'Issue certificate':'Generate PDF'))]),
    body:SafeArea(child:Column(children:[
      if(_error!=null)Padding(padding:const EdgeInsets.all(8),child:Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      if(_exporting)const LinearProgressIndicator(),
      Expanded(child:AbsorbPointer(absorbing:_exporting,child:LayoutBuilder(builder:(context,c)=>c.maxWidth>=850?
        Row(children:[Expanded(child:_editor()),const VerticalDivider(width:1),Expanded(child:_previewPane())]):
        Column(children:[Expanded(flex:3,child:_editor()),const Divider(height:1),Expanded(flex:2,child:_previewPane())])))),
    ])),
  );
}
