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
