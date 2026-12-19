import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'document_studio_model.dart';

/// The editor and PDF share this painter, so positioning and contextual
/// Urdu/Arabic shaping are identical. PDF pages are high-resolution images.
class StudioRenderer{
  static Future<ui.Image> decode(String data)async{
    final bytes=studioImageBytes(StudioElement.make('image',image:data));
    final codec=await ui.instantiateImageCodec(bytes);
    try{return (await codec.getNextFrame()).image;}finally{codec.dispose();}
  }
  static Rect bounds(StudioElement e)=>Rect.fromLTWH(e.x,e.y,e.width,e.height);
  static List<Offset> handles(Rect r)=>[r.topLeft,r.topCenter,r.topRight,r.centerRight,r.bottomRight,r.bottomCenter,r.bottomLeft,r.centerLeft];
  static List<({bool columns,int index,Offset point})> tableDividerHandles(StudioElement e){
    final r=bounds(e),xs=studioTableOffsets(e,true),ys=studioTableOffsets(e,false);
    return [
      for(var i=1;i<xs.length-1;i++)(columns:true,index:i,point:Offset(r.left+xs[i],r.top)),
      for(var i=1;i<ys.length-1;i++)(columns:false,index:i,point:Offset(r.left,r.top+ys[i])),
    ];
  }
  static TextStyle fontStyle(String family,TextStyle style){
    if(!studioGoogleFonts.contains(family))return style.copyWith(fontFamily:family);
    return GoogleFonts.getFont(family,textStyle:style);
  }
  static Future<void> prepareFonts(Iterable<StudioElement> elements)async{
    final families=elements.where((e)=>e.kind=='text'||e.kind=='table').map((e)=>e.data['font'] as String).where(studioGoogleFonts.contains).toSet();
    if(families.isEmpty)return;
    for(final family in families){
      for(final weight in [FontWeight.normal,FontWeight.bold]){
        for(final italic in [FontStyle.normal,FontStyle.italic]){
          fontStyle(family,TextStyle(fontWeight:weight,fontStyle:italic));
        }
      }
    }
    await GoogleFonts.pendingFonts();
  }
  static TextSpan _spans(String text,TextStyle base,String family){
    // Selection toolbar inserts these markers; unmarked text retains block style.
    final re=RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*|__(.+?)__');
    final spans=<TextSpan>[];
    var last=0;
    for(final m in re.allMatches(text)){
      if(m.start>last)spans.add(TextSpan(text:text.substring(last,m.start)));
      spans.add(TextSpan(text:m.group(1)??m.group(2)??m.group(3),
        style:fontStyle(family,base.copyWith(fontWeight:m.group(1)!=null?FontWeight.bold:base.fontWeight,
          fontStyle:m.group(2)!=null?FontStyle.italic:base.fontStyle,
          decoration:m.group(3)!=null?TextDecoration.underline:base.decoration))));
      last=m.end;
    }
    if(last<text.length)spans.add(TextSpan(text:text.substring(last)));
    return TextSpan(style:fontStyle(family,base),children:spans);
  }
  static void _text(Canvas canvas,StudioElement e,Rect r,String text,{double? size}){
    if(r.width<=2||r.height<=2)return;
    final d=e.data;
    final color=Color(d['color'] as int).withValues(alpha:((Color(d['color'] as int).a)*(d['opacity'] as num)).toDouble());
    final style=TextStyle(color:color,fontFamily:d['font'] as String,fontSize:size??(d['size'] as num).toDouble(),
      fontWeight:d['bold']==true?FontWeight.bold:FontWeight.normal,
      fontStyle:d['italic']==true?FontStyle.italic:FontStyle.normal,
      decoration:d['underline']==true?TextDecoration.underline:TextDecoration.none,height:d['rtl']==true?1.8:1.25);
    final painter=TextPainter(text:_spans(text,style,d['font'] as String),textDirection:d['rtl']==true?TextDirection.rtl:TextDirection.ltr,
      textAlign:switch(d['align']){'center'=>TextAlign.center,'right'=>TextAlign.right,'justify'=>TextAlign.justify,_=>TextAlign.left})
      ..layout(minWidth:r.width,maxWidth:r.width);
    canvas.save();canvas.clipRect(r);painter.paint(canvas,r.topLeft);canvas.restore();painter.dispose();
  }
  static void draw(Canvas canvas,StudioDocument doc,StudioPage page,Map<String,ui.Image> images,{bool guides=false,int selected=-1,double editorScale=1,bool moveMode=false,bool tableSizing=false}){
    final area=Rect.fromLTWH(0,0,doc.width,doc.height);
    canvas.save();canvas.clipRect(area);canvas.drawRect(area,Paint()..color=Color(page.background));
    if(guides){
      final p=Paint()..color=const Color(0xff9ca3af)..style=PaintingStyle.stroke..strokeWidth=.5;
      canvas.drawRect(area.deflate(28),p);
      if(page.columns)canvas.drawLine(Offset(doc.width/2,28),Offset(doc.width/2,doc.height-28),p);
    }
    for(final e in page.elements){
      final r=bounds(e),d=e.data,opacity=(d['opacity'] as num).toDouble();
      Color tint(int argb){final c=Color(argb);return c.withValues(alpha:c.a*opacity);}
      final fill=Paint()..color=tint(d['fill'] as int);
      final stroke=Paint()..color=tint(d['color'] as int)..strokeWidth=(d['stroke'] as num).toDouble()..style=PaintingStyle.stroke;
      switch(e.kind){
        case 'text':
          canvas.drawRect(r,fill);
          final lines=e.text.split('\n');
          final formatted=List.generate(lines.length,(i)=>lines[i].isEmpty?'':studioBullet(d['bullet'] as String,i)+lines[i]).join('\n');
          _text(canvas,e,r.deflate(3),formatted);
          break;
        case 'rectangle':canvas.drawRect(r,fill);canvas.drawRect(r,stroke);break;
        case 'ellipse':canvas.drawOval(r,fill);canvas.drawOval(r,stroke);break;
        case 'line':canvas.drawLine(r.centerLeft,r.centerRight,stroke);break;
        case 'image':
          final image=images[e.image];
          if(image!=null){
            final ratio=image.width/image.height;
            final iw=(r.width/r.height>ratio?r.height*ratio:r.width),ih=iw/ratio;
            final dest=Rect.fromCenter(center:r.center,width:iw,height:ih);
            canvas.drawImageRect(image,Rect.fromLTWH(0,0,image.width.toDouble(),image.height.toDouble()),dest,
              Paint()..color=Color.fromRGBO(255,255,255,opacity)..filterQuality=FilterQuality.high);
          }else if(guides){canvas.drawRect(r,stroke);}
          break;
        case 'table':
          final grid=studioTable(e),styles=studioCellStyles(e);
          stroke.color=tint((d['borderColor']??d['color']) as int);
          final xs=studioTableOffsets(e,true),ys=studioTableOffsets(e,false);
          for(var row=0;row<grid.length;row++){
            for(var col=0;col<grid[row].length;col++){
              final cell=Rect.fromLTRB(r.left+xs[col],r.top+ys[row],r.left+xs[col+1],r.top+ys[row+1]);
              final style=styles[studioCellLabel(row,col)]??const <String,int>{};
              canvas.drawRect(cell,Paint()..color=tint(style['fill']??d['fill'] as int));
              canvas.drawRect(cell,stroke);
              _text(canvas,e.copy(style),cell.deflate(3),grid[row][col]);
            }
          }
          break;
      }
    }
    canvas.restore();
    if(guides&&selected>=0&&selected<page.elements.length){
      final e=page.elements[selected],r=bounds(e);
      final color=tableSizing?const Color(0xff7c3aed):moveMode?const Color(0xff0f766e):const Color(0xff2563eb);
      final p=Paint()..color=color..strokeWidth=1.5/editorScale..style=PaintingStyle.stroke;
      canvas.drawRect(r,p);
      if(tableSizing&&e.kind=='table'){
        final guide=Paint()..color=color.withValues(alpha:.6)..strokeWidth=1.2/editorScale;
        final arrow=Paint()..color=color..strokeWidth=1.4/editorScale..style=PaintingStyle.stroke..strokeCap=StrokeCap.round;
        final d=4/editorScale;
        for(final handle in tableDividerHandles(e)){
          final point=handle.point;
          canvas.drawLine(point,handle.columns?Offset(point.dx,r.bottom):Offset(r.right,point.dy),guide);
          final box=Rect.fromCenter(center:point,width:18/editorScale,height:18/editorScale);
          final pill=RRect.fromRectAndRadius(box,Radius.circular(4/editorScale));
          canvas.drawRRect(pill,Paint()..color=Colors.white);
          canvas.drawRRect(pill,p);
          canvas.save();canvas.translate(point.dx,point.dy);
          if(!handle.columns)canvas.rotate(1.5707963267948966);
          canvas.drawLine(Offset(-d,0),Offset(d,0),arrow);
          canvas.drawLine(Offset(-d,0),Offset(-d/2,-d/2),arrow);
          canvas.drawLine(Offset(-d,0),Offset(-d/2,d/2),arrow);
          canvas.drawLine(Offset(d,0),Offset(d/2,-d/2),arrow);
          canvas.drawLine(Offset(d,0),Offset(d/2,d/2),arrow);
          canvas.restore();
        }
      }else if(!(e.kind=='table'&&moveMode)){
        for(final point in handles(r)){
          final handle=Rect.fromCenter(center:point,width:10/editorScale,height:10/editorScale);
          canvas.drawRect(handle,Paint()..color=Colors.white);
          canvas.drawRect(handle,p);
        }
      }
    }
  }
  static Future<Uint8List> pdf(StudioDocument doc,Map<String,ui.Image> images,String title)async{
    await prepareFonts(doc.pages.expand((p)=>p.elements));
    final output=pw.Document(title:title);
    for(final page in doc.pages){
      const scale=3.0;
      final recorder=ui.PictureRecorder(),canvas=Canvas(recorder)..scale(scale);
      draw(canvas,doc,page,images);
      final picture=recorder.endRecording();
      ui.Image? image;
      try{
        image=await picture.toImage((doc.width*scale).ceil(),(doc.height*scale).ceil());
        final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
        if(bytes==null)throw StateError('Page could not be rendered.');
        final memory=pw.MemoryImage(bytes.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes));
        output.addPage(pw.Page(pageFormat:PdfPageFormat(doc.width,doc.height),margin:pw.EdgeInsets.zero,
          build:(_)=>pw.Image(memory,width:doc.width,height:doc.height,fit:pw.BoxFit.fill)));
      }finally{image?.dispose();picture.dispose();}
    }
    return output.save();
  }
}
class StudioCanvasPainter extends CustomPainter{
  StudioCanvasPainter(this.doc,this.page,this.images,this.selected,{this.moveMode=false,this.tableSizing=false});
  final bool moveMode,tableSizing;
  final StudioDocument doc;final StudioPage page;final Map<String,ui.Image> images;final int selected;
  @override void paint(Canvas canvas,Size size){canvas.save();canvas.scale(size.width/doc.width,size.height/doc.height);
    StudioRenderer.draw(canvas,doc,page,images,guides:true,selected:selected,editorScale:size.width/doc.width,moveMode:moveMode,tableSizing:tableSizing);canvas.restore();}
  @override bool shouldRepaint(covariant StudioCanvasPainter oldDelegate)=>true;
}
