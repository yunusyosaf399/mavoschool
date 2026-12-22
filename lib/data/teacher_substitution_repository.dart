import 'package:cloud_firestore/cloud_firestore.dart';
import 'academic_timetable_repository.dart';
import 'syllabus_repository.dart';
import 'teacher_leave_repository.dart';

bool substitutionOverlap(Map<String,dynamic> a,Map<String,dynamic> b)=>
    (a['startMinute'] as int)<(b['endMinute'] as int)&&
    (b['startMinute'] as int)<(a['endMinute'] as int);

/// Candidate IDs only. Subject suitability is displayed separately; the
/// administrator must confirm availability and suitability before assigning.
List<String> availableSubstitutes({
  required Map<String,dynamic> period,required Iterable<String> teachers,
  required Set<String> absent,required Iterable<Map<String,dynamic>> scheduled,
  required Iterable<Map<String,dynamic>> covers,
})=>teachers.where((id)=>id!=period['staffId']&&!absent.contains(id)&&
  !scheduled.any((p)=>p['staffId']==id&&substitutionOverlap(period,p))&&
  !covers.any((p)=>p['substituteId']==id&&substitutionOverlap(period,p))).toList();

/// Deterministic recommendations only; no assignment is saved until reviewed.
List<SyllabusData> suggestSubstitutions({
  required Iterable<String> teachers,required Set<String> absent,
  required List<SyllabusData> scheduled,required List<SyllabusData> covers,
  required Map<String,Set<String>> subjects,
}){
  final proposed=<SyllabusData>[...covers];
  final additions=<SyllabusData>[];
  final periods=scheduled.where((p)=>absent.contains(p['staffId'])&&!covers.any((c)=>c['periodId']==p['periodId'])).toList()
    ..sort((a,b){final byTime=(a['startMinute'] as int).compareTo(b['startMinute'] as int);
      return byTime==0?syllabusText(a['periodId']).compareTo(syllabusText(b['periodId'])):byTime;});
  int minutes(String id)=>scheduled.where((p)=>p['staffId']==id).fold<int>(0,(n,p)=>n+(p['endMinute'] as int)-(p['startMinute'] as int))
    +proposed.where((p)=>p['substituteId']==id).fold<int>(0,(n,p)=>n+(p['endMinute'] as int)-(p['startMinute'] as int));
  for(final p in periods){
    final subject=syllabusText(p['subject']).trim().toLowerCase();
    // Do not automatically suggest a teacher with no verified subject assignment.
    final ids=availableSubstitutes(period:p,teachers:teachers,absent:absent,scheduled:scheduled,covers:proposed)
      .where((id)=>subjects[id]?.contains(subject)==true).toList()
      ..sort((a,b){final byLoad=minutes(a).compareTo(minutes(b));return byLoad==0?a.compareTo(b):byLoad;});
    if(ids.isEmpty)continue;
    final row=<String,dynamic>{for(final k in ['periodId','staffId','classId','className','subject','startMinute','endMinute'])k:p[k],
      'substituteId':ids.first};
    additions.add(row);proposed.add(row);
  }
  return additions;
}

