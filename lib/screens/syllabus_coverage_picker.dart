import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import '../data/syllabus_repository.dart';
import '../data/staff_repository.dart';
import '../data/school_errors.dart';

Future<String?> pickSyllabusCoverage(BuildContext context,TeacherAssignment assignment,DateTime date,{SchoolTenantScope? tenant,Future<(String,List<SyllabusData>)> Function()? loader}) =>
  showDialog<String>(context:context,builder:(_)=>_CoverageDialog(assignment:assignment,date:date,tenant:tenant,loader:loader));

class _CoverageDialog extends StatefulWidget{
  const _CoverageDialog({required this.assignment,required this.date,this.tenant,this.loader});
  final Future<(String,List<SyllabusData>)> Function()? loader;
  final SchoolTenantScope? tenant;
  final TeacherAssignment assignment;final DateTime date;
  @override State<_CoverageDialog> createState()=>_CoverageDialogState();
}
class _CoverageDialogState extends State<_CoverageDialog>{
  late final repo=SyllabusRepository(tenant:widget.tenant);
  late final future=_load();
  List<SyllabusData> topics=[];final selected=<String>{};
  String yearTitle='';
  Future<void> _load()async{
    final result=widget.loader==null?await repo.assessmentTopics(widget.assignment,widget.date):await widget.loader!();
    yearTitle=result.$1;topics=result.$2;
    selected.addAll(syllabusDueTopicIds(topics,syllabusDate(widget.date)));
  }
  String get coverage=>syllabusCoverageText(yearTitle,topics,selected);
  @override Widget build(BuildContext context)=>FutureBuilder<void>(future:future,builder:(context,snapshot){
    final ready=snapshot.connectionState==ConnectionState.done&&!snapshot.hasError;
    return AlertDialog(scrollable:true,title:Text(widget.assignment.subject+' syllabus'),
      content:SizedBox(width:480,child:Column(mainAxisSize:MainAxisSize.min,children:[
        if(snapshot.hasError)Text(schoolErrorMessage(snapshot.error!))
        else if(!ready)const LinearProgressIndicator()
        else...[
          Text(yearTitle+' · Topics planned through '+syllabusDate(widget.date)+' are preselected. Adjust as needed.'),
          TextButton(onPressed:()=>setState((){if(selected.length==topics.length){selected.clear();}else{selected.addAll(topics.map((t)=>syllabusText(t['id'])));}}),child:const Text('Select / clear all')),
          for(final t in topics)CheckboxListTile(value:selected.contains(t['id']),title:Text(syllabusText(t['chapter'])+' — '+syllabusText(t['topic'])),onChanged:(v)=>setState((){if(v==true){selected.add(syllabusText(t['id']));}else{selected.remove(t['id']);}})),
          if(coverage.length>20000)const Text('Select fewer topics (20,000 character limit).'),
        ],
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
        TextButton(onPressed:()=>Navigator.pop(context,''),child:const Text('Clear coverage')),
        FilledButton(onPressed:ready&&selected.isNotEmpty&&coverage.length<=20000?()=>Navigator.pop(context,coverage):null,child:const Text('Use selected topics'))]);
  });
}
