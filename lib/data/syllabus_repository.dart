import 'analytics_period.dart';
import 'school_tenant_scope.dart';
import 'school_admin_client.dart';
import 'dashboard_live_cache.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'school_repository.dart';
import 'class_subject_repository.dart';
import 'staff_repository.dart';
import 'school_user_service.dart';

typedef SyllabusData = Map<String,dynamic>;
typedef SyllabusRecord = DocumentSnapshot<SyllabusData>;
List<SyllabusData> syllabusRows(dynamic value) => value is List
    ? value.whereType<Map>().map((m)=>Map<String,dynamic>.from(m)).toList() : [];
String syllabusText(dynamic value)=>value?.toString()??'';
String syllabusDate(DateTime d)=>d.toIso8601String().substring(0,10);
String syllabusYearKey(dynamic value)=>syllabusText(value).trim().replaceAll('–','-').replaceAll(RegExp(r'\s+'),'');
List<SyllabusData> syllabusCopyTopics(dynamic source)=>syllabusRows(source).map((t)=>{...t,'due':'','term':''}).toList();
Set<String> syllabusDueTopicIds(List<SyllabusData> topics,String date)=>
    topics.where((t)=>syllabusText(t['due']).isNotEmpty&&syllabusText(t['due']).compareTo(date)<=0)
      .map((t)=>syllabusText(t['id'])).where((id)=>id.isNotEmpty).toSet();
String syllabusCoverageText(String year,List<SyllabusData> topics,Set<String> ids){
  final selected=topics.where((t)=>ids.contains(t['id'])).toList();
  if(selected.isEmpty)return '';
  return year+'\n'+selected.map((t)=>syllabusText(t['chapter'])+' — '+syllabusText(t['topic'])).join('\n');
}

Map<String,int> syllabusPartial(dynamic v)=>v is Map?{for(final e in v.entries)if(e.value is int)e.key.toString():(e.value as int).clamp(0,100).toInt()}:<String,int>{};
double syllabusCompletion(List<SyllabusData> topics,Set<String> done,{Map<String,int> partial=const {}}){
  int total=0;double complete=0;
  for(final t in topics){
    final p=t['periods'];final weight=p is int&&p>0?p:1;
    total+=weight;if(done.contains(t['id'])){complete+=weight;}else{complete+=weight*((partial[syllabusText(t['id'])]??0).clamp(0,100)/100);}
  }
  return total==0?0:complete/total;
}

String? validateSyllabusYear(SyllabusData candidate,Iterable<SyllabusData> others){
  final name=syllabusYearKey(candidate['title']);
  final first=syllabusText(candidate['start']),last=syllabusText(candidate['end']);
  final start=DateTime.tryParse(first),end=DateTime.tryParse(last);
  if(name.isEmpty||start==null||end==null||syllabusDate(start)!=first||syllabusDate(end)!=last||!end.isAfter(start))return 'Enter a valid academic year name and dates.';
  for(final old in others){
    if(syllabusYearKey(old['title']).toLowerCase()==name.toLowerCase())return 'This academic year already exists.';
    if(first.compareTo(syllabusText(old['end']))<=0&&last.compareTo(syllabusText(old['start']))>=0)return 'Academic year overlaps '+syllabusText(old['title'])+'.';
    if(candidate['status']=='active'&&old['status']=='active')return 'Archive the current active year before activating another.';
  }
  return null;
}

