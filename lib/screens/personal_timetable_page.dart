import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';
import 'academic_timetable_page.dart';
import '../data/tenant_teacher_timetable.dart';
import 'tenant_timetable_session.dart';

/// Loads only the verified child's current class or the signed-in teacher's
/// linked staff assignment. Does not depend on a published syllabus plan.
class PersonalTimetablePage extends StatefulWidget {
  const PersonalTimetablePage({super.key,required this.role,this.staffId='',this.studentId='',this.teacherName='',this.member});
  final TenantTeacherTimetable? member;
  final String role,staffId,studentId,teacherName;
  @override State<PersonalTimetablePage> createState()=>_PersonalTimetablePageState();
}
class _PersonalTimetablePageState extends State<PersonalTimetablePage> {
  late final repo=SyllabusRepository();
  late Future<(SyllabusRecord,String)> _future=_load();
  Future<(SyllabusRecord,String)> _load()async{
    String classId='',yearLabel='';
    if(widget.role=='parent'){
      if(widget.studentId.isEmpty)throw StateError('No linked child selected.');
      final placement=await repo.parentPlacement(widget.studentId);
      classId=placement.$1;yearLabel=placement.$2;
    }else if(widget.role!='teacher'||widget.staffId.isEmpty){
      throw StateError('No authorized teaching assignment.');
    }
    final years=await repo.list(repo.years);
    final matched=years.where((d)=>yearLabel.isNotEmpty&&syllabusYearKey(d.data()['title'])==yearLabel).toList();
    final selected=matched.length==1?matched.single:years.where((d)=>d.data()['status']=='active').firstOrNull;
    if(selected==null)throw StateError('No active academic year or matching school year has been configured.');
    return (selected,classId);
  }
  @override Widget build(BuildContext context){
    final member=widget.member;
    if(member!=null)return TenantTimetableSession(member:member,child:AcademicTimetablePage(
      key:ValueKey([member.schoolId,member.accountUid,member.staffId].join(':')),yearId:'',year:const {},role:widget.role,staffId:widget.staffId,teacherName:widget.teacherName,member:member));
    return FutureBuilder<(SyllabusRecord,String)>(
    future:_future,builder:(context,snapshot){
      if(snapshot.hasData){
        final data=snapshot.data!,year=data.$1;
        return AcademicTimetablePage(yearId:year.id,year:year.data()!,role:widget.role,staffId:widget.staffId,classId:data.$2,teacherName:widget.teacherName);
      }
      return Scaffold(appBar:AppBar(title:const Text('Timetable')),
        body:Center(child:snapshot.hasError?Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text(schoolErrorMessage(snapshot.error!)),const SizedBox(height:8),
          OutlinedButton(onPressed:()=>setState(()=>_future=_load()),child:const Text('Retry')),
        ])):const CircularProgressIndicator()));
    });
  }
}
