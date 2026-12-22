import 'package:cloud_firestore/cloud_firestore.dart';
import '../data/school_tenant_scope.dart';
import '../data/tenant_teacher_classwork.dart';
import 'package:flutter/material.dart';
import '../data/homework_submission_repository.dart';
import '../data/school_errors.dart';
import '../data/attendance_repository.dart';

class ParentHomeworkSubmissionPage extends StatefulWidget{
  const ParentHomeworkSubmissionPage({super.key,required this.workId,required this.studentId,required this.work,this.memberSchoolId,this.accountUid});
  final String? memberSchoolId,accountUid;
  final String workId,studentId;final Map<String,dynamic> work;
  @override State<ParentHomeworkSubmissionPage> createState()=>_ParentHomeworkSubmissionPageState();
}
class _ParentHomeworkSubmissionPageState extends State<ParentHomeworkSubmissionPage>{
  late final _repo=HomeworkSubmissionRepository(memberSchoolId:widget.memberSchoolId,accountUid:widget.accountUid);
  final _answer=TextEditingController();
  Map<String,dynamic>? _saved,_grade;
  bool _busy=false,_ready=false;
  String? _error,_gradeError;
  @override void initState(){super.initState();_load();}
  @override void dispose(){_answer.dispose();super.dispose();}
  Future<void> _load()async{
    if(_busy)return;
    setState((){_busy=true;_ready=false;_error=null;_gradeError=null;_grade=null;});
    try{
      final detail=widget.memberSchoolId==null?null:await _repo.detail(widget.workId,widget.studentId);
      final saved=detail==null?await _repo.load(widget.workId,widget.studentId):detail['submission'] is Map?Map<String,dynamic>.from(detail['submission'] as Map):null;
      Map<String,dynamic>? grade=detail?['grade'] is Map?Map<String,dynamic>.from(detail!['grade'] as Map):null;
      String? gradeError;
      if(detail==null&&saved?['status']=='reviewed'){
        try{grade=await _repo.grade(widget.workId,widget.studentId);}catch(_){gradeError='Confirmed marks unavailable. Refresh to check.';}
      }
      if(mounted)setState((){_saved=saved;_grade=grade;_gradeError=gradeError;_ready=true;});
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _submit()async{
    if(_busy||!_ready||_saved!=null)return;
    final problem=homeworkAnswerProblem(_answer.text);
    if(problem!=null){setState(()=>_error=problem);return;}
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Submit completed work?'),
      content:const Text('The answer is saved for teacher review and cannot be edited after submission.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Submit'))]));
    if(ok!=true||!mounted)return;
    setState((){_busy=true;_error=null;});
    try{
      await _repo.submit(widget.workId,widget.studentId,widget.work['classId'] as String,_answer.text);
      if(mounted){setState(()=>_busy=false);await _load();}
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Submit homework / assignment'),actions:[
    IconButton(onPressed:_busy?null:_load,icon:const Icon(Icons.refresh),tooltip:'Refresh submission'),
  ]),body:ListView(padding:const EdgeInsets.all(14),children:[
    Text((widget.work['title']??'Classwork').toString(),style:Theme.of(context).textTheme.titleLarge),
    Text((widget.work['subject']??'').toString()+' · Due '+(widget.work['dueDate']??'').toString()),
    Text((widget.work['instructions']??'').toString()),
    const SizedBox(height:12),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_ready&&_saved!=null)...[
      Text(_saved!['status']=='reviewed'?'Reviewed':'Submitted · awaiting teacher review',style:Theme.of(context).textTheme.titleMedium),
      const SizedBox(height:8),SelectableText((_saved!['answer']??'').toString()),
      if(_saved!['status']=='reviewed')...[
        const Divider(),Text('Teacher feedback',style:Theme.of(context).textTheme.titleMedium),
        Text((_saved!['feedback']??'').toString()),
        if(_grade!=null)Text('Confirmed marks: ${_grade!['score']} / ${_grade!['maximum']}'),
        if(_grade==null)Text(_gradeError??'No confirmed marks recorded yet.'),
      ],
    ]else if(_ready&&widget.work['active']==true)...[
      TextField(controller:_answer,enabled:!_busy,maxLines:8,maxLength:12000,decoration:const InputDecoration(labelText:'Completed work / answer')),
      FilledButton.icon(onPressed:_busy?null:_submit,icon:const Icon(Icons.send_outlined),label:const Text('Submit for teacher review')),
    ]else if(_ready)const Text('This activity is archived; new submissions are unavailable.'),
  ]));
}

