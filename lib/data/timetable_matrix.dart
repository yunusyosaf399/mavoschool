import 'academic_timetable_repository.dart';
import 'syllabus_repository.dart';

typedef TimetableInterval = (int,int);

/// A shared layout for screen and PDF. Exact time ranges form columns, so
/// manually edited periods of different durations are never misrepresented.
class TimetableMatrix {
  TimetableMatrix(List<SyllabusData> periods,TimetableSchedule schedule,{required int day,Map<String,String> classNames=const {}}){
    final names=<String,String>{...classNames};
    final ranges=<TimetableInterval>{};
    for(final p in periods){
      final id=syllabusText(p['classId']);
      if(id.isEmpty)continue;
      names.putIfAbsent(id,()=>syllabusText(p['className']).isEmpty?id:syllabusText(p['className']));
      if(!includes(p,schedule,day))continue;
      final start=p['startMinute'],end=p['endMinute'];
      if(start is! int||end is! int||start<0||end>1440||start>=end)continue;
      final range=(start,end);
      ranges.add(range);
      (_cells[id]??={}).putIfAbsent(range,()=>[]).add(p);
    }
    classes=names.entries.toList()..sort((a,b)=>a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    slots=ranges.toList()..sort((a,b)=>a.$1==b.$1?a.$2.compareTo(b.$2):a.$1.compareTo(b.$1));
  }
  late final List<MapEntry<String,String>> classes;
  late final List<TimetableInterval> slots;
  final _cells=<String,Map<TimetableInterval,List<SyllabusData>>>{};
  List<SyllabusData> cell(String id,TimetableInterval slot)=>_cells[id]?[slot]??const [];
  static bool includes(SyllabusData p,TimetableSchedule schedule,int day)=>
    schedule.daily?(day==0||schedule.actualDays(p).contains(day)):p['weekday']==day;
  static List<int> days(List<SyllabusData> periods,TimetableSchedule schedule){
    if(schedule.daily)return [if(schedule.days.any((d)=>d!=5)||schedule.fridayEnd==0)0,if(schedule.days.contains(5)&&schedule.fridayEnd>0)5];
    return {for(final p in periods)if(p['weekday'] is int&&(p['weekday'] as int)>=1&&(p['weekday'] as int)<=7)p['weekday'] as int}.toList()..sort();
  }
  static String dayLabel(int day)=>day==0?'Repeating day':timetableDayNames[day-1];
  static String slotLabel(TimetableInterval slot)=>timetableClock(slot.$1)+' – '+timetableClock(slot.$2);
}
