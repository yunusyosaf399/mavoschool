import 'package:flutter/material.dart';
import '../data/paper_math.dart';
import '../data/exam_paper.dart';

class PaperFormattedText extends StatelessWidget {
  const PaperFormattedText(this.text,{super.key,this.urdu=false});
  final String text;
  final bool urdu;
  @override
  Widget build(BuildContext context){
    try{
      final parts=paperMathParts(text),size=DefaultTextStyle.of(context).style.fontSize??16;
      final color=Theme.of(context).colorScheme.onSurface;
      return Column(crossAxisAlignment:urdu||paperRtl(text)?CrossAxisAlignment.end:CrossAxisAlignment.start,children:[
        for(final part in parts)
          if(part.math!=null)Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Directionality(
            textDirection:TextDirection.ltr,child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:_node(part.math!,size,color))))
          else if(part.text.trim().isNotEmpty)Text(part.text.trim(),textDirection:urdu||paperRtl(part.text)?TextDirection.rtl:TextDirection.ltr,textAlign:urdu||paperRtl(part.text)?TextAlign.right:TextAlign.left,style:urdu||paperRtl(part.text)?const TextStyle(fontFamily:'PaperNastaliq',height:2,locale:Locale('ur','PK')):null),
      ]);
    }on FormatException catch(e){
      return Text(e.message.toString(),style:TextStyle(color:Theme.of(context).colorScheme.error));
    }
  }
  Widget _node(PaperMathNode n,double size,Color color){
    Widget child(int i,[double scale=1])=>_node(n.children[i],size*scale,color);
    Widget glyph(String value,double scale)=>Text(value,style:TextStyle(fontFamily:'PaperMath',fontSize:size*scale,color:color));
    Widget enclosure(Widget inner,(String,String) pair,double scale)=>Row(mainAxisSize:MainAxisSize.min,children:[
      if(pair.$1.isNotEmpty)glyph(pair.$1,scale),inner,if(pair.$2.isNotEmpty)glyph(pair.$2,scale),
    ]);
    switch(n.kind){
      case 'matrix':
        final table=Table(defaultColumnWidth:const IntrinsicColumnWidth(),defaultVerticalAlignment:TableCellVerticalAlignment.middle,children:[
          for(final row in n.children)TableRow(children:[
            for(final cell in row.children)Padding(padding:const EdgeInsets.symmetric(horizontal:6,vertical:3),
              child:Center(child:_node(cell,size*.9,color))),
          ]),
        ]);
        return enclosure(table,paperBrackets[n.text]??('',''),n.children.length*1.25);
      case 'limits':return Column(mainAxisSize:MainAxisSize.min,children:[child(2,.65),child(0,1.5),child(1,.65)]);
      case 'under':return Column(mainAxisSize:MainAxisSize.min,children:[child(0),child(1,.65)]);
      case 'scripts':return Row(mainAxisSize:MainAxisSize.min,children:[child(0),Column(mainAxisSize:MainAxisSize.min,children:[child(1,.65),child(2,.65)])]);
      case 'binom':return enclosure(Column(mainAxisSize:MainAxisSize.min,children:[child(0,.85),child(1,.85)]),('(',')'),2.2);
      case 'bracket':return enclosure(child(0),paperBrackets[n.text]??('(',')'),1.4);
      case 'accent':return Column(mainAxisSize:MainAxisSize.min,children:[glyph(paperAccents[n.text]??'¯',.8),child(0)]);
      case 'indexedroot':return Row(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        child(0,.55),glyph('√',1.3),Container(decoration:BoxDecoration(border:Border(top:BorderSide(color:color))),child:child(1)),
      ]);
      case 'row':return Row(mainAxisSize:MainAxisSize.min,children:[for(final c in n.children)_node(c,size,color)]);
      case 'frac':return Padding(padding:const EdgeInsets.symmetric(horizontal:3),child:IntrinsicWidth(child:Column(
        mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Container(alignment:Alignment.center,padding:const EdgeInsets.symmetric(horizontal:3,vertical:2),
            decoration:BoxDecoration(border:Border(bottom:BorderSide(color:color))),child:child(0,.85)),
          Container(alignment:Alignment.center,padding:const EdgeInsets.only(top:2),child:child(1,.85)),
        ])));
      case 'sqrt':return Row(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        glyph('√',1.25),
        Container(decoration:BoxDecoration(border:Border(top:BorderSide(color:color))),child:child(0)),
      ]);
      case 'sup':case 'sub':return Row(mainAxisSize:MainAxisSize.min,
        crossAxisAlignment:n.kind=='sup'?CrossAxisAlignment.start:CrossAxisAlignment.end,children:[
          child(0),Padding(padding:EdgeInsets.only(top:n.kind=='sub'?size*.65:0,bottom:n.kind=='sup'?size*.65:0),child:child(1,.7)),
        ]);
      default:return glyph(n.text,1);
    }
  }
}
class PaperInstructionPreview extends StatelessWidget {
  const PaperInstructionPreview(this.value,{super.key,this.urdu=false});
  final String value;
  final bool urdu;
  @override
  Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    for(final line in paperInstructionLines(value))Padding(padding:const EdgeInsets.only(bottom:4),child:Text.rich(TextSpan(style:urdu||paperRtl(line.spans.map((s)=>s.text).join())?const TextStyle(fontFamily:'PaperNastaliq',height:2,locale:Locale('ur','PK')):null,children:[
      if(line.bullet)const TextSpan(text:'•  '),
      for(final span in line.spans)TextSpan(text:span.text,style:TextStyle(fontWeight:span.bold?FontWeight.bold:FontWeight.normal)),
    ]),textDirection:urdu||paperRtl(line.spans.map((s)=>s.text).join())?TextDirection.rtl:TextDirection.ltr,textAlign:urdu?TextAlign.right:TextAlign.start)),
  ]);
}
