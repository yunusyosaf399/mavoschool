import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'analytics_period.dart';
import 'school_tenant_scope.dart';

class PaperPerformance{
 const PaperPerformance(this.id,this.label,this.classId,this.subjectId,this.obtained,this.maximum,this.count);
 final String id,label,classId,subjectId;
 final double obtained,maximum;
 final int count;
 double get percentage=>obtained/maximum*100;
}
class TenantPerformance{
 const TenantPerformance(this.status,this.expected,this.marked,this.papers);
 final Map<String,int> status;
 final int expected,marked;
 final List<PaperPerformance> papers;
}
/// One consistent released paper, including zero scores. Missing or foreign
/// marks must never become zero marks or disappear from the denominator.
PaperPerformance verifiedPaperPerformance(String id,Map<String,dynamic> paper,Map<String,Map<String,dynamic>> marks){
 final ids=paper['expectedStudentIds'],maximum=paper['maxMarks'];
 if(paper['resultStatus']!='released'||ids is! List||ids.isEmpty||ids.length>1000||ids.any((i)=>i is! String)||ids.toSet().length!=ids.length||maximum is! num||!maximum.isFinite||maximum<=0||marks.length!=ids.length||!marks.keys.toSet().containsAll(ids))throw StateError('Released paper has incomplete marks.');
 double total=0;
 for(final entry in marks.entries){
  final m=entry.value,score=m['score'];
  if(m['studentId']!=entry.key||m['examId']!=id||m['classId']!=paper['classId']||score is! num||!score.isFinite||score<0||score>maximum)throw StateError('Released paper contains inconsistent marks.');
  total+=score.toDouble();
 }
 return PaperPerformance(id,'${paper['className']} • ${paper['subject']}',paper['classId'].toString(),paper['subjectId'].toString(),total,maximum.toDouble()*ids.length,ids.length);
}
class TenantPerformanceRepository{
 const TenantPerformanceRepository(this.tenant);
 final SchoolTenantScope tenant;
 void check(){if(!SchoolTenantScope.performanceEnabled||!SchoolTenantScope.examsEnabled||FirebaseAuth.instance.currentUser?.uid!=tenant.uid)throw StateError('School analytics access unavailable.');}
 Future<TenantPerformance> load(AnalyticsPeriod period)async{
  check();
  final docs=(await analyticsDocuments(period.constrain(tenant.collection('examinations'),'examDate',days:true),limit:3000,checkAccount:check)).where((p)=>p.data()['active']==true||p.data()['resultStatus']=='released').toList();
  final status={'Draft papers':0,'Submitted for review':0,'Released papers':0};
  var expected=0,marked=0;
  for(final p in docs){
   final d=p.data(),key=const {'draft':'Draft papers','submitted':'Submitted for review','released':'Released papers'}[d['resultStatus']];
   if(key==null)throw StateError('Invalid examination result status.');
   status[key]=status[key]!+1;
   final e=d['expectedStudentIds'],m=d['markedStudentIds'];
   if(e is! List||m is! List||e.isEmpty||e.length>1000||e.any((i)=>i is! String)||m.any((i)=>i is! String)||e.toSet().length!=e.length||m.toSet().length!=m.length||!e.toSet().containsAll(m))throw StateError('Invalid examination roster ledger.');
   expected+=e.length;marked+=m.length;
  }
  final released=docs.where((d)=>d.data()['resultStatus']=='released').toList()..sort((a,b){final n=b.data()['examDate'].toString().compareTo(a.data()['examDate'].toString());return n==0?a.id.compareTo(b.id):n;});
  final papers=<PaperPerformance>[];
  for(final p in released.take(10)){
   final marks=await analyticsDocuments(p.reference.collection('marks'),limit:1000,checkAccount:check);
   papers.add(verifiedPaperPerformance(p.id,p.data(),{for(final m in marks)m.id:m.data()}));
  }
  check();return TenantPerformance(Map.unmodifiable(status),expected,marked,List.unmodifiable(papers));
 }
}

