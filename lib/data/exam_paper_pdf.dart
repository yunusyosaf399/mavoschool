import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'exam_paper.dart';
import 'paper_math.dart';
import 'school_print_identity.dart';
import 'school_print_assets.dart';

/// Nastaliq requires OpenType shaping and contextual positioning. Flutter's
/// paragraph engine handles that offline; only Urdu paragraphs are rendered
/// into high-resolution image blocks. Equations remain vector PDF widgets.
class _UrduParagraph {
  const _UrduParagraph(this.image,this.width,this.height);
  final pw.MemoryImage image;
  final double width,height;
  pw.Widget widget()=>pw.Align(alignment:pw.Alignment.centerRight,
    child:pw.Image(image,width:width,height:height));
}
class ExamPaperPdf {
  static Future<void>? _fontLoad;
  static Future<ByteData> _asset(String name)=>SchoolPrintAssets.load(name);
  static Future<void> _ensureUrdu()async{
    final pending=_fontLoad??=_loadUrdu();
    try{await pending;}catch(_){if(identical(_fontLoad,pending))_fontLoad=null;rethrow;}
  }
  static Future<void> _loadUrdu()async{
    final loader=FontLoader('PaperNastaliqPdf');
    loader.addFont(_asset('assets/fonts/NotoNastaliqUrdu-Regular.ttf'));
    loader.addFont(_asset('assets/fonts/NotoNastaliqUrdu-Bold.ttf'));
    await loader.load();
  }
  static Future<_UrduParagraph> _urdu(List<PaperInstructionSpan> spans,{double width=515,double size=14})async{
    await _ensureUrdu();
    final b=ui.ParagraphBuilder(ui.ParagraphStyle(textDirection:ui.TextDirection.rtl,
      textAlign:ui.TextAlign.right,fontFamily:'PaperNastaliqPdf',fontSize:size,height:2,locale:const ui.Locale('ur','PK')));
    for(final span in spans){
      b.pushStyle(ui.TextStyle(fontFamily:'PaperNastaliqPdf',fontSize:size,locale:const ui.Locale('ur','PK'),color:const ui.Color(0xff111111),
        fontWeight:span.bold?ui.FontWeight.w700:ui.FontWeight.w400));
      b.addText(span.text);b.pop();
    }
    final paragraph=b.build()..layout(ui.ParagraphConstraints(width:width));
    final height=paragraph.height+12;
    if(height>620)throw const FormatException('An Urdu paragraph is too long for one page. Split it into shorter questions.');
    const scale=3.5;
    final recorder=ui.PictureRecorder();
    final canvas=ui.Canvas(recorder)..scale(scale);
    canvas.drawColor(const ui.Color(0xffffffff),ui.BlendMode.src);
    canvas.drawParagraph(paragraph,const ui.Offset(0,3));
    final picture=recorder.endRecording();
    ui.Image? image;
    try{
      image=await picture.toImage((width*scale).ceil(),(height*scale).ceil());
      final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
      if(bytes==null)throw StateError('Urdu font rendering failed.');
      return _UrduParagraph(pw.MemoryImage(bytes.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes)),width,height);
    }finally{image?.dispose();picture.dispose();}
  }
  static Future<Uint8List> build(PaperDraft draft,{bool answerKey=false,double fontSize=11,RegisteredPrintIdentity? branding,Uint8List? registeredLogo})async{
    if(!fontSize.isFinite||fontSize<8||fontSize>20)throw const FormatException('Choose a font size from 8 to 20 pt.');
    if(draft.questions.isEmpty)throw const FormatException('Add at least one question.');
    if(draft.title.trim().isEmpty||draft.className.trim().isEmpty||draft.subject.trim().isEmpty){
      throw const FormatException('Enter examination title, class and subject.');
    }
    final assets=await Future.wait([_asset('assets/fonts/NotoSans-Regular.ttf'),_asset('assets/fonts/NotoSans-Bold.ttf'),_asset('assets/fonts/NotoSansMath-Regular.ttf'),_asset('assets/icon/app_icon.png')]);
    final regular=pw.Font.ttf(assets[0]),bold=pw.Font.ttf(assets[1]),math=pw.Font.ttf(assets[2]),icon=assets[3];
    final logo=branding==null?pw.MemoryImage(icon.buffer.asUint8List(icon.offsetInBytes,icon.lengthInBytes)):registeredLogo==null?null:pw.MemoryImage(registeredLogo);
    final doc=pw.Document(theme:pw.ThemeData.withFont(base:regular,bold:bold,fontFallback:[math]));
    final urdu=draft.language=='Urdu';
    String label(String english,String translated)=>urdu?translated:english;
    const width=515.0;
    pw.Widget plain(String text,{double size=11,bool strong=false})=>pw.Text(text,
      textDirection:pw.TextDirection.ltr,
      style:pw.TextStyle(fontSize:size,fontWeight:strong?pw.FontWeight.bold:pw.FontWeight.normal));
    Future<pw.Widget> line(String text,{double? size,bool strong=false,double maxWidth=width})async{
      final actual=size??fontSize;
      if(paperRtl(text)){
        return (await _urdu([PaperInstructionSpan(text,strong)],width:maxWidth,size:actual+2)).widget();
      }
      return plain(text,size:actual,strong:strong);
    }
    pw.Widget node(PaperMathNode n,double size){
      pw.Widget child(int i,[double scale=1])=>node(n.children[i],size*scale);
      pw.Widget glyph(String text,double scale)=>pw.Text(text,style:pw.TextStyle(font:math,fontSize:size*scale));
      pw.Widget enclosure(pw.Widget inner,(String,String) pair,double scale)=>pw.Row(mainAxisSize:pw.MainAxisSize.min,children:[
        if(pair.$1.isNotEmpty)glyph(pair.$1,scale),inner,if(pair.$2.isNotEmpty)glyph(pair.$2,scale),
      ]);
      switch(n.kind){
        case 'row':return pw.Row(mainAxisSize:pw.MainAxisSize.min,children:[for(final c in n.children)node(c,size)]);
        case 'frac':return pw.Padding(padding:const pw.EdgeInsets.symmetric(horizontal:2),child:pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[
          pw.Container(width:n.width*size,alignment:pw.Alignment.center,padding:const pw.EdgeInsets.symmetric(vertical:1),
            decoration:const pw.BoxDecoration(border:pw.Border(bottom:pw.BorderSide())),child:child(0,.85)),
          pw.Container(width:n.width*size,alignment:pw.Alignment.center,padding:const pw.EdgeInsets.only(top:2),child:child(1,.85)),
        ]));
        case 'sqrt':return pw.Row(mainAxisSize:pw.MainAxisSize.min,crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          glyph('√',1.3),pw.Container(decoration:const pw.BoxDecoration(border:pw.Border(top:pw.BorderSide())),child:child(0)),
        ]);
        case 'indexedroot':return pw.Row(mainAxisSize:pw.MainAxisSize.min,crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
          child(0,.55),glyph('√',1.3),pw.Container(decoration:const pw.BoxDecoration(border:pw.Border(top:pw.BorderSide())),child:child(1)),
        ]);
        case 'sup':case 'sub':return pw.Row(mainAxisSize:pw.MainAxisSize.min,
          crossAxisAlignment:n.kind=='sup'?pw.CrossAxisAlignment.start:pw.CrossAxisAlignment.end,children:[
            child(0),pw.Padding(padding:pw.EdgeInsets.only(top:n.kind=='sub'?size*.65:0,bottom:n.kind=='sup'?size*.65:0),child:child(1,.7)),
          ]);
        case 'scripts':return pw.Row(mainAxisSize:pw.MainAxisSize.min,children:[child(0),pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[child(1,.65),child(2,.65)])]);
        case 'limits':return pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[child(2,.65),child(0,1.5),child(1,.65)]);
        case 'under':return pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[child(0),child(1,.65)]);
        case 'binom':return enclosure(pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[child(0,.85),child(1,.85)]),('(',')'),2.2);
        case 'bracket':return enclosure(child(0),paperBrackets[n.text]??('(',')'),1.4);
        case 'accent':return pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[glyph(paperAccents[n.text]??'¯',.8),child(0)]);
        case 'matrix':
          final cols=n.children.first.children.length;
          final widths=[for(var i=0;i<cols;i++)
            n.children.map((r)=>r.children[i].width).reduce((a,b)=>a>b?a:b)*size*.9+10];
          final matrix=pw.Column(mainAxisSize:pw.MainAxisSize.min,children:[
            for(final row in n.children)pw.Row(mainAxisSize:pw.MainAxisSize.min,children:[
              for(var i=0;i<cols;i++)pw.Container(width:widths[i],padding:const pw.EdgeInsets.symmetric(vertical:2),
                alignment:pw.Alignment.center,child:node(row.children[i],size*.9)),
            ]),
          ]);
          return enclosure(matrix,paperBrackets[n.text]??('',''),n.children.length*1.25);
        default:return glyph(n.text,1);
      }
    }
    Future<List<pw.Widget>> formatted(String text,{bool strong=false,double maxWidth=width})async{
      final out=<pw.Widget>[];
      for(final part in paperMathParts(text)){
        if(part.math!=null){
          final size=(fontSize+1).clamp(1.0,maxWidth/(part.math!.width+5)).toDouble();
          out.add(pw.Align(alignment:urdu?pw.Alignment.centerRight:pw.Alignment.centerLeft,
            child:pw.Padding(padding:const pw.EdgeInsets.symmetric(vertical:3),child:node(part.math!,size))));
        }else if(part.text.trim().isNotEmpty){
          for(final paragraph in part.text.trim().split('\n').where((s)=>s.trim().isNotEmpty)){
            out.add(await line(paragraph,strong:strong,maxWidth:maxWidth));
          }
        }
      }
      return out;
    }
    Future<pw.Widget> instruction(PaperInstructionLine item)async{
      final spans=[if(item.bullet)const PaperInstructionSpan('•  ',false),...item.spans];
      if(urdu||paperRtl(spans.map((s)=>s.text).join())){
        return (await _urdu(spans,width:width,size:fontSize+2)).widget();
      }
      return pw.RichText(text:pw.TextSpan(style:pw.TextStyle(fontSize:fontSize),children:[
        for(final s in spans)pw.TextSpan(text:s.text,style:pw.TextStyle(fontWeight:s.bold?pw.FontWeight.bold:pw.FontWeight.normal)),
      ]));
    }
    final title=draft.title+(answerKey?' — Answer key':'');
    final titleImage=paperRtl(title)?await _urdu([PaperInstructionSpan(title,true)],width:450,size:15):null;
    final content=<pw.Widget>[
      await line(label('Class: ','جماعت: ')+draft.className+'    '+label('Subject: ','مضمون: ')+draft.subject,strong:true),
      await line(label('Total marks: ','کل نمبر: ')+draft.totalMarks.toString()+(draft.duration.trim().isEmpty?'':'    '+label('Time: ','وقت: ')+draft.duration)),
      if(draft.date.trim().isNotEmpty)await line(label('Date: ','تاریخ: ')+draft.date),
      if(!answerKey)await line(label('Name: _________________________    Roll No: ______________','نام: ____________________    رول نمبر: ____________')),
      if(!answerKey)for(final item in paperInstructionLines(draft.instructions))await instruction(item),
      pw.SizedBox(height:9),pw.Divider(),
    ];
    const translatedTypes={'MCQ':'کثیر الانتخابی سوالات','Fill in the blanks':'خالی جگہ پُر کریں','True / false':'درست یا غلط',
      'Short question':'مختصر سوالات','Long question':'تفصیلی سوالات','Matching':'ملائیں','Mathematics':'ریاضی',
      'Numerical':'عددی سوالات','Comprehension':'تفہیم','Translation':'ترجمہ','Diagram-based':'خاکہ','Custom':'سوالات'};
    for(var i=0;i<draft.questions.length;i++){
      final q=draft.questions[i];
      if(i==0||draft.questions[i-1].type!=q.type){
        content.add(pw.Padding(padding:const pw.EdgeInsets.only(top:8,bottom:5),
          child:await line(urdu?(translatedTypes[q.type]??q.type):q.type,strong:true)));
      }
      final qLabel=label('Q','سوال نمبر ')+(i+1).toString()+'.';
      final marks='['+q.marks.toString()+label(' marks',' نمبر')+']';
      const marksWidth=85.0, gap=8.0;
      const questionWidth=width-marksWidth-gap;
      final parts=paperMathParts(q.text);
      final firstText=parts.isNotEmpty&&parts.first.math==null&&parts.first.text.trim().isNotEmpty;
      final stem=<pw.Widget>[];
      if(firstText){
        // Put the question number and first sentence in the same paragraph.
        // Remaining mathematical structures stay normal-weight vector widgets.
        final raw=parts.first.text.trim();
        final paragraphs=raw.split('\n');
        stem.add(await line(qLabel+'  '+paragraphs.first,strong:true,maxWidth:questionWidth));
        for(final paragraph in paragraphs.skip(1)){
          if(paragraph.trim().isNotEmpty)stem.add(await line(paragraph,strong:true,maxWidth:questionWidth));
        }
        for(final part in parts.skip(1)){
          if(part.math!=null){
            final size=(fontSize+1).clamp(1.0,questionWidth/(part.math!.width+5)).toDouble();
            stem.add(pw.Align(alignment:urdu?pw.Alignment.centerRight:pw.Alignment.centerLeft,
              child:pw.Padding(padding:const pw.EdgeInsets.symmetric(vertical:3),child:node(part.math!,size))));
          }else if(part.text.trim().isNotEmpty){
            stem.add(await line(part.text.trim(),strong:true,maxWidth:questionWidth));
          }
        }
      }else if(parts.isNotEmpty&&parts.first.math!=null){
        final eq=parts.first.math!;
        final size=(fontSize+1).clamp(1.0,(questionWidth-80)/(eq.width+5)).toDouble();
        final number=await line(qLabel,strong:true,maxWidth:80);
        final expression=node(eq,size);
        stem.add(pw.Row(mainAxisSize:pw.MainAxisSize.min,children:urdu?[expression,pw.SizedBox(width:6),number]:[number,pw.SizedBox(width:6),expression]));
        for(final part in parts.skip(1)){
          if(part.math!=null){
            final size=(fontSize+1).clamp(1.0,questionWidth/(part.math!.width+5)).toDouble();
            stem.add(pw.Align(alignment:urdu?pw.Alignment.centerRight:pw.Alignment.centerLeft,child:node(part.math!,size)));
          }else if(part.text.trim().isNotEmpty){
            stem.add(await line(part.text.trim(),strong:true,maxWidth:questionWidth));
          }
        }
      }else{
        stem.add(await line(qLabel+'  '+q.text,strong:true,maxWidth:questionWidth));
      }
      final marksWidget=await line(marks,size:fontSize,strong:true,maxWidth:marksWidth);
      final stemWidget=pw.Expanded(child:pw.Column(crossAxisAlignment:urdu?pw.CrossAxisAlignment.end:pw.CrossAxisAlignment.start,children:stem));
      content.add(pw.Row(crossAxisAlignment:pw.CrossAxisAlignment.start,children:urdu
        ?[pw.SizedBox(width:marksWidth,child:marksWidget),pw.SizedBox(width:gap),stemWidget]
        :[stemWidget,pw.SizedBox(width:gap),pw.SizedBox(width:marksWidth,child:pw.Align(alignment:pw.Alignment.centerRight,child:marksWidget))]));
      if(!answerKey){
        // The question is bold; choices and response prompts are regular.
        for(var j=0;j<q.options.length;j++){
          final optionLabel=urdu?const ['الف','ب','ج','د','ہ','و','ز','ح'][j]:String.fromCharCode(65+j);
          content.addAll(await formatted(optionLabel+') '+q.options[j]));
        }
        if(q.type=='True / false'&&q.options.isEmpty){
          content.add(await line(label('True / False: __________','درست / غلط: __________')));
        }
      }else{
        content.addAll(await formatted(q.answer.isEmpty?'Answer not supplied.':q.answer));
      }
      content.add(pw.SizedBox(height:10));
    }
    doc.addPage(pw.MultiPage(pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(36),maxPages:100,
      header:(_)=>pw.Column(children:[
        pw.Row(children:[if(logo!=null)...[pw.Image(logo,width:44,height:44,fit:pw.BoxFit.contain),pw.SizedBox(width:12)],pw.Expanded(child:pw.Column(
          crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
            plain(branding?.name??SchoolPrintIdentity.name,size:17,strong:true),plain(branding==null?SchoolPrintIdentity.address+' | '+SchoolPrintIdentity.phones:[branding.address,branding.phones].where((s)=>s.isNotEmpty).join(' | '),size:8),
            plain(branding?.email??SchoolPrintIdentity.email,size:8),if(titleImage!=null)titleImage.widget()else plain(title,size:13,strong:true),
          ]))]),pw.Divider(),pw.SizedBox(height:5),
      ]),
      footer:(c)=>pw.Align(alignment:pw.Alignment.centerRight,child:plain('Page '+c.pageNumber.toString()+' of '+c.pagesCount.toString(),size:8)),
      build:(_)=>content));
    return doc.save();
  }
}