class TeacherSubstitutionRepository{
  TeacherSubstitutionRepository(this.repo):timetable=AcademicTimetableRepository(repo);
  final SyllabusRepository repo;
  final AcademicTimetableRepository timetable;
  DocumentReference<SyllabusData> day(String year,String date)=>
    repo.years.doc(year).collection('substitution_days').doc(date);
  CollectionReference<SyllabusData> notices(String year)=>
    repo.years.doc(year).collection('substitution_assignments');
  DocumentReference<SyllabusData> _state(String year)=>repo.years.doc(year).collection('timetable_state').doc('current');
  DocumentReference<SyllabusData> _lock(String year,String schedule)=>schedule=='legacy'
    ?repo.years.doc(year).collection('timetable_control').doc('current')
    :repo.years.doc(year).collection('timetable_schedules').doc(schedule).collection('control').doc('current');
  Future<(TimetableSchedule,int,List<SyllabusData>,SyllabusData)> load(String year,DateTime date)async{
    final schedule=await timetable.active(year);
    if(schedule==null)throw StateError('Create an active timetable first.');
    final revision=await timetable.revision(year,schedule:schedule);
    final rows=await timetable.load(year);
    if(await timetable.revision(year,schedule:schedule)!=revision)throw StateError('Timetable changed. Refresh.');
    final saved=(await repo.get(day(year,syllabusDate(date)))).data()??{};
    return (schedule,revision,[for(final row in rows)if(schedule.actualDays(row.data()!).contains(date.weekday)) {...row.data()!,'periodId':row.id}],saved);
  }
  Future<void> save(String year,DateTime date,TimetableSchedule schedule,int timetableRevision,
    int expected,Set<String> absent,List<SyllabusData> covers,{Set<String>? expectedApproved})async{
    if(absent.length>100||covers.length>100)throw StateError('Daily coverage limit is 100.');
    if(repo.tenant!=null){
      if(expectedApproved==null)throw StateError('Refresh approved leave first.');
      await repo.timetableRequest('timetableSaveCoverage',{'yearId':year,'scheduleId':schedule.id,'date':syllabusDate(date),'timetableRevision':timetableRevision,'expectedRevision':expected,'absent':absent.toList(),'covers':covers,'expectedApproved':expectedApproved.toList()});return;
    }
    final account=repo.uid,dateKey=syllabusDate(date),ref=day(year,dateKey);
    await repo.db.runTransaction((tx)async{
      final y=await tx.get(repo.years.doc(year));
      final state=await tx.get(_state(year));
      final lock=await tx.get(_lock(year,schedule.id));
      final old=await tx.get(ref);
      final leave=await tx.get(TeacherLeaveRepository(repo).day(dateKey));
      final approved=TeacherLeaveRepository.approvedIds(leave.data());
      if(expectedApproved!=null&&(approved.length!=expectedApproved.length||!approved.containsAll(expectedApproved)))throw StateError('Approved teacher leave changed. Refresh coverage.');
      final unavailable={...absent,...approved};
      if(repo.uid!=account||y.data()?['status']=='archived'||dateKey.compareTo(syllabusText(y.data()?['start']))<0||
        dateKey.compareTo(syllabusText(y.data()?['end']))>0)throw StateError('Academic year is closed or date is outside the year.');
      if((schedule.id=='legacy'?state.exists:state.data()?['activeId']!=schedule.id)||
        (lock.data()?['revision']??0)!=timetableRevision||(old.data()?['revision']??0)!=expected)
        throw StateError('Timetable or coverage changed. Refresh before saving.');
      final oldCovers=syllabusRows(old.data()?['covers']);
      if(oldCovers.isNotEmpty&&(old.data()?['scheduleId']!=schedule.id||old.data()?['timetableRevision']!=timetableRevision)&&covers.isNotEmpty)
        throw StateError('Timetable changed since these assignments. Clear stale assignments before making a new plan.');
      for(final id in covers.map((c)=>c['substituteId'] as String).toSet()){
        final staff=await tx.get(repo.db.collection('staff').doc(id));
        if(staff.data()?['active']!=true||staff.data()?['roleType']!='teacher')throw StateError('A selected teacher is no longer active.');
      }
      final previous={for(final c in oldCovers)c['periodId'] as String:c};
      final next={for(final c in covers)c['periodId'] as String:c};
      for(final c in covers){
        if(!unavailable.contains(c['staffId'])||unavailable.contains(c['substituteId']))throw StateError('Check absent teachers and substitutes.');
      }
      for(var i=0;i<covers.length;i++){
        for(var j=i+1;j<covers.length;j++){
          if(covers[i]['periodId']==covers[j]['periodId']||(covers[i]['substituteId']==covers[j]['substituteId']&&substitutionOverlap(covers[i],covers[j])))throw StateError('Substitute assignments overlap.');
        }
      }
      tx.set(ref,{'date':dateKey,'scheduleId':schedule.id,'timetableRevision':timetableRevision,
        'revision':expected+1,'absent':absent.toList()..sort(),'covers':covers,'updatedBy':account,'updatedAt':FieldValue.serverTimestamp()});
      for(final id in previous.keys.where((id)=>!next.containsKey(id))){
        tx.delete(notices(year).doc(dateKey+'_'+id));
      }
      for(final entry in next.entries){
        tx.set(notices(year).doc(dateKey+'_'+entry.key),{...entry.value,'date':dateKey,'scheduleId':schedule.id,
          'timetableRevision':timetableRevision,'updatedAt':FieldValue.serverTimestamp()});
      }
    }).timeout(const Duration(seconds:35));
  }
}
