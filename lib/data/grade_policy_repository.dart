import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'grade_policy.dart';
import 'school_tenant_scope.dart';
import 'school_admin_client.dart';
import 'school_repository.dart';
import 'examination_repository.dart';

class DmcRosterStudent {
  const DmcRosterStudent(this.id,this.name,this.guardian,this.roll);
  final String id,name,guardian,roll;
}
class DmcSubject{
  const DmcSubject(this.id,this.name);
  final String id,name;
}
class DmcContext{
  const DmcContext({required this.cycleId,required this.classId,required this.className,required this.title,required this.year,required this.policyId,required this.policy,required this.start,required this.end,required this.roster,required this.subjects,required this.scores,required this.manual,required this.cards});
  final String cycleId,classId,className,title,year,policyId,start,end;
  final GradePolicy policy;
  final List<DmcRosterStudent> roster;
  final List<DmcSubject> subjects;
  // student -> subject -> component -> score
  final Map<String,Map<String,Map<String,GradeScore>>> scores;
  final Map<String,Map<String,dynamic>> manual,cards;
  DmcContext withManual(String student,Map<String,dynamic> value)=>DmcContext(cycleId:cycleId,classId:classId,className:className,title:title,year:year,policyId:policyId,policy:policy,start:start,end:end,roster:roster,subjects:subjects,scores:scores,manual:{...manual,student:value},cards:cards);
  DmcContext withCards(List<Map<String,dynamic>> values)=>DmcContext(cycleId:cycleId,classId:classId,className:className,title:title,year:year,policyId:policyId,policy:policy,start:start,end:end,roster:roster,subjects:subjects,scores:scores,manual:manual,cards:{...cards,for(final c in values)gradeText(c['studentId']):c});
  Map<String,GradeScore> components(String student,String subject){
    final result=<String,GradeScore>{...?scores[student]?[subject]};
    final fields=gradeMap(manual[student]?[subject]);
    for(final k in ['homework','assignment','activities']){
      final s=GradeScore.parse(fields[k]);if(s!=null&&!result.containsKey(k)&&!result.containsKey('missing_'+k))result[k]=s;
      result.remove('missing_'+k);
    }
    return result;
  }
  List<String> missing(String student){
    if(cards.containsKey(student))return [];
    final missing=<String>[];
    for(final subject in subjects){
      final c=components(student,subject.id);
      if(c['term']==null)missing.add(subject.name+': released term marks');
      for(final e in policy.weights.entries){
        if(e.value>0&&e.key!='term'&&!c.containsKey(e.key))missing.add(subject.name+': '+gradeComponents[e.key]!);
      }
    }
    return missing;
  }
  Map<String,dynamic> snapshot(DmcRosterStudent s){
    if(missing(s.id).isNotEmpty)throw StateError('Missing score evidence for '+s.name);
    final rows=<Map<String,dynamic>>[];
    double actual=0,maximum=0,calculated=0;
    for(final subject in subjects){
      final c=components(s.id,subject.id),raw=c['term']!,weighted=calculateWeightedGrade(policy,c)!;
      actual+=raw.obtained;maximum+=raw.maximum;calculated+=weighted;
      rows.add({'subject':subject.name,'subjectId':subject.id,'actual':raw.toData(),'calculated':weighted,'grade':policy.grade(weighted),
        'components':{for(final e in c.entries)e.key:e.value.toData()}});
    }
    final percent=(calculated/rows.length*100).round()/100;
    return {'serial':dmcSerial(cycleId,classId,s.id),'cycleId':cycleId,'classId':classId,'className':className,'studentId':s.id,
      'studentName':s.name,'guardianName':s.guardian,'rollNo':s.roll,'title':title,'academicYear':year,'policyId':policyId,
      'policy':policy.toData(),'periodStart':start,'periodEnd':end,'subjects':rows,'actualTotal':actual,'actualMaximum':maximum,
      'calculatedTotal':calculated,'calculatedMaximum':rows.length*100,'percentage':percent,'grade':policy.grade(percent)};
  }
}
class GradePolicyRepository{
  GradePolicyRepository({FirebaseFirestore? db,FirebaseAuth? auth,this.tenant}):_db=db??FirebaseFirestore.instance,auth=auth??FirebaseAuth.instance;
  final SchoolTenantScope? tenant;
  final FirebaseFirestore _db;final FirebaseAuth auth;
  FirebaseFirestore get db=>tenant==null?_db:throw StateError('Legacy grade database unavailable for registered schools.');
  CollectionReference<Map<String,dynamic>> collection(String name)=>tenant?.collection(name)??_db.collection(name);
  void checkSession(){if(tenant!=null&&(!SchoolTenantScope.examsEnabled||!SchoolTenantScope.dmcEnabled||uid!=tenant!.uid))throw StateError('School grade access unavailable.');}
  Future<Map<String,dynamic>> request(String action,Map<String,dynamic> data)async{
    checkSession();
    final result=await SchoolAdminClient().request(action,data,tenant?.schoolId);
    checkSession();return result;
  }
  static const server=GetOptions(source:Source.server);
  String get uid=>auth.currentUser?.uid??(throw StateError('Sign in again.'));
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> list(Query<Map<String,dynamic>> q,{int cap=1000})async{
    checkSession();
    final result=(await q.limit(cap+1).get(server).timeout(const Duration(seconds:30))).docs;
    checkSession();
    if(result.length>cap)throw StateError('Too many records for this operation. Narrow the scope.');
    return result;
  }
  Future<List<SchoolClass>> classes()async=>(await list(collection('classes'))).map(SchoolClass.fromSnapshot).where((c)=>c.active).toList()..sort((a,b)=>a.label.compareTo(b.label));
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> policies()=>list(collection('grade_policies'));
  Future<Map<String,dynamic>?> assigned(String klass)async=>(await collection('grade_class_policies').doc(klass).get(server).timeout(const Duration(seconds:30))).data();
  Future<Map<String,Map<String,dynamic>>> assignments()async=>{for(final d in await list(collection('grade_class_policies')))d.id:d.data()};
  Future<void> create(GradePolicy policy,List<String> classes)async{
    final error=policy.problem;if(error!=null)throw ArgumentError(error);
    if(classes.length>100)throw StateError('Assign up to 100 classes at a time.');
    final ref=collection('grade_policies').doc();
    if(tenant!=null){await request('gradeCreate',{'policyId':ref.id,'policy':policy.toData(),'classes':classes.toSet().toList()});return;}
    await ref.set({'policy':policy.toData(),'createdBy':uid,'createdAt':FieldValue.serverTimestamp()});
    if(classes.isNotEmpty)await assign(ref.id,policy,classes);
  }
  Map<String,dynamic> _assignment(String id,GradePolicy policy)=>{'policyId':id,'policy':policy.toData(),'assignedBy':uid,'assignedAt':FieldValue.serverTimestamp()};
  Future<void> assign(String policyId,GradePolicy policy,List<String> classes)async{
    if(classes.isEmpty||classes.length>100)throw ArgumentError('Select 1–100 classes.');
    final ids=classes.toSet().toList();
    if(tenant!=null){await request('gradeAssign',{'policyId':policyId,'classes':ids});return;}
    for(var i=0;i<ids.length;i+=5){
      final batch=db.batch();
      for(final id in ids.skip(i).take(5))batch.set(collection('grade_class_policies').doc(id),_assignment(policyId,policy));
      await batch.commit();
    }
  }
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> cycles()=>list(collection('exam_term_cycles').where('status',isEqualTo:'closed'));
  Future<Map<String,dynamic>> manualScores(String cycle,String klass,String student)async=>
    gradeMap((await collection('dmc_component_scores').doc(dmcDocumentId(cycle,klass,student)).get(server)).data()?['scores']);
  Future<void> saveManual(DmcContext ctx,String student,Map<String,dynamic> scores)async{
    if(tenant!=null){await request('gradeSaveManual',{'cycleId':ctx.cycleId,'classId':ctx.classId,'studentId':student,'policyId':ctx.policyId,'start':ctx.start,'end':ctx.end,'scores':scores,'expected':ctx.manual[student]??{}});return;}
    final id=dmcDocumentId(ctx.cycleId,ctx.classId,student);
    await db.runTransaction((tx)async{
      final issued=await tx.get(collection('dmc_cards').doc(id));
      if(issued.exists)throw StateError('DMC already issued. Historical scores are locked.');
      final previous=await tx.get(collection('dmc_component_scores').doc(id));
      final old=previous.data();
      final samePeriod=old?['policyId']==ctx.policyId&&old?['periodStart']==ctx.start&&old?['periodEnd']==ctx.end;
      if(!sameExamDraftValue(samePeriod?gradeMap(old?['scores']):<String,dynamic>{},ctx.manual[student]??{}))throw StateError('Activity marks changed. Reload the preview.');
      tx.set(collection('dmc_component_scores').doc(id),{'cycleId':ctx.cycleId,'classId':ctx.classId,'studentId':student,'scores':scores,'policyId':ctx.policyId,'periodStart':ctx.start,'periodEnd':ctx.end,'updatedBy':uid,'updatedAt':FieldValue.serverTimestamp()});
    });
  }
  Future<DmcContext> load({required String cycleId,required String classId,required String className,required String start,required String end})async{
    checkSession();
    if(DateTime.tryParse(start)==null||DateTime.tryParse(end)==null||start.compareTo(end)>0)throw ArgumentError('Choose a valid activity period.');
    final cycle=(await collection('exam_term_cycles').doc(cycleId).get(server)).data();
    if(cycle==null||cycle['status']!='closed'||!examStrings(cycle['classIds']).contains(classId))throw StateError('Select a declared and closed term for this class.');
    if(end.compareTo(gradeText(cycle['endDate']))>0)throw StateError('Activity period cannot extend beyond the selected examination.');
    final assignment=await assigned(classId);
    // Already issued cards are always reprintable with their frozen policy,
    // even if the currently assigned policy has changed.
    final existing=await list(tenant==null?collection('dmc_cards').where('cycleId',isEqualTo:cycleId):collection('dmc_cards').where('cycleId',isEqualTo:cycleId).where('classId',isEqualTo:classId));
    final cards={for(final d in existing.where((d)=>d.data()['classId']==classId))gradeText(d.data()['studentId']):d.data()};
    if(assignment==null)throw StateError('Assign a Grade Policy to this class first.');
    final policy=GradePolicy.fromData(gradeMap(assignment['policy'])),policyId=gradeText(assignment['policyId']);
    final papers=await list(collection('examinations').where('classId',isEqualTo:classId),cap:500);
    final selected=papers.where((d)=>d.data()['cycleId']==cycleId).toList();
    if(tenant!=null){final planned=gradeMap(cycle['slots']).entries.where((e)=>e.key.startsWith(classId+'__')).map((e)=>e.value).toSet();if(planned.isEmpty||planned.length!=selected.length||selected.any((p)=>!planned.contains(p.id)))throw StateError('Incomplete closed examination papers.');}
    if(selected.isEmpty||selected.any((d)=>d.data()['resultStatus']!='released'))throw StateError('Every examination paper must have released results.');
    final rosterMap=gradeMap(selected.first.data()['rosterSnapshot']);
    final roster=rosterMap.entries.map((e){
      final d=gradeMap(e.value);
      return DmcRosterStudent(e.key,gradeText(d['fullName']),gradeText(d['guardianName']),gradeText(d['rollNo']));
    }).toList()..sort((a,b)=>a.name.compareTo(b.name));
    if(roster.isEmpty)throw StateError('The selected examination has no locked student roster.');
    if(selected.any((d){final ids=gradeMap(d.data()['rosterSnapshot']).keys.toSet();return ids.length!=rosterMap.length||!ids.containsAll(rosterMap.keys);}))throw StateError('The paper rosters are inconsistent; review the examination.');
    if(tenant==null&&roster.any((s)=>s.guardian.isEmpty)){
      final names=await list(collection('class_rosters').doc(classId).collection('students'));
      final guardians={for(final d in names)d.id:gradeText(d.data()['guardianName'])};
      for(var i=0;i<roster.length;i++){
        final s=roster[i];if(s.guardian.isEmpty&&guardians.containsKey(s.id))roster[i]=DmcRosterStudent(s.id,s.name,guardians[s.id]!,s.roll);
      }
    }
    String subjectId(Map<String,dynamic> d)=>gradeText(d['subject']).trim().toLowerCase();
    final subjectMap=<String,DmcSubject>{for(final d in selected)subjectId(d.data()):DmcSubject(subjectId(d.data()),gradeText(d.data()['subject']))};
    final subjects=subjectMap.values.toList()..sort((a,b)=>a.name.compareTo(b.name));
    if(subjects.isEmpty||subjects.length>24)throw StateError('DMC supports 1–24 examination subjects per card.');
    final scores=<String,Map<String,Map<String,GradeScore>>>{};
    final rosterIds=roster.map((s)=>s.id).toSet();
    var reads=0;
    Future<void> collect(String component,List<QueryDocumentSnapshot<Map<String,dynamic>>> source)async{
      final sums=<String,Map<String,({double obtained,double maximum,int count})>>{};
      final expected=<String,int>{};
      for(final paper in source){
        final d=paper.data(),subject=subjectId(d);
        if(!subjectMap.containsKey(subject))continue;
        expected.update(subject,(n)=>n+1,ifAbsent:()=>1);
        final max=d['maxMarks'];if(max is! num||max<=0)throw StateError('Invalid maximum marks in '+paper.id);
        final marks=await list(paper.reference.collection('marks'));
        reads+=marks.length;if(reads>18000)throw StateError('Result read limit exceeded. Use a smaller class or reporting period.');
        for(final mark in marks){
          if(!rosterIds.contains(mark.id))continue;
          final value=mark.data()['score'];
          if(value is! num||!value.isFinite||value<0||value>max)continue;
          final row=sums.putIfAbsent(mark.id,()=>{});
          final old=row[subject];
          row[subject]=(obtained:(old?.obtained??0)+value.toDouble(),maximum:(old?.maximum??0)+max.toDouble(),count:(old?.count??0)+1);
        }
      }
      for(final e in sums.entries){for(final s in e.value.entries){
        if(s.value.count!=expected[s.key])continue;
        scores.putIfAbsent(e.key,()=>{}).putIfAbsent(s.key,()=>{})[component]=GradeScore(s.value.obtained,s.value.maximum);
      }}
    }
    if(roster.every((s)=>cards.containsKey(s.id)))return DmcContext(cycleId:cycleId,classId:classId,className:className,title:gradeText(cycle['title']),year:cycle['academicYear'] is int?gradeText(cycle['academicYear'])+'–'+((cycle['academicYear'] as int)+1).toString():gradeText(cycle['academicYear']),policyId:policyId,policy:policy,start:start,end:end,roster:roster,subjects:subjects,scores:{},manual:{},cards:cards);
    await collect('term',selected);
    for(final k in ['first','mid','final']){
      if(policy.weights[k]==0)continue;
      final year=cycle['academicYear'];if(year is! int)throw StateError('Invalid academic year.');
      final termId=termCycleId(year,{'first':'First Term','mid':'Mid Term','final':'Final Term'}[k]!);
      final term=(await collection('exam_term_cycles').doc(termId).get(server)).data();
      if(term==null||term['status']!='closed'||gradeText(term['endDate']).compareTo(gradeText(cycle['endDate']))>0)continue;
      final list=papers.where((d)=>d.data()['cycleId']==termId).toList();
      if(list.isNotEmpty&&list.every((d)=>d.data()['resultStatus']=='released'))await collect(k,list);
    }
    if(policy.weights['tests']!>0){
      final tests=papers.where((d){final p=d.data(),date=gradeText(p['examDate']);return p['kind']=='test'&&p['resultStatus']=='released'&&p['active']!=false&&date.compareTo(start)>=0&&date.compareTo(end)<=0;}).toList();
      await collect('tests',tests);
    }
    if(policy.weights['attendance']!>0){
      final days=(await list(collection('attendance_days').where('classId',isEqualTo:classId),cap:1000)).where((d){
        final date=gradeText(d.data()['date']);return date.compareTo(start)>=0&&date.compareTo(end)<=0;
      });
      final counts=<String,({int attended,int marked})>{};
      for(final day in days){
        final marks=await list(day.reference.collection('marks'));
        reads+=marks.length;if(reads>18000)throw StateError('Attendance read limit exceeded. Narrow the activity period.');
        for(final mark in marks){
          final status=gradeText(mark.data()['status']);
          if(!rosterIds.contains(mark.id)||!['present','late','absent','leave'].contains(status))continue;
          final old=counts[mark.id];
          counts[mark.id]=(attended:(old?.attended??0)+(['present','late'].contains(status)?1:0),marked:(old?.marked??0)+1);
        }
      }
      for(final s in counts.entries){for(final sub in subjects){
        scores.putIfAbsent(s.key,()=>{}).putIfAbsent(sub.id,()=>{})['attendance']=GradeScore(s.value.attended.toDouble(),s.value.marked.toDouble());
      }}
    }
    final work=(tenant!=null&&!['homework','assignment','activities'].any((k)=>policy.weights[k]!>0)?<QueryDocumentSnapshot<Map<String,dynamic>>>[]:await list(collection('classwork').where('classId',isEqualTo:classId),cap:2000)).where((d){
      final v=d.data(),date=gradeText(v['dueDate']);return v['active']!=false&&date.compareTo(start)>=0&&date.compareTo(end)<=0;
    }).toList();
    for(final pair in [('homework','homework'),('assignment','assignment'),('activities','activity')]){
      if(policy.weights[pair.$1]==0)continue;
      final expected=<String,int>{},sums=<String,Map<String,({double obtained,double maximum,int count})>>{};
      for(final w in work.where((w)=>w.data()['kind']==pair.$2)){
        final subject=subjectId(w.data());if(!subjectMap.containsKey(subject))continue;
        final config=(await w.reference.collection('grade_settings').doc('current').get(server)).data();
        if(config==null)continue; // ungraded homework remains instructional only
        expected.update(subject,(n)=>n+1,ifAbsent:()=>1);
        final gradeRows=await list(w.reference.collection('grade_scores'));
        if(tenant!=null){reads+=gradeRows.length;if(reads>18000)throw StateError('Result read limit exceeded. Narrow the activity period.');}
        for(final m in gradeRows){
          if(!rosterIds.contains(m.id))continue;
          final value=m.data(),score=GradeScore.parse({'obtained':value['score'],'maximum':value['maximum']});
          if(score==null||score.maximum!=config['maximum'])continue;
          final row=sums.putIfAbsent(m.id,()=>{}),old=row[subject];
          row[subject]=(obtained:(old?.obtained??0)+score.obtained,maximum:(old?.maximum??0)+score.maximum,count:(old?.count??0)+1);
        }
      }
      for(final id in rosterIds){for(final entry in expected.entries){
        final s=sums[id]?[entry.key],row=scores.putIfAbsent(id,()=>{}).putIfAbsent(entry.key,()=>{});
        if(s==null||s.count!=entry.value){row['missing_'+pair.$1]=const GradeScore(0,0);}else{row[pair.$1]=GradeScore(s.obtained,s.maximum);}
      }}
    }
    final manualDocs=await list(tenant==null?collection('dmc_component_scores').where('cycleId',isEqualTo:cycleId):collection('dmc_component_scores').where('cycleId',isEqualTo:cycleId).where('classId',isEqualTo:classId));
    final manual={for(final d in manualDocs.where((d)=>d.data()['classId']==classId&&d.data()['policyId']==policyId&&d.data()['periodStart']==start&&d.data()['periodEnd']==end))gradeText(d.data()['studentId']):gradeMap(d.data()['scores'])};
    return DmcContext(cycleId:cycleId,classId:classId,className:className,title:gradeText(cycle['title']),year:cycle['academicYear'] is int?gradeText(cycle['academicYear'])+'–'+((cycle['academicYear'] as int)+1).toString():gradeText(cycle['academicYear']),
      policyId:policyId,policy:policy,start:start,end:end,roster:roster,subjects:subjects,scores:scores,manual:manual,cards:cards);
  }
  Future<Map<String,dynamic>> issue(DmcContext ctx,DmcRosterStudent student)async{
    final existing=ctx.cards[student.id];
    if(tenant==null&&existing!=null&&existing['classPosition']!=null&&existing['schoolPosition']!=null&&gradeText(existing['photoPath']).isNotEmpty)return existing;
    final result=await request('issueDmc',{
      'cycleId':ctx.cycleId,'classId':ctx.classId,'studentId':student.id,
      'policyId':existing?['policyId']??ctx.policyId,'start':existing?['periodStart']??ctx.start,'end':existing?['periodEnd']??ctx.end,
      if(existing==null)'preview':ctx.snapshot(student),
    });
    final card=gradeMap(result['card']);
    if(card['studentId']!=student.id||card['cycleId']!=ctx.cycleId||card['classId']!=ctx.classId||card['serial'] is! String||card['subjects'] is! List){
      throw StateError('Administration Worker did not return a valid issued certificate. Reload the preview and verify the Worker deployment.');
    }
    return card;
  }
}