class SyllabusRepository{
  SyllabusRepository({FirebaseFirestore? db,FirebaseAuth? auth,this.dashboardCache,this.tenant}):
    _db=db??FirebaseFirestore.instance,auth=auth??FirebaseAuth.instance;
  final FirebaseFirestore _db;final FirebaseAuth auth;
  final SchoolTenantScope? tenant;
  FirebaseFirestore get db=>tenant==null?_db:throw StateError('Legacy academic database unavailable for registered schools.');
  CollectionReference<SyllabusData> collection(String name)=>tenant?.collection(name)??_db.collection(name);
  String newId()=>collection('syllabus_topic_ids').doc().id;
  static String? version(dynamic v){
    if(v is String)return v;
    if(v is! Timestamp)return null;
    final second=DateTime.fromMillisecondsSinceEpoch(v.seconds*1000,isUtc:true).toIso8601String().split('.').first;
    return '$second.${v.nanoseconds.toString().padLeft(9,'0')}Z';
  }
  Future<SyllabusData> _request(String action,SyllabusData data)async{
    final t=tenant!;
    if(!SchoolTenantScope.academicEnabled||auth.currentUser?.uid!=t.uid)throw StateError('School academic access unavailable.');
    final result=await SchoolAdminClient().request(action,data,t.schoolId);
    if(auth.currentUser?.uid!=t.uid)throw StateError('School session changed.');
    return result;
  }
  Future<SyllabusData> timetableRequest(String action,SyllabusData data){
    if(tenant==null||!SchoolTenantScope.timetableEnabled||!action.startsWith('timetable'))throw StateError('School timetable access unavailable.');
    return _request(action,data);
  }
  SyllabusData _planKeys(DocumentReference<SyllabusData> ref){
    final p=ref.path.split('/'),t=tenant!;
    if(p.length!=8||p[0]!='schools'||p[1]!=t.schoolId||p[2]!='syllabus_classes'||p[4]!='years'||p[6]!='plans')throw StateError('Invalid school curriculum reference.');
    return {'classId':p[3],'yearId':p[5],'subjectId':p[7]};
  }
  Future<void> recordTopicResult(DocumentReference<SyllabusData> plan,SyllabusData data)async{
    if(tenant!=null){if(!SchoolTenantScope.performanceEnabled)throw StateError('Topic performance unavailable.');await _request('academicRecordTopicResult',{..._planKeys(plan),'value':data});return;}
    final id=syllabusText(data['topicId'])+'__'+syllabusText(data['studentId'])+'__'+syllabusText(data['date']);
    await db.runTransaction((tx)async{final target=plan.collection('topic_results').doc(id);if((await tx.get(target)).exists)throw StateError('A topic observation for this student and date already exists.');tx.set(target,{...data,'createdBy':uid,'createdAt':FieldValue.serverTimestamp()});});
  }
  final DashboardLiveCache? dashboardCache;
  static const server=GetOptions(source:Source.server);
  String get uid=>auth.currentUser?.uid??(throw StateError('Sign in again.'));
  void _checkTenant(){if(tenant!=null&&auth.currentUser?.uid!=tenant!.uid)throw StateError('School session changed.');}
  Future<List<QueryDocumentSnapshot<SyllabusData>>> list(Query<SyllabusData> q)async{
    _checkTenant();final result=await q.get(server).timeout(const Duration(seconds:20));_checkTenant();if(tenant!=null&&(result.metadata.isFromCache||result.metadata.hasPendingWrites||result.docs.any((d)=>!d.reference.path.startsWith('schools/${tenant!.schoolId}/'))))throw StateError('School records could not be verified.');return result.docs;
  }
  Future<SyllabusRecord> get(DocumentReference<SyllabusData> ref)async{
    _checkTenant();if(tenant!=null&&!ref.path.startsWith('schools/${tenant!.schoolId}/'))throw StateError('Invalid school reference.');final result=await ref.get(server).timeout(const Duration(seconds:20));_checkTenant();if(tenant!=null&&(result.metadata.isFromCache||result.metadata.hasPendingWrites))throw StateError('School records could not be verified.');return result;
  }
  CollectionReference<SyllabusData> get years=>collection('academic_years');
  CollectionReference<SyllabusData> plans(String c,String y)=>
    collection('syllabus_classes').doc(c).collection('years').doc(y).collection('plans');
  Future<List<SchoolClass>> classes()async=>(await list(collection('classes'))).map(SchoolClass.fromSnapshot).toList();
  Future<List<ClassSubject>> subjects(String c)async=>
    (await list(collection('classes').doc(c).collection('subjects'))).map(ClassSubject.fromSnapshot).toList();
  Future<List<TeacherAssignment>> assignments(String staffId)async=>
    (await list(collection('teacher_assignments').where('staffId',isEqualTo:staffId)))
      .map(TeacherAssignment.fromSnapshot).where((a)=>a.active&&a.subjectId.isNotEmpty).toList();
  Future<(String,String)> parentPlacement(String studentId)async{
    final d=(await get(db.collection('parent_children').doc(studentId))).data();
    final c=syllabusText(d?['classId']);
    if(c.isEmpty)throw StateError('Ask the owner to sync your child records.');
    await db.collection('syllabus_parent_grants').doc(uid).collection('classes').doc(c)
      .set({'studentId':studentId}).timeout(const Duration(seconds:20));
    return (c,syllabusYearKey(d?['academicYear']));
  }
  Future<String> saveAcademicYear(String? id,SyllabusData value,{dynamic expectedUpdatedAt})async{
    if(tenant!=null){final yearId=id??years.doc().id;await _request('academicSaveYear',{'yearId':yearId,'value':value,'expectedUpdatedAt':version(expectedUpdatedAt)});return yearId;}
    final control=db.collection('academic_year_control').doc('current');
    final initial=await get(control);
    final revision=(initial.data()?['revision'] as int? ?? 0);
    final existing=await list(years);
    final old=existing.where((d)=>d.id==id).firstOrNull;
    if(id!=null&&old==null)throw StateError('Academic year not found.');
    final problem=validateSyllabusYear(value,existing.where((d)=>d.id!=id).map((d)=>d.data()));
    if(problem!=null)throw StateError(problem);
    if(old!=null){
      final data=old.data();
      if(data['status']=='archived')throw StateError('Archived years cannot be changed.');
      if(data['title']!=value['title'])throw StateError('The academic year name is permanent because examination and enrollment history reference it.');
      if(data['start']!=value['start']||data['end']!=value['end']||
        (data['terms'] as List? ?? []).join('\n')!=(value['terms'] as List? ?? []).join('\n')){
        final dates=await list(old.reference.collection('term_dates'));
        final closures=await list(old.reference.collection('closures'));
        if(dates.isNotEmpty||closures.isNotEmpty||(await yearPlans(old.id)).isNotEmpty)throw StateError('Curriculum or dated terms already exist. Keep existing dates and term names.');
      }
    }
    if(value['status']=='archived'){
      final cycles=await list(db.collection('exam_term_cycles'));
      final drafts=await list(db.collection('exam_term_drafts'));
      final year=int.tryParse(syllabusYearKey(value['title']).split('-').first);
      if(cycles.any((d)=>d.data()['academicYear']==year&&d.data()['status']!='closed')||drafts.any((d)=>d.data()['academicYear']==year))throw StateError('Close the examination and resolve saved drafts before archiving.');
    }
    final ref=id==null?years.doc():years.doc(id);
    await db.runTransaction((tx)async{
      final lock=await tx.get(control);
      if((lock.data()?['revision'] as int? ?? 0)!=revision)throw StateError('Another administrator changed the academic calendar. Refresh and retry.');
      final current=await tx.get(ref);
      if(current.data()?['updatedAt']!=old?.data()['updatedAt'])throw StateError('Academic year changed. Refresh and retry.');
      tx.set(ref,{...value,'updatedAt':FieldValue.serverTimestamp()});
      tx.set(control,{'revision':revision+1,'yearId':ref.id,'updatedAt':FieldValue.serverTimestamp()});
    }).timeout(const Duration(seconds:30));
    return ref.id;
  }
  Future<Timestamp?> saveProgress(DocumentReference<SyllabusData> plan,SyllabusData data,Timestamp? expected)async{
    if(tenant!=null){final result=await _request('academicSaveProgress',{..._planKeys(plan),'itemId':newId(),'value':data,'expectedUpdatedAt':version(expected)});return Timestamp(result['seconds'] as int,result['nanoseconds'] as int);}
    final ref=plan.collection('progress').doc('current');
    final history=plan.collection('progress_history').doc();
    await db.runTransaction((tx)async{
      final old=await tx.get(ref);
      if(old.data()?['updatedAt']!=expected)throw StateError('Teaching progress changed on another device. Reload before saving.');
      final current=await tx.get(plan);
      if(!current.exists||current.data()?['published']!=true)throw StateError('This syllabus is not published.');
      final ids=syllabusRows(current.data()?['topics']).map((t)=>syllabusText(t['id'])).toSet();
      final completed=(data['completed'] as List? ?? []).whereType<String>().toSet();
      final partial=syllabusPartial(data['partial']);
      if(!ids.containsAll(completed)||!ids.containsAll(partial.keys))throw StateError('Curriculum changed. Reopen the subject.');
      final next={'completed':completed.toList(),'partial':partial,'note':syllabusText(data['note']),
        'updatedBy':uid,'updatedAt':FieldValue.serverTimestamp(),'historyId':history.id};
      tx.set(ref,next);
      tx.set(history,{'before':old.data()??<String,dynamic>{},'after':next,'createdAt':FieldValue.serverTimestamp(),'createdBy':uid});
    }).timeout(const Duration(seconds:30));
    // Return the exact commit version only if it is still our write.
    final saved=(await get(ref)).data();
    if(saved?['historyId']!=history.id)throw StateError('Progress was saved but has since changed. Reload before editing.');
    return saved?['updatedAt'] as Timestamp?;
  }
  Future<void> save(DocumentReference<SyllabusData> ref,SyllabusData data,{dynamic expectedUpdatedAt})async{
    if(tenant==null){await ref.set({...data,'updatedAt':FieldValue.serverTimestamp()}).timeout(const Duration(seconds:20));return;}
    final p=ref.path.split('/');
    if(p.length==6&&p[0]=='schools'&&p[1]==tenant!.schoolId&&p[2]=='academic_years'&&['term_dates','closures'].contains(p[4])){
      await _request(p[4]=='term_dates'?'academicSaveTerm':'academicSaveClosure',{'yearId':p[3],'itemId':p[5],'value':data,'expectedUpdatedAt':version(expectedUpdatedAt)});return;
    }
    await _request('academicSavePlan',{..._planKeys(ref),'value':data,'expectedUpdatedAt':version(expectedUpdatedAt)});
  }
  Future<void> removeClosure(SyllabusRecord record)async{
    if(tenant==null){await record.reference.delete();return;}
    final p=record.reference.path.split('/');
    if(p.length!=6||p[0]!='schools'||p[1]!=tenant!.schoolId||p[2]!='academic_years'||p[4]!='closures')throw StateError('Invalid closure reference.');
    await _request('academicRemoveClosure',{'yearId':p[3],'itemId':p[5],'expectedUpdatedAt':version(record.data()?['updatedAt'])});
  }
  /// Read the original assessment IDs. Parent reads use the safe timetable
  /// projection, never private examination rosters or other students' marks.
  Future<(List<SyllabusData>,List<String>)> linkedAssessments(SyllabusData plan,SyllabusData year,{required String role,String staffId='',String studentId=''})async{
    if(tenant!=null&&!SchoolTenantScope.classworkEnabled&&!SchoolTenantScope.examsEnabled)return (<SyllabusData>[],['Examinations and classwork are not connected to the school syllabus yet.']);
    final classId=syllabusText(plan['classId']),subject=syllabusText(plan['subject']);
    final first=syllabusText(year['start']),last=syllabusText(year['end']);
    final out=<SyllabusData>[],warnings=<String>[];
    if(role=='parent'){
      try{await db.collection('parent_class_grants').doc(uid).collection('classes').doc(classId).set({'studentId':studentId}).timeout(const Duration(seconds:20));}
      catch(e){return (out,['Examination access is unavailable: '+e.toString()]);}
    }
    Future<void> readSource(Query<SyllabusData> query,bool papers)async{
      try{
        for(final doc in await list(query)){
          final d=doc.data(),date=syllabusText(doc.data()[papers?'examDate':'dueDate']);
          if(d['classId']!=classId||(tenant==null?d['subject']!=subject:d['subjectId']!=plan['subjectId'])||date.compareTo(first)<0||date.compareTo(last)>0)continue;
          if(d['active']==false&&d['resultStatus']!='released')continue;
          out.add({'id':doc.id,'kind':d['kind']??(papers?'term':'assignment'),'title':d['sessionTitle']??d['title'],
            'date':date,'coverage':d['syllabusCoverage']??'','status':d['resultStatus']??'published',
            if(papers)'maxMarks':d['maxMarks']});
        }
      }catch(e){warnings.add((papers?'Examinations':'Classwork')+' could not be loaded: '+e.toString());}
    }
    if(tenant!=null){if(role!='owner')throw StateError('School assessment access unavailable.');if(SchoolTenantScope.classworkEnabled)await readSource(collection('classwork').where('classId',isEqualTo:classId),false);if(SchoolTenantScope.examsEnabled)await readSource(collection('examinations').where('classId',isEqualTo:classId),true);out.sort((a,b)=>syllabusText(a['date']).compareTo(syllabusText(b['date'])));return (out,warnings);}
    final Query<SyllabusData> exams=role=='parent'?db.collection('parent_class_schedules').doc(classId).collection('papers'):
      role=='teacher'?db.collection('examinations').where('staffId',isEqualTo:staffId).where('active',isEqualTo:true):
      db.collection('examinations').where('classId',isEqualTo:classId);
    final Query<SyllabusData> work=role=='teacher'?db.collection('classwork').where('staffId',isEqualTo:staffId):
      db.collection('classwork').where('classId',isEqualTo:classId);
    await Future.wait([readSource(exams,true),readSource(work,false)]);
    out.sort((a,b)=>syllabusText(a['date']).compareTo(syllabusText(b['date'])));
    return (out,warnings);
  }

