import 'dart:convert';
import 'dart:math';
import 'staff_repository.dart';
import 'syllabus_repository.dart';
import 'academic_timetable_repository.dart';

String timetableSubjectKey(String classId,String subjectId)=>'$classId/$subjectId';

class TimetableDemand {
  const TimetableDemand({required this.classId,required this.className,required this.subjectId,required this.subject,required this.weeklyPeriods,required this.assignments});
  final String classId,className,subjectId,subject;
  final int weeklyPeriods;
  final List<TeacherAssignment> assignments;
  String get key=>timetableSubjectKey(classId,subjectId);
  TimetableDemand withTarget(int target)=>TimetableDemand(classId:classId,className:className,subjectId:subjectId,subject:subject,weeklyPeriods:target,assignments:assignments);
}

class TimetableSlot {
  const TimetableSlot(this.day,this.start,this.end);
  final int day,start,end;
}

List<TimetableSlot> timetableSlots({required Set<int> days,required int start,required int end,required int duration,int? breakStart,int breakDuration=0,int? fridayEnd}){
  if(days.isEmpty||days.any((d)=>d<1||d>7)||start<0||end>1440||start>=end||duration<15||duration>180||
    (days.contains(5)&&fridayEnd!=null&&(fridayEnd<=start||fridayEnd>end))||breakDuration<0||(breakDuration>0&&(breakStart==null||breakStart<start||breakStart+breakDuration>end))) {
    throw const FormatException('Check working days, school hours, period duration (15–180 minutes) and break.');
  }
  final slots=<TimetableSlot>[];
  for(final day in (days.toList()..sort())){
    final closing=day==5&&fridayEnd!=null?fridayEnd:end;
    final before=slots.length;
    for(int t=start;t+duration<=closing;){
      if(breakDuration>0&&breakStart!=null&&t<breakStart+breakDuration&&t+duration>breakStart){
        t=breakStart+breakDuration;
        continue;
      }
      slots.add(TimetableSlot(day,t,t+duration));t+=duration;
    }
    if(slots.length==before)throw const FormatException('A selected working day has no complete teaching period. Check school hours and break.');
  }
  if(slots.isEmpty||slots.length>420)throw const FormatException('Choose a usable school day and period length.');
  return slots;
}

List<TimetableSlot> dailyTimetableSlots({required TimetableSchedule schedule,required int start,required int end,required int duration,int? breakStart,int breakDuration=0}){
  final slots=timetableSlots(days:{1},start:start,end:end,duration:duration,breakStart:breakStart,breakDuration:breakDuration);
  final valid=slots.where((s)=>schedule.actualDays({'weekday':1,'endMinute':s.end}).isNotEmpty).toList();
  if(valid.isEmpty)throw const FormatException('No complete period fits the selected working days.');
  return valid;
}

SyllabusData timetableEntry(TeacherAssignment a,TimetableSlot slot)=>{'assignmentId':a.id,'staffId':a.staffId,'classId':a.classId,'className':a.className,'subjectId':a.subjectId,'subject':a.subject,'weekday':slot.day,'startMinute':slot.start,'endMinute':slot.end};

class TimetableDraft {
  const TimetableDraft(this.entries,this.missing);
  final List<SyllabusData> entries;
  final Map<String,int> missing;
  int get remaining=>missing.values.fold(0,(a,b)=>a+b);
}

