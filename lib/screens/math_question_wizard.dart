import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/exam_paper.dart';
import '../data/paper_math.dart';
import '../data/paper_math_catalog.dart';
import 'paper_math_widgets.dart';

/// Full-screen authoring workspace. Structures are assembled from editable
/// fields and use the same math layout model as the printable paper.
class MathQuestionWizard extends StatefulWidget {
  const MathQuestionWizard({super.key,this.question,this.urdu=false});
  final PaperQuestion? question;
  final bool urdu;
  @override
  State<MathQuestionWizard> createState()=>_MathQuestionWizardState();
}
class _MathQuestionWizardState extends State<MathQuestionWizard>{
  late final _question=TextEditingController(text:widget.question?.text??'');
  late final _options=TextEditingController(text:widget.question?.options.join('\n')??'');
  late final _answer=TextEditingController(text:widget.question?.answer??'');
  late final _marks=TextEditingController(text:(widget.question?.marks??1).toString());
  final _search=TextEditingController(),_equation=TextEditingController();
  final _eqFocus=FocusNode();
  final _undo=<String>[],_redo=<String>[];
  late String _type=widget.question?.type??'Mathematics';
  String _group='Structures',_target='Question';
  String? _error;
  bool _source=true;
  TextEditingController get _destination=>switch(_target){'Options'=>_options,'Answer'=>_answer,_=>_question};
  TextStyle? get _urduStyle=>widget.urdu?const TextStyle(fontFamily:'PaperNastaliq',height:2,locale:Locale('ur','PK')):null;
  @override
  void dispose(){for(final c in [_question,_options,_answer,_marks,_search,_equation]){c.dispose();}_eqFocus.dispose();super.dispose();}
  void _replace(TextEditingController c,String value,{bool equation=false}){
    final old=c.value,s=old.selection;
    final a=s.isValid?s.start:old.text.length,b=s.isValid?s.end:old.text.length;
    final result=old.text.replaceRange(a,b,value);
    if(equation){_undo.add(old.text);if(_undo.length>50)_undo.removeAt(0);_redo.clear();}
    c.value=TextEditingValue(text:result,selection:TextSelection.collapsed(offset:a+value.length));
    setState(()=>_error=null);
  }
  void _history(bool redo){
    final from=redo?_redo:_undo,to=redo?_undo:_redo;
    if(from.isEmpty)return;
    to.add(_equation.text);_equation.text=from.removeLast();setState(()=>_error=null);
  }
  Future<void> _tool(MathTool tool)async{
    final String? value;
    if(tool.group=='Matrices'){
      value=await showDialog<String>(context:context,builder:(_)=>_MatrixDialog(command:tool.pattern,title:tool.name));
    }else if(tool.fields.isNotEmpty){
      value=await showDialog<String>(context:context,builder:(_)=>_StructureDialog(tool:tool));
    }else{value=tool.pattern;}
    if(value==null||!mounted)return;
    _replace(_equation,value,equation:true);
    _eqFocus.requestFocus();
  }
  void _insertEquation(){
    try{
      final value=_equation.text.trim();parsePaperMath(value);
      _replace(_destination,r'\('+value+r'\)');
      _undo.clear();_redo.clear();_equation.clear();
      setState(()=>_error=null);
    }catch(e){setState(()=>_error=e is FormatException?e.message.toString():'Invalid equation.');}
  }
  void _confirm(){
    try{
      if(_equation.text.trim().isNotEmpty)throw const FormatException('Insert or clear the unfinished equation first.');
      final q=PaperQuestion.fromJson({'type':_type,'text':_question.text,'marks':int.tryParse(_marks.text),
        'options':_options.text.split('\n').map((s)=>s.trim()).where((s)=>s.isNotEmpty).toList(),'answer':_answer.text});
      Navigator.pop(context,q);
    }catch(e){setState(()=>_error=e is FormatException?e.message.toString():'Check the question and marks.');}
  }
  Widget _ribbon(){
    final tools=searchMathTools(_group,_search.text).toList();
    return Material(color:Theme.of(context).colorScheme.surfaceContainerLow,child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Padding(padding:const EdgeInsets.fromLTRB(12,8,12,4),child:TextField(controller:_search,
          onChanged:(_)=>setState((){}),decoration:InputDecoration(isDense:true,prefixIcon:const Icon(Icons.search),
            suffixIcon:_search.text.isEmpty?null:IconButton(onPressed:(){_search.clear();setState((){});},icon:const Icon(Icons.clear)),
            hintText:'Search: partial, alpha, matrix, summation...',border:const OutlineInputBorder()))),
        SingleChildScrollView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[
          for(final group in mathRibbonGroups)Padding(padding:const EdgeInsets.only(right:6),
            child:ChoiceChip(label:Text(group),selected:_group==group&&_search.text.isEmpty,onSelected:(_){
              _search.clear();setState(()=>_group=group);
            })),
        ])),
        const Divider(height:1),
        SizedBox(height:108,child:tools.isEmpty?const Center(child:Text('No match. Try another name or enter a Unicode symbol.')):
          GridView.builder(scrollDirection:Axis.horizontal,padding:const EdgeInsets.all(8),
            gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:1,mainAxisExtent:98,mainAxisSpacing:5),
            itemCount:tools.length,itemBuilder:(ctx,i){
              final tool=tools[i];
              return Tooltip(message:tool.name,child:OutlinedButton(onPressed:()=>_tool(tool),style:OutlinedButton.styleFrom(
                padding:const EdgeInsets.all(5),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(8))),
                child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                  Text(tool.glyph,style:const TextStyle(fontFamily:'PaperMath',fontSize:25),maxLines:1,overflow:TextOverflow.ellipsis),
                  const SizedBox(height:3),Text(tool.name,textAlign:TextAlign.center,maxLines:3,overflow:TextOverflow.ellipsis,
                    style:Theme.of(context).textTheme.labelSmall),
                ])));
            })),
      ]));
  }
  Widget _builder()=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Wrap(spacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
      Text('Equation builder',style:Theme.of(context).textTheme.titleMedium),
      IconButton(tooltip:'Undo insertion',onPressed:_undo.isEmpty?null:()=>_history(false),icon:const Icon(Icons.undo)),
      IconButton(tooltip:'Redo insertion',onPressed:_redo.isEmpty?null:()=>_history(true),icon:const Icon(Icons.redo)),
      IconButton(tooltip:'Clear equation',onPressed:(){_undo.add(_equation.text);_redo.clear();_equation.clear();setState((){});},icon:const Icon(Icons.delete_outline)),
    ]),
    TextField(controller:_equation,focusNode:_eqFocus,textDirection:TextDirection.ltr,onChanged:(_)=>setState((){}),maxLength:600,
      maxLines:2,decoration:const InputDecoration(labelText:'Equation input',hintText:'Type x+2 or insert a ribbon structure',border:OutlineInputBorder())),
    Container(constraints:const BoxConstraints(minHeight:85),padding:const EdgeInsets.all(16),decoration:BoxDecoration(
      border:Border.all(color:Theme.of(context).dividerColor),borderRadius:BorderRadius.circular(8)),
      child:_equation.text.trim().isEmpty?const Center(child:Text('Live equation preview')):PaperFormattedText(r'\('+_equation.text+r'\)')),
    const SizedBox(height:10),
    Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
      DropdownButton<String>(value:_target,items:const [DropdownMenuItem(value:'Question',child:Text('Question')),
        DropdownMenuItem(value:'Options',child:Text('MCQ options')),DropdownMenuItem(value:'Answer',child:Text('Answer'))],
        onChanged:(v){if(v!=null)setState(()=>_target=v);}),
      FilledButton.icon(onPressed:_equation.text.trim().isEmpty?null:_insertEquation,icon:const Icon(Icons.add),label:const Text('Insert equation')),
    ]),
  ])));
  Widget _editor()=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text('Question details',style:Theme.of(context).textTheme.titleMedium),
    const SizedBox(height:8),
    Wrap(spacing:12,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
      SizedBox(width:220,child:DropdownButtonFormField<String>(initialValue:_type,isExpanded:true,
        decoration:const InputDecoration(labelText:'Question type',border:OutlineInputBorder()),
        items:paperQuestionTypes.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v){if(v!=null)setState(()=>_type=v);})),
      SizedBox(width:100,child:TextField(controller:_marks,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],
        onChanged:(_)=>setState((){}),decoration:const InputDecoration(labelText:'Marks',border:OutlineInputBorder()))),
    ]),
    const SizedBox(height:12),
    SwitchListTile(contentPadding:EdgeInsets.zero,value:_source,onChanged:(v)=>setState(()=>_source=v),
      title:const Text('Show editable question text'),subtitle:const Text('Hide source for a clean, formatted preview.')),
    if(_source)...[
      TextField(controller:_question,maxLines:4,maxLength:1800,textDirection:widget.urdu?TextDirection.rtl:TextDirection.ltr,style:_urduStyle,
        onChanged:(_)=>setState((){}),decoration:const InputDecoration(labelText:'Question text',border:OutlineInputBorder())),
      TextField(controller:_options,maxLines:3,onChanged:(_)=>setState((){}),textDirection:widget.urdu?TextDirection.rtl:TextDirection.ltr,style:_urduStyle,
        decoration:const InputDecoration(labelText:'Options, one per line',border:OutlineInputBorder())),
      const SizedBox(height:8),
      TextField(controller:_answer,maxLines:2,maxLength:1200,onChanged:(_)=>setState((){}),textDirection:widget.urdu?TextDirection.rtl:TextDirection.ltr,style:_urduStyle,
        decoration:const InputDecoration(labelText:'Answer (not printed)',border:OutlineInputBorder())),
    ],
    const SizedBox(height:8),
    Text('Live question preview',style:Theme.of(context).textTheme.titleSmall),
    const SizedBox(height:6),
    Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(border:Border.all(color:Theme.of(context).dividerColor),
      borderRadius:BorderRadius.circular(8)),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('Question · '+_marks.text+' marks'),
        const SizedBox(height:6),
        if(_question.text.trim().isEmpty)const Text('Your question will appear here.')else PaperFormattedText(_question.text,urdu:widget.urdu),
        for(final item in _options.text.split('\n').where((s)=>s.trim().isNotEmpty))PaperFormattedText('• '+item,urdu:widget.urdu),
        if(_answer.text.trim().isNotEmpty)...[const Divider(),const Text('Answer (private)'),PaperFormattedText(_answer.text,urdu:widget.urdu)],
      ])),
  ])));
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Mathematics question editor'),actions:[
      IconButton(tooltip:'Confirm question',onPressed:_confirm,icon:const Icon(Icons.check)),
    ]),
    body:SafeArea(child:LayoutBuilder(builder:(context,constraints){
      final compact=constraints.maxWidth<800||constraints.maxHeight<420;
      return Column(children:[
        if(!compact)_ribbon(),
        Expanded(child:ListView(padding:const EdgeInsets.all(10),children:[
          if(compact)_ribbon(),
          if(constraints.maxWidth>=1000)Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Expanded(child:_builder()),const SizedBox(width:10),Expanded(child:_editor()),
          ])else...[_builder(),_editor()],
          if(_error!=null)Padding(padding:const EdgeInsets.all(8),child:Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
        ])),
        Padding(padding:const EdgeInsets.all(10),child:Row(children:[
          OutlinedButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),const Spacer(),
          FilledButton.icon(onPressed:_confirm,icon:const Icon(Icons.check),label:const Text('Confirm question')),
        ])),
      ]);
    })));

}
class _StructureDialog extends StatefulWidget {
  const _StructureDialog({required this.tool});
  final MathTool tool;
  @override
  State<_StructureDialog> createState()=>_StructureDialogState();
}
class _StructureDialogState extends State<_StructureDialog>{
  late final _fields=widget.tool.defaults.map((s)=>TextEditingController(text:s)).toList();
  String? _error;
  String get _value=>widget.tool.expression(_fields.map((c)=>c.text).toList());
  @override
  void dispose(){for(final c in _fields){c.dispose();}super.dispose();}
  @override
  Widget build(BuildContext context){
    String preview='';
    try{preview=_value;}catch(_){}
    return AlertDialog(title:Text(widget.tool.name),content:SizedBox(width:450,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      for(var i=0;i<_fields.length;i++)Padding(padding:const EdgeInsets.only(bottom:8),child:TextField(controller:_fields[i],
        textDirection:TextDirection.ltr,onChanged:(_)=>setState(()=>_error=null),
        decoration:InputDecoration(labelText:widget.tool.fields[i],border:const OutlineInputBorder()))),
      if(preview.isNotEmpty)PaperFormattedText(r'\('+preview+r'\)'),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){try{final value=_value;parsePaperMath(value);Navigator.pop(context,value);}
        catch(e){setState(()=>_error=e is FormatException?e.message.toString():'Invalid expression.');}},child:const Text('Insert'))]);
  }
}
class _MatrixDialog extends StatefulWidget {
  const _MatrixDialog({required this.command,required this.title});
  final String command,title;
  @override
  State<_MatrixDialog> createState()=>_MatrixDialogState();
}
class _MatrixDialogState extends State<_MatrixDialog>{
  int _rows=2,_cols=2;
  final _cells=List.generate(25,(i)=>TextEditingController(text:i%6==0?'1':'0'));
  String? _error;
  String get _value=>String.fromCharCode(92)+widget.command+'{'+List.generate(_rows,(r)=>List.generate(_cols,(c)=>_cells[r*5+c].text.trim()).join('&')).join(';')+'}';
  @override
  void dispose(){for(final c in _cells){c.dispose();}super.dispose();}
  @override
  Widget build(BuildContext context)=>AlertDialog(title:Text(widget.title),content:SizedBox(width:550,
    child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[
        const Text('Rows'),DropdownButton<int>(value:_rows,items:[for(var i=1;i<=5;i++)DropdownMenuItem(value:i,child:Text('$i'))],onChanged:(v)=>setState(()=>_rows=v!)),
        const Text('Columns'),DropdownButton<int>(value:_cols,items:[for(var i=1;i<=5;i++)DropdownMenuItem(value:i,child:Text('$i'))],onChanged:(v)=>setState(()=>_cols=v!)),
      ]),
      for(var r=0;r<_rows;r++)Padding(padding:const EdgeInsets.only(bottom:6),child:Row(children:[
        for(var c=0;c<_cols;c++)Expanded(child:Padding(padding:const EdgeInsets.symmetric(horizontal:3),child:TextField(
          controller:_cells[r*5+c],textAlign:TextAlign.center,onChanged:(_)=>setState(()=>_error=null),
          decoration:const InputDecoration(isDense:true,border:OutlineInputBorder())))),
      ])),
      const SizedBox(height:8),PaperFormattedText(r'\('+_value+r'\)'),
      if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){try{parsePaperMath(_value);Navigator.pop(context,_value);}
        catch(e){setState(()=>_error=e is FormatException?e.message.toString():'Invalid matrix.');}},child:const Text('Insert matrix'))]);
}
