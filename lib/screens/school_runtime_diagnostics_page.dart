import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/school_runtime_diagnostics.dart';

class SchoolRuntimeDiagnosticsPage extends StatefulWidget {
  const SchoolRuntimeDiagnosticsPage({super.key});
  @override
  State<SchoolRuntimeDiagnosticsPage> createState()=>_SchoolRuntimeDiagnosticsPageState();
}
class _SchoolRuntimeDiagnosticsPageState extends State<SchoolRuntimeDiagnosticsPage>{
  late Future<List<Map<String,String>>> _events=SchoolRuntimeDiagnostics.instance.read();
  void _refresh()=>setState(()=>_events=SchoolRuntimeDiagnostics.instance.read());
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('App error diagnostics'),actions:[
      IconButton(tooltip:'Refresh diagnostics',onPressed:_refresh,icon:const Icon(Icons.refresh)),
    ]),
    body:FutureBuilder<List<Map<String,String>>>(future:_events,builder:(context,snapshot){
      if(snapshot.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
      if(snapshot.hasError)return const Center(child:Text('Diagnostics unavailable. Refresh to retry.'));
      final events=snapshot.data??[];
      return ListView(padding:const EdgeInsets.all(16),children:[
        const Text('Device-local error events. No school records, exception text or stack traces are collected. Native crashes and abrupt process termination may not be captured.'),
        const SizedBox(height:12),
        for(final kind in SchoolRuntimeDiagnostics.categories)
          Card(child:ListTile(title:Text(switch(kind){'framework'=>'Flutter framework','uncaught'=>'Uncaught Dart errors',_=>'Startup failures'}),trailing:Text('${events.where((e)=>e['kind']==kind).length}'))),
        if(events.isEmpty)const Text('No recorded error events.'),
        for(final event in events.reversed)
          ListTile(dense:true,title:Text(event['kind']!),subtitle:Text(DateTime.parse(event['at']!).toLocal().toString())),
        Wrap(spacing:8,runSpacing:8,children:[
          OutlinedButton.icon(icon:const Icon(Icons.copy),label:const Text('Copy diagnostic report'),
            onPressed:()async{
              await Clipboard.setData(ClipboardData(text:jsonEncode({'scope':'device-local Dart errors','events':events})));
              if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Diagnostic report copied.')));
            }),
          OutlinedButton.icon(icon:const Icon(Icons.delete_outline),label:const Text('Clear local diagnostics'),
            onPressed:()async{
              try{await SchoolRuntimeDiagnostics.instance.clear();if(mounted)_refresh();}
              catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Could not clear diagnostics.')));}
            }),
        ]),
      ]);
    }),
  );
}