class TimetableProblem {
  TimetableProblem({required this.demands,required this.slots,required this.existing,this.daily=false}) {
    if(demands.any((d)=>d.weeklyPeriods<0||d.weeklyPeriods>30)||demands.map((d)=>d.key).toSet().length!=demands.length){
      throw const FormatException('Subject targets must be unique and between 0 and 30.');
    }
    if(needed.values.fold<int>(0,(a,b)=>a+b)>600)throw const FormatException('Generate at most 600 new periods at once. Reduce weekly targets or add periods manually.');
  }
  final bool daily;
  final List<TimetableDemand> demands;
  final List<TimetableSlot> slots;
  final List<SyllabusData> existing;
  late final Map<String,int> needed={
    for(final d in demands)d.key:max(0,d.weeklyPeriods-existing.where((r)=>r['classId']==d.classId&&r['subjectId']==d.subjectId).length),
  };
  late final List<TeacherAssignment> choices=[
    for(final d in demands)if(needed[d.key]!>0)...d.assignments.where((a)=>a.active),
  ];
  late final Map<String,String> classAliases=_aliases([
    ...demands.map((d)=>d.classId),...existing.map((r)=>syllabusText(r['classId'])),
  ],'C');
  late final Map<String,String> staffAliases=_aliases([
    ...choices.map((a)=>a.staffId),...existing.map((r)=>syllabusText(r['staffId'])),
  ],'T');
  Map<String,String> _aliases(Iterable<String> values,String prefix){
    final list=values.toSet().toList()..sort();
    return {for(var i=0;i<list.length;i++)list[i]:prefix+(i+1).toString()};
  }
  String keyFor(TeacherAssignment a)=>timetableSubjectKey(a.classId,a.subjectId);

  TimetableDraft validate(List<SyllabusData> rows){
    final byId={for(final a in choices)a.id:a};
    final left=Map<String,int>.of(needed);
    final checked=<SyllabusData>[];
    for(final row in rows){
      final a=byId[row['assignmentId']];
      if(a==null)throw const FormatException('Draft references an unknown or inactive assignment.');
      final slot=slots.where((s)=>s.day==row['weekday']&&s.start==row['startMinute']&&s.end==row['endMinute']).firstOrNull;
      if(slot==null)throw const FormatException('Draft uses a time outside the configured teaching periods.');
      final k=keyFor(a);
      if((left[k]??0)<=0)throw const FormatException('Draft exceeds a class subject target.');
      final entry=timetableEntry(a,slot);
      if(existing.any((r)=>timetableConflict(r,entry))||checked.any((r)=>timetableConflict(r,entry))){
        throw const FormatException('Draft contains an overlapping class or teacher period.');
      }
      checked.add(entry);left[k]=left[k]!-1;
    }
    checked.sort((a,b){
      final day=(a['weekday'] as int).compareTo(b['weekday'] as int);
      if(day!=0)return day;
      final time=(a['startMinute'] as int).compareTo(b['startMinute'] as int);
      return time!=0?time:syllabusText(a['className']).compareTo(syllabusText(b['className']));
    });
    return TimetableDraft(checked,{for(final e in left.entries)if(e.value>0)e.key:e.value});
  }

