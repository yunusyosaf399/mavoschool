import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'academic_timetable_repository.dart';
import 'school_admin_client.dart';
import 'school_print_identity.dart';
import 'school_tenant_scope.dart';

class TenantTeacherTimetable {
  const TenantTeacherTimetable({required this.schoolId,required this.accountUid,required this.staffId});
  final String schoolId,accountUid,staffId;
  static const enabled=bool.fromEnvironment('TENANT_TEACHER_TIMETABLE_UI');
  bool get isCurrent=>FirebaseAuth.instance.currentUser?.uid==accountUid&&FirebaseAuth.instance.currentUser?.emailVerified==true;
  Future<TeacherTimetableData> load({String? yearId,bool substitutions=false})async{
    if(!enabled||!SchoolTenantScope.academicEnabled||!SchoolTenantScope.timetableEnabled||!isCurrent)throw StateError('School timetable access unavailable.');
    final result=await SchoolAdminClient().request('teacherTimetableMember',{
      'memberAction':substitutions?'teacherSubstitutionsRead':'teacherTimetableRead',
      if(yearId!=null)'yearId':yearId,
    },schoolId);
    if(!isCurrent)throw StateError('School account changed.');
    final data=TeacherTimetableData.fromData(result,staffId:staffId,substitutions:substitutions);
    if(yearId!=null&&data.yearId!=yearId)throw StateError('Active academic year changed.');
    return data;
  }
  Future<void> verify(TeacherTimetableData original)async{
    final current=await load(yearId:original.yearId);
    if(!original.matches(current))throw StateError('Timetable or school identity changed. Refresh and retry.');
  }
}
class TeacherTimetableData {
  TeacherTimetableData._(this.yearId,this.year,this.schedule,this.revision,this.items,this.brandingData);
  final String yearId;
  final Map<String,dynamic> year,brandingData;
  final TimetableSchedule? schedule;
  final int revision;
  final List<Map<String,dynamic>> items;
  RegisteredPrintIdentity get branding=>RegisteredPrintIdentity.fromData(brandingData);
  static bool _id(dynamic v)=>v is String&&RegExp(r'^[A-Za-z0-9_-]{1,250}$').hasMatch(v);
  static bool _date(dynamic v)=>v is String&&RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)&&DateTime.tryParse(v)?.toIso8601String().substring(0,10)==v;
  static Map<String,dynamic> _map(dynamic v){
    if(v is! Map)throw const FormatException('Invalid personal timetable response.');
    return Map<String,dynamic>.from(v);
  }
  static String _label(dynamic v){
    if(v is! String||v.length>1000)throw const FormatException('Invalid timetable label.');
    return v;
  }
  factory TeacherTimetableData.fromData(Map<String,dynamic> data,{required String staffId,bool substitutions=false}){
    if(!RegExp(r'^EMP-\d{4}-\d{4}$').hasMatch(staffId)||data['staffId']!=staffId)throw StateError('Linked teacher identity changed.');
    final y=_map(data['year']),yearId=y['id'],start=y['start'],end=y['end'];
    if(!_id(yearId)||y['status']!='active'||!_date(start)||!_date(end)||(start as String).compareTo(end as String)>0)throw const FormatException('Invalid academic year.');
    final year={'id':yearId,'title':_label(y['title']),'status':'active','start':start,'end':end};
    final rev=data['revision'];
    if(rev is! int)throw const FormatException('Invalid timetable revision.');
    TimetableSchedule? schedule;
    if(data['schedule']!=null){
      final s=_map(data['schedule']),sid=s['id'],mode=s['mode'],days=s['days'],friday=s['fridayEnd'];
      if(!_id(sid)||!['weekly','daily'].contains(mode)||s['status']!='active'||days is! List||days.isEmpty||days.length>7||
        days.any((d)=>d is! int||d<1||d>7)||days.toSet().length!=days.length||friday is! int||friday<0||friday>1440||
        (friday>0&&(mode!='daily'||!days.contains(5)))||rev<0)throw const FormatException('Invalid active timetable.');
      schedule=TimetableSchedule(id:sid as String,mode:mode as String,status:'active',days:days.cast<int>().toSet(),fridayEnd:friday);
    }else if(rev!=-1){throw const FormatException('Invalid empty timetable.');}
    final raw=data['items'];
    if(raw is! List||raw.length>(substitutions?1000:1200)||(!substitutions&&schedule==null&&raw.isNotEmpty))throw const FormatException('Invalid timetable items.');
    final seen=<String>{},items=<Map<String,dynamic>>[];
    for(final value in raw){
      final p=_map(value),id=p['id'],first=p['startMinute'],last=p['endMinute'];
      if(!_id(id)||!seen.add(id as String)||!_id(p['classId'])||first is! int||last is! int||first<0||last>1440||first>=last)throw const FormatException('Invalid teaching period.');
      final common={'id':id,'_recordId':id,'classId':p['classId'],'className':_label(p['className']),'subject':_label(p['subject']),'startMinute':first,'endMinute':last};
      if(substitutions){
        final day=p['date'],oldRevision=p['timetableRevision'],oldSchedule=p['scheduleId'];
        if(!_date(day)||(day as String).compareTo(start as String)<0||day.compareTo(end as String)>0||!_id(p['periodId'])||!_id(oldSchedule)||oldRevision is! int||oldRevision<0)throw const FormatException('Invalid substitution.');
        final stale=schedule==null||oldSchedule!=schedule.id||oldRevision!=rev;
        if(p['stale']!=stale)throw const FormatException('Invalid substitution status.');
        items.add({...common,'date':day,'periodId':p['periodId'],'scheduleId':oldSchedule,'timetableRevision':oldRevision,'stale':stale});
      }else{
        final weekday=p['weekday'];
        if(p['staffId']!=staffId||!_id(p['assignmentId'])||!_id(p['subjectId'])||weekday is! int||weekday<1||weekday>7||
          (schedule!.daily&&weekday!=1)||schedule.actualDays(p).isEmpty)throw const FormatException('Invalid assigned teaching period.');
        items.add({...common,'staffId':staffId,'assignmentId':p['assignmentId'],'subjectId':p['subjectId'],'weekday':weekday});
      }
    }
    final branding=<String,dynamic>{};
    if(!substitutions){
      final b=_map(data['branding']);
      for(final key in ['name','address','phones','phone','email'])if(b.containsKey(key))branding[key]=_label(b[key]);
    }
    return TeacherTimetableData._(yearId as String,year,schedule,rev,items,branding);
  }
  String get _signature=>jsonEncode([year,schedule==null?null:[schedule!.id,schedule!.mode,schedule!.days.toList()..sort(),schedule!.fridayEnd],revision,items,brandingData]);
  bool matches(TeacherTimetableData other)=>_signature==other._signature;
}