  Future<(String,List<SyllabusData>)> assessmentTopics(TeacherAssignment assignment,DateTime onDate)async{
    final date=syllabusDate(onDate);
    final matches=(await list(years)).where((y){
      final d=y.data();
      return syllabusText(d['start']).compareTo(date)<=0&&syllabusText(d['end']).compareTo(date)>=0;
    }).toList();
    if(matches.length!=1)throw StateError(matches.isEmpty?'No academic year contains this date.':'Overlapping academic years. Resolve the dates first.');
    final year=matches.single;
    final id=assignment.subjectId.isEmpty?classSubjectId(assignment.subject):assignment.subjectId;
    final d=(await get(plans(assignment.classId,year.id).doc(id))).data();
    if(d==null||d['published']!=true)throw StateError('No published syllabus exists for this subject and year.');
    return (syllabusText(year.data()['title']),syllabusRows(d['topics']));
  }

  Future<List<SyllabusRecord>> yearPlans(String yearId) async {
    final result=<SyllabusRecord>[];
    final all=await classes();
    // Bounded parallelism; no collection-group index or global listener.
    for(var i=0;i<all.length;i+=6){
      final lists=await Future.wait(all.skip(i).take(6).map((c)=>list(plans(c.id,yearId))));
      for(final rows in lists)result.addAll(rows);
    }
    return result;
  }

