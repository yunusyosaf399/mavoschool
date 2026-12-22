import 'database_usage.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'syllabus_repository.dart';

String timetableClock(int minute)=> (minute~/60).toString().padLeft(2,'0')+':'+(minute%60).toString().padLeft(2,'0');
const timetableDayNames=['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
bool timetableConflict(SyllabusData a,SyllabusData b){
  return a['weekday']==b['weekday']&&(a['classId']==b['classId']||a['staffId']==b['staffId'])&&
    (a['startMinute'] as int)<(b['endMinute'] as int)&&(b['startMinute'] as int)<(a['endMinute'] as int);
}

class TimetableSchedule{
  const TimetableSchedule({required this.id,required this.mode,required this.status,this.days=const {1,2,3,4,5,6},this.fridayEnd=0});
  static const legacy=TimetableSchedule(id:'legacy',mode:'weekly',status:'active');
  final String id,mode,status;
  final Set<int> days;
  final int fridayEnd;
  bool get daily=>mode=='daily';
  String get label=>daily?'Daily timetable':'Weekly timetable';
  String get recurrence=>daily?days.toList().sortedDays.map((d)=>timetableDayNames[d-1]).join(', ')+(days.contains(5)&&fridayEnd>0?' · Friday ends '+timetableClock(fridayEnd):''):'Weekday-specific periods';
  factory TimetableSchedule.fromRecord(SyllabusRecord record){
    final d=record.data()!;
    return TimetableSchedule(id:record.id,mode:d['mode'] as String,status:d['status'] as String,
      days:(d['days'] as List).cast<int>().toSet(),fridayEnd:d['fridayEnd'] as int);
  }
  Map<String,dynamic> fields(String next)=>{'mode':mode,'status':next,'days':days.toList().sortedDays,'fridayEnd':fridayEnd,'updatedAt':FieldValue.serverTimestamp()};
  /// Daily mode stores one canonical template (weekday 1), not seven copies.
  Iterable<int> actualDays(SyllabusData period) sync*{
    if(!daily){yield period['weekday'] as int;return;}
    for(final d in days.toList().sortedDays){
      if(d==5&&fridayEnd>0&&(period['endMinute'] as int)>fridayEnd)continue;
      yield d;
    }
  }
}
extension _SortedDays on List<int>{
  List<int> get sortedDays=>this..sort();
}

class AcademicTimetableRepository{
  AcademicTimetableRepository(this.repo);
  final SyllabusRepository repo;
  DocumentReference<SyllabusData> _year(String year)=>repo.years.doc(year);
  DocumentReference<SyllabusData> _state(String year)=>_year(year).collection('timetable_state').doc('current');
  CollectionReference<SyllabusData> _schedules(String year)=>_year(year).collection('timetable_schedules');
  DocumentReference<SyllabusData> _schedule(String year,String id)=>_schedules(year).doc(id);
  CollectionReference<SyllabusData> entries(String year,{String id='legacy'})=>id=='legacy'?_year(year).collection('timetable'):_schedule(year,id).collection('periods');
  DocumentReference<SyllabusData> _lock(String year,String id)=>id=='legacy'?_year(year).collection('timetable_control').doc('current'):_schedule(year,id).collection('control').doc('current');

  Future<TimetableSchedule?> active(String year)async{
    final state=await repo.get(_state(year));
    if(!state.exists)return TimetableSchedule.legacy;
    final id=syllabusText(state.data()?['activeId']);
    if(id.isEmpty)return null;
    final meta=await repo.get(_schedule(year,id));
    if(!meta.exists||meta.data()?['status']!='active')throw StateError('Timetable changed. Refresh and retry.');
    return TimetableSchedule.fromRecord(meta);
  }
  Future<List<TimetableSchedule>> archives(String year)async{
    final docs=await repo.list(_schedules(year).where('status',isEqualTo:'archived'));
    return docs.map(TimetableSchedule.fromRecord).toList();
  }
  Future<List<SyllabusRecord>> load(String year,{String? staffId,String? classId,TimetableSchedule? archive})async{
    final schedule=archive??await active(year);
    if(schedule==null)return [];
    Query<SyllabusData> q=entries(year,id:schedule.id);
    if(staffId!=null)q=q.where('staffId',isEqualTo:staffId);
    if(classId!=null)q=q.where('classId',isEqualTo:classId);
    final docs=(await repo.list(q)).cast<SyllabusRecord>().toList();
    if(archive==null&&(await active(year))?.id!=schedule.id)throw StateError('Active timetable changed. Refresh.');
    docs.sort((a,b){final x=a.data()!,y=b.data()!;final d=(x['weekday'] as int).compareTo(y['weekday'] as int);return d==0?(x['startMinute'] as int).compareTo(y['startMinute'] as int):d;});
    return docs;
  }

  /// Legacy weekly timetables are left untouched until explicitly archived.
  /// A missing pointer means legacy; an empty pointer means no active schedule.
  Future<void> archive(String year,TimetableSchedule schedule)async{
    if(repo.tenant!=null){await repo.timetableRequest('timetableArchive',{'yearId':year,'scheduleId':schedule.id});return;}
    final state=_state(year),meta=_schedule(year,schedule.id);
    await repo.db.runTransaction((tx)async{
      final pointer=await tx.get(state),current=await tx.get(meta);
      if(schedule.id=='legacy'){
        if(pointer.exists||current.exists)throw StateError('Timetable already changed. Refresh.');
        tx.set(meta,schedule.fields('archived'));
      }else{
        if(pointer.data()?['activeId']!=schedule.id||current.data()?['status']!='active')throw StateError('Timetable already changed. Refresh.');
        tx.update(meta,{'status':'archived','updatedAt':FieldValue.serverTimestamp()});
      }
      tx.set(state,{'activeId':'','updatedAt':FieldValue.serverTimestamp()});
    });
  }

  Future<TimetableSchedule> create(String year,{required String mode,required Set<int> days,required int fridayEnd})async{
    if(!['daily','weekly'].contains(mode)||days.isEmpty||days.any((d)=>d<1||d>7)||fridayEnd<0||fridayEnd>1440)throw ArgumentError('Choose valid timetable settings.');
    if(repo.tenant!=null){
      final id=_schedules(year).doc().id;
      await repo.timetableRequest('timetableCreate',{'yearId':year,'scheduleId':id,'value':{'mode':mode,'days':days.toList().sortedDays,'fridayEnd':fridayEnd}});
      return TimetableSchedule(id:id,mode:mode,status:'active',days:days,fridayEnd:fridayEnd);
    }
    // Initialize an empty legacy timetable only; populated legacy schedules
    // require explicit archive confirmation before another mode is created.
    final previous=await active(year);
    if(previous?.id=='legacy'){
      if((await load(year)).isNotEmpty)throw StateError('Archive the existing weekly timetable first.');
      // Check the legacy revision in the archive transaction to avoid hiding
      // periods added concurrently after the empty query.
      final state=_state(year),meta=_schedule(year,'legacy'),lock=_lock(year,'legacy');
      final revision=await repo.get(lock);
      if((await load(year)).isNotEmpty)throw StateError('Archive the existing weekly timetable first.');
      await repo.db.runTransaction((tx)async{
        final pointer=await tx.get(state),current=await tx.get(meta),version=await tx.get(lock);
        if(pointer.exists||current.exists||version.data()?['revision']!=revision.data()?['revision'])throw StateError('Timetable changed. Refresh.');
        tx.set(meta,TimetableSchedule.legacy.fields('archived'));
        tx.set(state,{'activeId':'','updatedAt':FieldValue.serverTimestamp()});
      });
    }else if(previous!=null){
      throw StateError('Archive the active timetable before creating a new one.');
    }
    final meta=_schedules(year).doc();
    final schedule=TimetableSchedule(id:meta.id,mode:mode,status:'active',days:days,fridayEnd:fridayEnd);
    await repo.db.runTransaction((tx)async{
      final state=await tx.get(_state(year));
      if(!state.exists||state.data()?['activeId']!='')throw StateError('Another timetable is active. Refresh.');
      tx.set(meta,schedule.fields('active'));
      tx.set(_state(year),{'activeId':meta.id,'updatedAt':FieldValue.serverTimestamp()});
    });
    return schedule;
  }

  /// Delete only archived timetable periods, not students, academic records
  /// or other schedules. Keep a tiny deleted tombstone for audit and retry.
  Future<int> deleteArchived(String year,TimetableSchedule schedule,{void Function(int)? onDeleted})async{
    if(repo.tenant!=null)throw StateError('Permanent timetable deletion is not enabled for registered schools.');
    final meta=_schedule(year,schedule.id);
    final record=await repo.get(meta);
    if(!['archived','deleted'].contains(record.data()?['status']))throw StateError('Archive the timetable before deletion.');
    int deleted=0;
    while(true){
      final docs=await repo.list(entries(year,id:schedule.id).limit(100));
      if(docs.isEmpty)break;
      final batch=repo.db.batch();
      for(final d in docs)batch.delete(d.reference);
      await batch.commit();
      DatabaseUsage.instance.record('Timetable',deletes:docs.length);
      deleted+=docs.length;onDeleted?.call(deleted);
    }
    await meta.update({'status':'deleted','updatedAt':FieldValue.serverTimestamp()});
    DatabaseUsage.instance.record('Timetable',writes:1);
    return deleted;
  }

  Future<void> _ensureActive(Transaction tx,String year,TimetableSchedule schedule)async{
    final state=await tx.get(_state(year));
    if(schedule.id=='legacy'?state.exists:state.data()?['activeId']!=schedule.id)throw StateError('Active timetable changed. Refresh.');
  }
  void _validateEntry(TimetableSchedule schedule,SyllabusData value){
    final day=value['weekday'],start=value['startMinute'],end=value['endMinute'];
    if(day is! int||day<1||day>7||(schedule.daily&&day!=1)||start is! int||end is! int||start<0||end>1440||start>=end)throw ArgumentError('Invalid timetable period.');
    if(schedule.daily&&schedule.actualDays(value).isEmpty)throw ArgumentError('Period does not fit any selected working day.');
  }
  Future<TimetableSchedule> _requireActive(String year,TimetableSchedule? expected)async{
    final schedule=await active(year);
    if(schedule==null||expected!=null&&expected.id!=schedule.id)throw StateError('Active timetable changed. Refresh.');
    return schedule;
  }
  Future<void> save(String year,SyllabusData value,{SyllabusRecord? original,TimetableSchedule? schedule})async{
    final active=await _requireActive(year,schedule);
    _validateEntry(active,value);
    if(repo.tenant!=null){
      final ref=original?.reference??entries(year,id:active.id).doc();
      if(ref.parent.path!=entries(year,id:active.id).path)throw StateError('Period belongs to another timetable.');
      await repo.timetableRequest('timetableSave',{'yearId':year,'scheduleId':active.id,'itemId':ref.id,'expectedUpdatedAt':SyllabusRepository.version(original?.data()?['updatedAt']),'value':value});return;
    }
    final lock=_lock(year,active.id);
    final rev=(await repo.get(lock)).data()?['revision'] as int? ?? 0;
    final existing=await load(year);
    if(existing.any((d)=>d.id!=original?.id&&timetableConflict(d.data()!,value)))throw StateError('Class or teacher already has an overlapping period.');
    final ref=original?.reference??entries(year,id:active.id).doc();
    if(ref.parent.path!=entries(year,id:active.id).path)throw StateError('Period belongs to another timetable.');
    await repo.db.runTransaction((tx)async{
      await _ensureActive(tx,year,active);
      final v=await tx.get(lock),old=await tx.get(ref);
      if((v.data()?['revision'] as int? ?? 0)!=rev||old.data()?['updatedAt']!=original?.data()?['updatedAt'])throw StateError('Timetable changed. Refresh and try again.');
      tx.set(ref,{...value,'updatedAt':FieldValue.serverTimestamp()});
      tx.set(lock,{'revision':rev+1,'entryId':ref.id,'updatedAt':FieldValue.serverTimestamp()});
    }).timeout(const Duration(seconds:30));
  }

  Future<int> revision(String year,{TimetableSchedule? schedule})async{
    final active=await _requireActive(year,schedule);
    return (await repo.get(_lock(year,active.id))).data()?['revision'] as int? ?? 0;
  }
  Future<int> addDraft(String year,List<SyllabusData> additions,{
    required int expectedRevision,TimetableSchedule? schedule,void Function(int)? onSaved,
  })async{
    final active=await _requireActive(year,schedule);
    if(repo.tenant!=null){
      if(additions.isEmpty)return 0;
      // Each bounded batch is atomic; a conflict stops subsequent batches.
      var saved=0;
      for(var i=0;i<additions.length;i+=200){
        final batch=additions.skip(i).take(200).toList();
        final result=await repo.timetableRequest('timetableAddDraft',{'yearId':year,'scheduleId':active.id,'expectedRevision':expectedRevision+saved,'entries':[for(final value in batch){'id':entries(year,id:active.id).doc().id,'value':value}]});
        saved+=result['saved'] as int;onSaved?.call(saved);
      }
      return saved;
    }
    final lock=_lock(year,active.id);
    if(await revision(year,schedule:active)!=expectedRevision)throw StateError('Timetable changed. Refresh and generate a new preview.');
    final existing=(await load(year)).map((d)=>d.data()!).toList();
    if(await revision(year,schedule:active)!=expectedRevision)throw StateError('Timetable changed. Refresh and generate a new preview.');
    final checked=<SyllabusData>[];
    for(final value in additions){
      _validateEntry(active,value);
      if(existing.any((r)=>timetableConflict(r,value))||checked.any((r)=>timetableConflict(r,value)))throw StateError('Draft contains overlapping periods. Refresh and generate again.');
      checked.add(value);
    }
    int saved=0;
    for(final value in checked){
      final ref=entries(year,id:active.id).doc();
      await repo.db.runTransaction((tx)async{
        await _ensureActive(tx,year,active);
        final v=await tx.get(lock);
        final actual=v.data()?['revision'] as int? ?? 0;
        if(actual!=expectedRevision+saved)throw StateError('Timetable changed during publishing. Refresh before continuing.');
        tx.set(ref,{...value,'updatedAt':FieldValue.serverTimestamp()});
        tx.set(lock,{'revision':actual+1,'entryId':ref.id,'updatedAt':FieldValue.serverTimestamp()});
      });
      saved++;
      onSaved?.call(saved);
    }
    return saved;
  }

  Future<void> remove(String year,SyllabusRecord original,{TimetableSchedule? schedule})async{
    final active=await _requireActive(year,schedule);
    if(original.reference.parent.path!=entries(year,id:active.id).path)throw StateError('Period belongs to another timetable.');
    if(repo.tenant!=null){await repo.timetableRequest('timetableRemove',{'yearId':year,'scheduleId':active.id,'itemId':original.id,'expectedUpdatedAt':SyllabusRepository.version(original.data()?['updatedAt'])});return;}
    final lock=_lock(year,active.id);
    await repo.db.runTransaction((tx)async{
      await _ensureActive(tx,year,active);
      final v=await tx.get(lock),old=await tx.get(original.reference);
      if(!old.exists||old.data()?['updatedAt']!=original.data()?['updatedAt'])throw StateError('Timetable changed. Refresh first.');
      tx.delete(original.reference);
      tx.set(lock,{'revision':(v.data()?['revision'] as int? ?? 0)+1,'entryId':original.id,'updatedAt':FieldValue.serverTimestamp()});
    });
    DatabaseUsage.instance.record('Timetable',writes:1,deletes:1);
  }
}
