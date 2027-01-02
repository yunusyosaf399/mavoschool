import 'dart:math';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_admin_client.dart';
import 'school_tenant_scope.dart';
import 'syllabus_repository.dart';

class TenantTeacherSyllabus {
  const TenantTeacherSyllabus({required this.schoolId,required this.accountUid,required this.staffId});
  final String schoolId,accountUid,staffId;
  static const enabled=bool.fromEnvironment('TENANT_TEACHER_SYLLABUS_UI');
  bool get isCurrent=>FirebaseAuth.instance.currentUser?.uid==accountUid&&FirebaseAuth.instance.currentUser?.emailVerified==true;
  static bool id(Object? v)=>v is String&&RegExp(r'^[A-Za-z0-9_-]{1,250}$').hasMatch(v);
  static SyllabusData map(Object? raw){
    if(raw is! Map)throw const FormatException('Invalid curriculum record.');
    return Map<String,dynamic>.from(raw);
  }
  static List<SyllabusData> rows(Object? raw,{int limit=1000}){
    if(raw is! List||raw.length>limit)throw const FormatException('Invalid curriculum records.');
    return raw.map(map).toList();
  }
  Future<SyllabusData> _request(String action,SyllabusData values)async{
    if(!enabled||!SchoolTenantScope.academicEnabled||!isCurrent)throw StateError('School curriculum access unavailable.');
    final result=await SchoolAdminClient().request('teacherSyllabusMember',{'memberAction':action,...values},schoolId);
    if(!isCurrent)throw StateError('School account changed.');
    return result;
  }
  static SyllabusData validate(SyllabusData data,{required String staffId,String? yearId,String? assignmentId}){
    if(data['staffId']!=staffId)throw StateError('Linked teacher identity changed.');
    final year=map(data['year']);
    if(!id(year['id'])||year['status']!='active'||yearId!=null&&year['id']!=yearId||
      year['title'] is! String||year['start'] is! String||year['end'] is! String||
      DateTime.tryParse(year['start'] as String)==null||DateTime.tryParse(year['end'] as String)==null||year['terms'] is! List)throw const FormatException('Invalid academic year.');
    void assignment(SyllabusData a){
      if(!id(a['assignmentId'])||!id(a['classId'])||!id(a['subjectId'])||a['className'] is! String||a['subject'] is! String)throw const FormatException('Invalid teaching assignment.');
    }
    if(assignmentId==null){
      final items=rows(data['items'],limit:150),seen=<String>{};
      for(final a in items){
        assignment(a);
        final completion=a['completion'],count=a['topicCount'];
        if(!seen.add(a['assignmentId'] as String)||completion is! num||!completion.isFinite||completion<0||completion>1||count is! int||count<0||count>100)throw const FormatException('Invalid curriculum summary.');
      }
    }else{
      final a=map(data['assignment']),p=map(data['plan']);
      assignment(a);assignment(p);
      if(a['assignmentId']!=assignmentId||p['assignmentId']!=assignmentId||p['classId']!=a['classId']||p['subjectId']!=a['subjectId']||p['yearId']!=year['id']||p['published']!=true)throw StateError('Curriculum identity changed.');
      final ids=<String>{};
      for(final t in rows(p['topics'],limit:100)){
        if(!id(t['id'])||!ids.add(t['id'] as String)||t['periods'] is! int||(t['periods'] as int)<1||(t['periods'] as int)>300||t['topic'] is! String||t['chapter'] is! String)throw const FormatException('Invalid curriculum topic.');
      }
      final progress=map(data['progress']),done=progress['completed'],partial=map(progress['partial']);
      if(done is! List||done.any((v)=>!ids.contains(v))||done.toSet().length!=done.length||
        partial.entries.any((e)=>!ids.contains(e.key)||done.contains(e.key)||e.value is! int||e.value<0||e.value>100))throw const FormatException('Invalid teaching progress.');
      for(final key in ['lessons','dailyLessons','revisions','progressHistory']){
        final seen=<String>{};
        for(final row in rows(data[key],limit:key=='progressHistory'?50:key=='revisions'?100:1000)){
          if(!id(row['id'])||!seen.add(row['id'] as String))throw const FormatException('Invalid curriculum history.');
        }
      }
    }
    return data;
  }
  Future<SyllabusData> list()async=>validate(await _request('teacherSyllabusList',{}),staffId:staffId);
  Future<SyllabusData> detail(String yearId,String assignmentId)async{
    if(!id(yearId)||!id(assignmentId))throw StateError('Invalid curriculum reference.');
    return validate(await _request('teacherSyllabusDetail',{'yearId':yearId,'assignmentId':assignmentId}),staffId:staffId,yearId:yearId,assignmentId:assignmentId);
  }
  Future<void> write(String action,String yearId,String assignmentId,{SyllabusData? value,String? itemId,String? expectedUpdatedAt,bool? completed,String? notes})async{
    if(!['academicSaveProgress','academicLogLesson','academicCreateDailyLesson','academicFinishDailyLesson','academicProposeRevision'].contains(action)||!id(yearId)||!id(assignmentId))throw StateError('Invalid curriculum operation.');
    final random=Random.secure();
    final operation=itemId??List.generate(24,(_)=>random.nextInt(16).toRadixString(16)).join();
    if(!id(operation))throw StateError('Invalid operation reference.');
    await _request(action,{'yearId':yearId,'assignmentId':assignmentId,'itemId':operation,
      if(value!=null)'value':value,'expectedUpdatedAt':expectedUpdatedAt,if(completed!=null)'completed':completed,if(notes!=null)'notes':notes});
  }
}