  /// Permanently clears one year's curriculum, including every known child
  /// collection. The server-side lock survives interruption; a confirmed retry
  /// replaces the token and resumes. Other academic-year data is untouched.
  Future<int> deleteYearSyllabus(String yearId) async {
    if(tenant!=null)throw StateError('Tenant syllabus reset is not enabled.');
    if(uid!=schoolOwnerUid)throw StateError('Only the school owner can delete a syllabus.');
    if(!(await get(years.doc(yearId))).exists)throw StateError('Academic year not found.');
    final lock=years.doc(yearId).collection('syllabus_reset').doc('current');
    final token=db.collection('syllabus_reset_tokens').doc().id;
    await db.runTransaction((tx)async{
      await tx.get(lock);
      tx.set(lock,{'token':token,'startedAt':FieldValue.serverTimestamp()});
    });
    const children=['daily_lesson_plans','lessons','revisions','resources',
      'resource_files','topic_results','progress_history','progress','assessments'];
    // Verify the token in each transaction so an interrupted/older device
    // cannot continue deleting after a different reset takes ownership.
    Future<void> remove(List<DocumentReference<SyllabusData>> refs)async{
      await db.runTransaction((tx)async{
        final current=await tx.get(lock);
        if(current.data()?['token']!=token)throw StateError('Another syllabus reset took over. Reload before continuing.');
        for(final ref in refs){tx.delete(ref);}
      });
    }
    var removed=0;
    while(true){
      // Existing collection-group yearId index also finds plans for classes
      // that no longer appear in the class directory.
      final rows=await list(db.collectionGroup('plans').where('yearId',isEqualTo:yearId).limit(20));
      if(rows.isEmpty)break;
      for(final row in rows){
        final path=row.reference.path.split('/');
        if(path.length!=6||path[0]!='syllabus_classes'||path[2]!='years'||
          path[3]!=yearId||path[4]!='plans'){
          throw StateError('Unexpected syllabus path. Reset paused for safety.');
        }
        // Delete children before their parent so retry can find incomplete
        // plans. Small batches also bound large learning-resource deletions.
        for(final name in children){
          while(true){
            final page=await list(row.reference.collection(name).limit(20));
            if(page.isEmpty)break;
            await remove(page.map((d)=>d.reference).toList());
          }
        }
        await remove([row.reference]);
        removed++;
      }
    }
    await db.runTransaction((tx)async{
      final current=await tx.get(lock);
      if(current.data()?['token']!=token)throw StateError('Another syllabus reset took over.');
      tx.delete(lock);
    });
    return removed;
  }