class TeacherHomeworkSubmissionsPage extends StatefulWidget{
  const TeacherHomeworkSubmissionsPage({super.key,required this.workId,required this.work,this.tenant,this.member});
  final TenantTeacherClasswork? member;
  final SchoolTenantScope? tenant;
  final String workId;final Map<String,dynamic> work;
  @override State<TeacherHomeworkSubmissionsPage> createState()=>_TeacherHomeworkSubmissionsPageState();
}
class _TeacherHomeworkSubmissionsPageState extends State<TeacherHomeworkSubmissionsPage>{
  late final _repo=HomeworkSubmissionRepository(tenant:widget.tenant);
  List<Map<String,dynamic>> _rows=[];
  Map<String,String> _names={};
  bool _busy=false;String? _error;
  @override void initState(){super.initState();_load();}
  Future<void> _load()async{
    if(_busy)return;
    setState((){_busy=true;_error=null;});
    try{
      if(widget.member!=null){
        final data=await widget.member!.request('classworkTeacherSubmissions',{'workId':widget.workId});
        final rows=(data['submissions'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();
        final names={for(final r in data['roster'] as List)r['id'] as String:r['fullName'] as String};
        if(mounted)setState((){_rows=rows..sort((a,b)=>(a['status'] as String).compareTo(b['status'] as String));_names=names;});return;
      }
      final rows=await _repo.list(widget.workId);
      Map<String,String> names={};
      try{
        if(widget.tenant!=null){final docs=await widget.tenant!.collection('students').where('classId',isEqualTo:widget.work['classId']).get(const GetOptions(source:Source.server));names={for(final d in docs.docs)d.id:(d.data()['fullName']??d.id).toString()};}
        else{final roster=await AttendanceRepository().loadSafeRoster(widget.work['classId'] as String,preferLocal:false);names={for(final s in roster)s.id:s.listName};}
      }catch(_){/* Submission access is independent; keep verified IDs. */}
      if(mounted)setState((){
        _rows=rows.map((r)=>{...r.data(),'id':r.id}).toList()..sort((a,b)=>(a['status'] as String).compareTo(b['status'] as String));
        _names=names;
      });
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _review(String id)async{
    final controller=TextEditingController();
    final feedback=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Review completed work'),content:TextField(controller:controller,maxLines:5,maxLength:3000,decoration:const InputDecoration(labelText:'Feedback to parent / student')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('Save review'))]));
    controller.dispose();
    if(feedback==null||!mounted)return;
    if(feedback.isEmpty){setState(()=>_error='Enter feedback before saving.');return;}
    setState(()=>_busy=true);
    try{
      if(widget.member!=null){await widget.member!.request('classworkReview',{'workId':widget.workId,'studentId':id,'feedback':feedback});}else{await _repo.review(widget.workId,id,feedback);}
      if(mounted){setState(()=>_busy=false);await _load();}
    }catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Homework submissions'),actions:[
    IconButton(onPressed:_busy?null:_load,icon:const Icon(Icons.refresh),tooltip:'Refresh submissions'),
  ]),body:ListView(padding:const EdgeInsets.all(14),children:[
    Text((widget.work['title']??'Classwork').toString(),style:Theme.of(context).textTheme.titleLarge),
    Text('${_rows.where((r)=>r['status']=='submitted').length} awaiting review · ${_rows.where((r)=>r['status']=='reviewed').length} reviewed'),
    const Text('Review submitted work here. Return to the Activity marks screen to record marks through the existing grade-policy workflow.'),
    if(_busy)const LinearProgressIndicator(),
    if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    if(_rows.isEmpty&&!_busy)const Text('No submissions received.'),
    for(final row in _rows)Card(child:ExpansionTile(title:Text(_names[row['id']]??row['id'].toString()),subtitle:Text((row['status']??'').toString()),children:[
      Padding(padding:const EdgeInsets.all(12),child:SelectableText((row['answer']??'').toString())),
      if(row['status']=='reviewed')ListTile(title:const Text('Feedback'),subtitle:Text((row['feedback']??'').toString())),
      if(row['status']=='submitted'&&widget.work['active']==true)FilledButton.tonal(onPressed:_busy?null:()=>_review(row['id'] as String),child:const Text('Review & send feedback')),
    ])),
  ]));
}
