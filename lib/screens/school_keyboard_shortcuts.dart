import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'global_search_page.dart';

/// Ctrl+F+1 is a two-stroke shortcut: Ctrl+F, then 1.
/// Preserve common text editing and OS shortcuts.
String? normalizeSchoolShortcut(String input){
  final parts=input.toUpperCase().replaceAll('CONTROL','CTRL').replaceAll(RegExp(r'\s+'),'').split('+');
  if(parts.length<2||parts.any((p)=>p.isEmpty))return null;
  String suffix='';
  if(parts.length>=3&&RegExp(r'^[0-9]$').hasMatch(parts.last)&&RegExp(r'^[A-Z]$').hasMatch(parts[parts.length-2])){
    suffix='+${parts.removeLast()}';
  }
  final key=parts.removeLast();
  if(!RegExp(r'^([A-Z0-9]|F[1-9]|F1[0-2])$').hasMatch(key))return null;
  if(parts.toSet().length!=parts.length||parts.any((p)=>!['CTRL','ALT','SHIFT'].contains(p)))return null;
  if(!parts.contains('CTRL')&&!parts.contains('ALT'))return null;
  if(parts.length==1&&parts.contains('CTRL')&&['A','C','V','X','Z','Y'].contains(key))return null;
  if(parts.contains('ALT')&&['F4','TAB'].contains(key))return null;
  return [...['CTRL','ALT','SHIFT'].where(parts.contains),key].join('+')+suffix;
}
String? schoolShortcutStroke(KeyEvent event){
  final kb=HardwareKeyboard.instance;
  if(kb.isMetaPressed)return null;
  return normalizeSchoolShortcut([
    if(kb.isControlPressed)'CTRL',if(kb.isAltPressed)'ALT',if(kb.isShiftPressed)'SHIFT',
    event.logicalKey.keyLabel.toUpperCase(),
  ].join('+'));
}
const defaultSchoolShortcuts=<String,String>{
  'search':'CTRL+F','module.0':'CTRL+S','finance.0':'CTRL+F+1',
  'finance.1':'CTRL+F+2','finance.2':'CTRL+F+3','finance.3':'CTRL+F+4',
  'finance.4':'CTRL+F+5','finance.5':'CTRL+F+6','finance.6':'CTRL+F+7','finance.7':'CTRL+F+8',
};

class SchoolShortcutSettings extends StatefulWidget{
  const SchoolShortcutSettings({super.key,required this.targets,required this.values,required this.onSave});
  final List<SchoolNavigationTarget> targets;
  final Map<String,String> values;
  final Future<bool> Function(Map<String,String>) onSave;
  @override State<SchoolShortcutSettings> createState()=>_SchoolShortcutSettingsState();
}
class _SchoolShortcutSettingsState extends State<SchoolShortcutSettings>{
  late Map<String,String> _values=Map.of(widget.values);
  bool _saving=false;
  Future<void> _edit(SchoolNavigationTarget target)async{
    var input=_values[target.id]??'';
    String? error;
    final result=await showDialog<String>(context:context,builder:(context)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
      title:Text('Shortcut: ${target.title}'),
      content:TextFormField(initialValue:input,onChanged:(value)=>input=value,autofocus:true,decoration:InputDecoration(labelText:'Key combination',
        hintText:'Ctrl+S or Ctrl+F+1',errorText:error)),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
        TextButton(onPressed:()=>Navigator.pop(context,''),child:const Text('Remove')),
        FilledButton(onPressed:(){
          final value=normalizeSchoolShortcut(input);
          if(value==null){update(()=>error='Use Ctrl or Alt + letter/number/function key');return;}
          if(_values.entries.any((e)=>e.key!=target.id&&e.value==value)){update(()=>error='Already assigned to another destination');return;}
          Navigator.pop(context,value);
        },child:const Text('Apply')),
      ],
    )));
    if(result==null||!mounted)return;
    setState((){if(result.isEmpty){_values.remove(target.id);}else{_values[target.id]=result;}});
  }
  Future<void> _save()async{
    setState(()=>_saving=true);
    try{
      final ok=await widget.onSave(Map.of(_values));
      if(mounted&&ok)Navigator.of(context).pop();
    }finally{if(mounted)setState(()=>_saving=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Keyboard shortcuts')),body:Column(children:[
    const Padding(padding:EdgeInsets.all(12),child:Text('Assign Ctrl or Alt combinations. Ctrl+F+1 means Ctrl+F, then 1 within one second. Editing and operating-system shortcuts are reserved.')),
    Row(mainAxisAlignment:MainAxisAlignment.end,children:[
      TextButton(onPressed:_saving?null:()=>setState(()=>_values=Map.of(defaultSchoolShortcuts)),child:const Text('Restore defaults')),
      SizedBox(width:150,child:FilledButton(onPressed:_saving?null:_save,child:const Text('Save shortcuts'))),const SizedBox(width:12),
    ]),
    Expanded(child:ListView(children:[
      for(final t in widget.targets)ListTile(title:Text(t.title),subtitle:Text(t.section),trailing:OutlinedButton(onPressed:_saving?null:()=>_edit(t),child:Text(_values[t.id]??'Assign'))),
    ])),
  ]));
}