  Future<(int,int,List<String>)> copyYear(String source,String target,{Set<String>? classIds})async{
    if(source==target)throw ArgumentError('Choose a different source year.');
    final y=(await get(years.doc(target))).data();
    if(y==null||y['status']=='archived')throw StateError('Choose an open destination year.');
    final sourcePlans=await yearPlans(source);
    var copied=0,skipped=0;
    final errors=<String>[];
    for(final record in sourcePlans){
      final data=record.data()!;
      final c=syllabusText(data['classId']);
      if(classIds!=null&&!classIds.contains(c))continue;
      final ref=plans(c,target).doc(record.id);
      try{
        final created=tenant!=null?(await _request('academicCopyPlan',{..._planKeys(ref),'sourceYearId':source}))['copied']==true:await db.runTransaction<bool>((tx)async{
          final old=await tx.get(ref);
          if(old.exists)return false;
          final klass=await tx.get(db.collection('classes').doc(c));
          final subject=await tx.get(db.collection('classes').doc(c).collection('subjects').doc(record.id));
          if(klass.data()?['active']!=true||subject.data()?['active']!=true)return false;
          final topics=syllabusCopyTopics(data['topics']);
          tx.set(ref,{'classId':c,'yearId':target,'subjectId':record.id,
            'subject':subject.data()!['name'],'className':data['className'],
            'book':data['book']??'','topics':topics,'published':false,'updatedAt':FieldValue.serverTimestamp()});
          return true;
        }).timeout(const Duration(seconds:30));
        if(created){copied++;}else{skipped++;}
      }catch(e){errors.add(syllabusText(data['className'])+' / '+syllabusText(data['subject'])+': '+e.toString());}
    }
    return (copied,skipped,errors);
  }