  /// Balanced greedy scheduling with alternate orderings, not a proof of
  /// feasibility. Returns a conflict-free partial draft when necessary.
  TimetableDraft generate(){
    final jobs=<TimetableDemand>[
      for(final d in demands)for(var i=0;i<needed[d.key]!;i++)d,
    ];
    if(jobs.isEmpty)return validate([]);
    var best=<SyllabusData>[];
    for(var attempt=0;attempt<8;attempt++){
      final rng=Random(127+attempt);
      final order=List<TimetableDemand>.of(jobs)..shuffle(rng);
      if(attempt<5){
        order.sort((a,b){
          final n=a.assignments.length.compareTo(b.assignments.length);
          return n!=0?n:needed[b.key]!.compareTo(needed[a.key]!);
        });
      }
      final busy=<String,List<SyllabusData>>{};
      final daily=<String,int>{};
      void mark(SyllabusData row){
        for(final key in ['C:'+syllabusText(row['classId']),'T:'+syllabusText(row['staffId'])]){
          busy.putIfAbsent(key,()=>[]).add(row);
        }
        final key=timetableSubjectKey(syllabusText(row['classId']),syllabusText(row['subjectId']))+'/'+syllabusText(row['weekday']);
        daily[key]=(daily[key]??0)+1;
      }
      for(final row in existing)mark(row);
      final placed=<SyllabusData>[];
      for(final d in order){
        SyllabusData? chosen;double score=double.infinity;
        for(final a in d.assignments.where((a)=>a.active)){
          final classBusy=busy['C:'+a.classId]??const <SyllabusData>[];
          final teacherBusy=busy['T:'+a.staffId]??const <SyllabusData>[];
          for(final s in slots){
            bool overlaps(SyllabusData r)=>r['weekday']==s.day&&(r['startMinute'] as int)<s.end&&s.start<(r['endMinute'] as int);
            if(classBusy.any(overlaps)||teacherBusy.any(overlaps))continue;
            final value=(daily[d.key+'/'+s.day.toString()]??0)*12+
              classBusy.where((r)=>r['weekday']==s.day).length*2+
              teacherBusy.where((r)=>r['weekday']==s.day).length+
              (s.start-slots.first.start)/1440+rng.nextDouble();
            if(value<score){score=value;chosen=timetableEntry(a,s);}
          }
        }
        if(chosen!=null){placed.add(chosen);mark(chosen);}
      }
      if(placed.length>best.length)best=placed;
      if(best.length==jobs.length)break;
    }
    return validate(best);
  }

  String aiPrompt(){
    final demandAliases={for(var i=0;i<demands.length;i++)demands[i].key:'S'+(i+1).toString()};
    final input={
      'slots':[for(var i=0;i<slots.length;i++){'slot':i,'day':slots[i].day,'startMinute':slots[i].start,'endMinute':slots[i].end}],
      'assignments':[for(var i=0;i<choices.length;i++){'assignment':i,'class':classAliases[choices[i].classId],'teacher':staffAliases[choices[i].staffId],'subject':demandAliases[keyFor(choices[i])]}],
      'required':[for(final d in demands)if(needed[d.key]!>0){'subject':demandAliases[d.key],'periods':needed[d.key]}],
      'occupied':[for(final r in existing){'class':classAliases[syllabusText(r['classId'])],'teacher':staffAliases[syllabusText(r['staffId'])],'day':r['weekday'],'startMinute':r['startMinute'],'endMinute':r['endMinute']}],
    };
    return (daily?'Create one repeating daily timetable template. ':'Create a recurring weekly timetable. ')+'Use only supplied assignment and slot integer indices. '
      'Fill the required periods per subject without exceeding them. No overlapping class or teacher time, including occupied periods. '
      'Spread subjects across days where possible. If impossible, omit unschedulable periods. '
      'Return ONLY a JSON object {"periods":[{"assignment":0,"slot":0}]} with no other fields. Input: '+jsonEncode(input);
  }

  TimetableDraft parseAi(String raw){
    var clean=raw.trim();
    final fence=String.fromCharCodes([96,96,96]);
    if(clean.startsWith(fence))clean=clean.replaceFirst(RegExp('^'+fence+r'(?:json)?\s*',caseSensitive:false),'').replaceFirst(RegExp(r'\s*'+fence+r'$'),'');
    final decoded=jsonDecode(clean);
    if(decoded is! Map||decoded['periods'] is! List)throw const FormatException('AI did not return the expected periods JSON.');
    final list=decoded['periods'] as List;
    if(list.length>600)throw const FormatException('AI returned too many periods.');
    final rows=<SyllabusData>[];
    for(final row in list){
      if(row is! Map||row['assignment'] is! int||row['slot'] is! int)throw const FormatException('Invalid AI assignment or slot.');
      final a=row['assignment'] as int,s=row['slot'] as int;
      if(a<0||a>=choices.length||s<0||s>=slots.length)throw const FormatException('AI returned an unknown assignment or slot.');
      rows.add(timetableEntry(choices[a],slots[s]));
    }
    return validate(rows);
  }
}