class StudentPaperResult {
 const StudentPaperResult({required this.id,required this.data,required this.score,required this.maximum});
 final String id;
 final Map<String,dynamic> data;
 final double score,maximum;
 double get percentage=>score/maximum*100;
 String get subject=>data['subject']?.toString()??'Subject';
 String get date=>data['examDate']?.toString()??'';
}
class StudentPerformanceReport{
 const StudentPerformanceReport(this.papers,this.attendance,this.issuedCards);
 final List<StudentPaperResult> papers;
 final Map<String,int> attendance;
 final List<Map<String,dynamic>> issuedCards;
 double? get percentage=>papers.isEmpty?null:papers.fold<double>(0,(n,p)=>n+p.score)/papers.fold<double>(0,(n,p)=>n+p.maximum)*100;
 double? get attendanceRate{final count=attendance.entries.where((e)=>e.key!='unmarked').fold<int>(0,(n,e)=>n+e.value);return count==0?null:((attendance['present']??0)+(attendance['late']??0))*100/count;}
}
StudentPaperResult studentPaperResult(String id,String studentId,Map<String,dynamic> p,Map<String,dynamic>? m){
 final max=p['maxMarks'],score=m?['score'],ids=p['expectedStudentIds'];
 if(p['resultStatus']!='released'||ids is! List||!ids.contains(studentId)||max is! num||!max.isFinite||max<=0||score is! num||!score.isFinite||score<0||score>max||m?['studentId']!=studentId||m?['examId']!=id||m?['classId']!=p['classId'])throw StateError('Incomplete or inconsistent released student mark.');
 return StudentPaperResult(id:id,data:Map.unmodifiable(p),score:score.toDouble(),maximum:max.toDouble());
}
extension StudentPerformanceLoad on TenantPerformanceRepository{
 Future<StudentPerformanceReport> student(String studentId,AnalyticsPeriod period)async{
  check();
  if(!RegExp(r'^[A-Za-z0-9_-]{1,250}$').hasMatch(studentId))throw StateError('Invalid student reference.');
  const server=GetOptions(source:Source.server);
  final profile=await tenant.collection('students').doc(studentId).get(server);check();
  if(!profile.exists||profile.metadata.isFromCache||profile.metadata.hasPendingWrites)throw StateError('Student record unavailable.');
  final candidates=await analyticsDocuments(tenant.collection('examinations').where('expectedStudentIds',arrayContains:studentId),limit:1500,checkAccount:check);
  final selected=candidates.where((d)=>d.data()['resultStatus']=='released'&&period.includesDate(d.data()['examDate']?.toString()??'')).toList();
  if(selected.length>300)throw StateError('Select a smaller period for student performance.');
  final results=<StudentPaperResult>[];
  for(var i=0;i<selected.length;i+=8){
   final chunk=selected.skip(i).take(8);
   results.addAll(await Future.wait(chunk.map((p)async{
    final m=await p.reference.collection('marks').doc(studentId).get(server);check();
    if(m.metadata.isFromCache||m.metadata.hasPendingWrites)throw StateError('Marks could not be verified.');
    return studentPaperResult(p.id,studentId,p.data(),m.data());
   })));
  }
  results.sort((a,b)=>b.date.compareTo(a.date));
  final attendance=<String,int>{};
  if(SchoolTenantScope.attendanceEnabled){
   final rows=await analyticsDocuments(period.constrain(tenant.collection('parent_attendance').doc(studentId).collection('days'),'date',days:true),limit:1500,checkAccount:check);
   for(final row in rows){final d=row.data(),status=d['status'];if(d['studentId']!=studentId||status is! String||!['present','absent','late','leave','unmarked'].contains(status))throw StateError('Inconsistent student attendance.');attendance.update(status,(n)=>n+1,ifAbsent:()=>1);}
  }
  final issued=<Map<String,dynamic>>[];
  if(SchoolTenantScope.dmcEnabled){
   final cards=await analyticsDocuments(tenant.collection('dmc_cards').where('studentId',isEqualTo:studentId),limit:300,checkAccount:check);
   for(final card in cards){final d=card.data();if(d['studentId']!=studentId||d['validation']!='server-v1')continue;
    if(period.includesDate(d['periodEnd']?.toString()??d['issueDate']?.toString()??''))issued.add(d);
   }
  }
  check();return StudentPerformanceReport(List.unmodifiable(results),Map.unmodifiable(attendance),List.unmodifiable(issued));
 }
}