  Future<void> createDailyLesson(DocumentReference<SyllabusData> plan,SyllabusData data)async{
    await _request('academicCreateDailyLesson',{..._planKeys(plan),'itemId':newId(),'value':data});
  }
  Future<void> finishDailyLesson(DocumentReference<SyllabusData> plan,SyllabusRecord row,{required bool completed,String notes=''})async{
    if(row.reference.path!=plan.path+'/daily_lesson_plans/'+row.id)throw StateError('Invalid lesson plan reference.');
    await _request('academicFinishDailyLesson',{..._planKeys(plan),'itemId':row.id,'expectedUpdatedAt':version(row.data()?['updatedAt']),'completed':completed,'notes':notes});
  }
  Future<void> logLesson(DocumentReference<SyllabusData> plan,SyllabusData data)async{
    if(tenant!=null){await _request('academicLogLesson',{..._planKeys(plan),'itemId':newId(),'value':data});return;}
    await plan.collection('lessons').add({...data,'createdBy':uid,'createdAt':FieldValue.serverTimestamp()})
      .timeout(const Duration(seconds:20));
  }

  Future<void> proposeRevision(DocumentReference<SyllabusData> plan,SyllabusData current,
      List<SyllabusData> proposed,String reason)async{
    if(tenant!=null){await _request('academicProposeRevision',{..._planKeys(plan),'itemId':newId(),'expectedUpdatedAt':version(current['updatedAt']),'value':{'after':proposed,'reason':reason}});return;}
    await plan.collection('revisions').add({
      'before':syllabusRows(current['topics']),'after':proposed,'reason':reason,
      'status':'pending','proposedBy':uid,'createdAt':FieldValue.serverTimestamp(),
    }).timeout(const Duration(seconds:20));
  }

  Future<void> decideRevision(DocumentReference<SyllabusData> plan,String revisionId,bool approve)async{
    if(tenant!=null){await _request('academicDecideRevision',{..._planKeys(plan),'itemId':revisionId,'approve':approve});return;}
    final ref=plan.collection('revisions').doc(revisionId);
    await db.runTransaction((tx)async{
      final proposal=(await tx.get(ref)).data();
      final current=(await tx.get(plan)).data();
      if(proposal==null||proposal['status']!='pending'||current==null||current['published']!=true){
        throw StateError('The proposal is no longer pending.');
      }
      // Firestore rules compare the full original topic list as well, so
      // concurrent revisions cannot overwrite each other.
      if(approve){
        tx.update(plan,{'topics':proposal['after'],'lastRevisionId':revisionId,'updatedAt':FieldValue.serverTimestamp()});
      }
      tx.update(ref,{'status':approve?'approved':'rejected','decidedBy':uid,'decidedAt':FieldValue.serverTimestamp()});
    }).timeout(const Duration(seconds:30));
  }

  Future<List<SyllabusData>> analytics(String yearId,{AnalyticsPeriod? period})async{
    final cache=tenant==null?dashboardCache:null;
    final records=cache==null?await yearPlans(yearId):await ()async{
      final classes=await cache.read('academic','classes',db.collection('classes'));
      final result=<SyllabusRecord>[];
      for(var i=0;i<classes.length;i+=6){
        final lists=await Future.wait(classes.skip(i).take(6).map((c)=>cache.read('academic','plans/'+c.id+'/'+yearId,plans(c.id,yearId))));
        for(final list in lists)result.addAll(list);
      }
      return result;
    }();
    final result=<SyllabusData>[];
    for(var i=0;i<records.length;i+=8){
      final rows=await Future.wait(records.skip(i).take(8).map((record)async{
        final d=record.data()!;
        final topics=syllabusRows(d['topics']);
        final published=d['published']==true;
        final progress=published?(cache==null?(await get(record.reference.collection('progress').doc('current'))).data():(await cache.read('academic',record.reference.path+'/progress',record.reference.collection('progress').where(FieldPath.documentId,isEqualTo:'current'))).firstOrNull?.data()):null;
        final done=(progress?['completed'] as List? ?? []).whereType<String>().toSet();
        final today=syllabusDate(DateTime.now());
        var total=0,planned=0;double completed=0,overdue=0;
        final partial=syllabusPartial(progress?['partial']);
        if(published)for(final t in topics){
          final p=t['periods'];final weight=p is int&&p>0?p:1;
          final due=syllabusText(t['due']);
          if(period!=null&&period.scope!=AnalyticsScope.all&&!period.includesDate(due))continue;
          total+=weight;
          final fraction=done.contains(t['id'])?1.0:(partial[syllabusText(t['id'])]??0)/100;
          completed+=weight*fraction;
          if(due.isNotEmpty&&due.compareTo(today)<=0){
            planned+=weight;overdue+=weight*(1-fraction);
          }
        }
        return <String,dynamic>{'class':d['className'],'subject':d['subject'],'published':published,
          'total':total,'completed':completed,'planned':planned,'overdue':overdue};
      }));
      result.addAll(rows);
    }
    return result;
  }

}
