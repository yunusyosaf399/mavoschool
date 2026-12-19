/// Calendar-day history selection for general read-only downloads.
/// This does not change the authorization lease or any teacher upload queue.
enum SchoolHistoryPeriod {
  all('All time'), days7('Last 7 days'), days30('Last 30 days'),
  months3('Last 3 months'), months6('Last 6 months'),
  academicYear('Current academic year'), custom('Custom date range');
  const SchoolHistoryPeriod(this.label);
  final String label;
}

DateTime? schoolHistoryDate(Object? value){
  if(value is! String)return null;
  final match=RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:T.*)?$').firstMatch(value);
  if(match==null)return null;
  final y=int.parse(match[1]!),m=int.parse(match[2]!),d=int.parse(match[3]!);
  final result=DateTime(y,m,d);
  return result.year==y&&result.month==m&&result.day==d?result:null;
}
String schoolHistoryDateKey(DateTime day)=>
    '${day.year.toString().padLeft(4,'0')}-${day.month.toString().padLeft(2,'0')}-${day.day.toString().padLeft(2,'0')}';
DateTime _day(DateTime date)=>DateTime(date.year,date.month,date.day);
DateTime _monthsAgo(DateTime date,int months){
  final first=DateTime(date.year,date.month-months);
  final last=DateTime(first.year,first.month+1,0).day;
  return DateTime(first.year,first.month,date.day>last?last:date.day);
}

class SchoolDownloadHistory {
  const SchoolDownloadHistory({this.period=SchoolHistoryPeriod.all,this.start,this.end,this.academicLabel});
  final SchoolHistoryPeriod period;
  final DateTime? start,end;
  final String? academicLabel;
  bool get valid=>period!=SchoolHistoryPeriod.custom&&period!=SchoolHistoryPeriod.academicYear||
      start!=null&&end!=null&&!end!.isBefore(start!);
  String get label=>period==SchoolHistoryPeriod.academicYear&&academicLabel!=null?
      '${period.label} · $academicLabel':period.label;
  Map<String,dynamic> toMap()=>{'period':period.name,
    if(start!=null)'start':schoolHistoryDateKey(start!),if(end!=null)'end':schoolHistoryDateKey(end!),
    if(academicLabel!=null)'academicLabel':academicLabel};
  factory SchoolDownloadHistory.fromMap(Object? value){
    if(value is! Map)return const SchoolDownloadHistory();
    final period=SchoolHistoryPeriod.values.firstWhere((p)=>p.name==value['period'],
      orElse:()=>SchoolHistoryPeriod.all);
    final result=SchoolDownloadHistory(period:period,start:schoolHistoryDate(value['start']),
      end:schoolHistoryDate(value['end']),academicLabel:value['academicLabel'] is String?value['academicLabel'] as String:null);
    return result.valid?result:const SchoolDownloadHistory();
  }
  ({DateTime start,DateTime end})? bounds(DateTime now){
    final today=_day(now);
    switch(period){
      case SchoolHistoryPeriod.all:return null;
      case SchoolHistoryPeriod.days7:return (start:DateTime(today.year,today.month,today.day-6),end:today);
      case SchoolHistoryPeriod.days30:return (start:DateTime(today.year,today.month,today.day-29),end:today);
      case SchoolHistoryPeriod.months3:return (start:_monthsAgo(today,3),end:today);
      case SchoolHistoryPeriod.months6:return (start:_monthsAgo(today,6),end:today);
      case SchoolHistoryPeriod.academicYear:
      case SchoolHistoryPeriod.custom:
        if(!valid)throw StateError('History dates are required.');
        return (start:_day(start!),end:_day(end!));
    }
  }
}

/// The school calendar uses Pakistan time independently of device timezone.
DateTime schoolHistoryNow([DateTime? instant])=>(instant??DateTime.now()).toUtc().add(const Duration(hours:5));

const parentAutomaticHistory=SchoolDownloadHistory(period:SchoolHistoryPeriod.days30);

/// Stable inclusive date bounds used by Firestore and local filtering.
({String from,String to})? schoolHistoryDateRange(SchoolDownloadHistory history,DateTime now){
  final range=history.bounds(now);
  return range==null?null:(from:schoolHistoryDateKey(range.start),to:schoolHistoryDateKey(range.end));
}

/// A narrowed snapshot must never be treated as a full historical report.
bool schoolHistoryCovers(SchoolDownloadHistory available,SchoolDownloadHistory requested,DateTime now){
  final outer=available.bounds(now),inner=requested.bounds(now);
  if(outer==null)return true;
  return inner!=null&&!inner.start.isBefore(outer.start)&&!inner.end.isAfter(outer.end);
}

/// Existing debts are not historical paid records. Preserve them in every
/// download window, including old partially paid bills.
bool schoolFinanceHistoryCategory(String key)=>key.startsWith('Fee bills')||
    key=='Salary bills'||key=='My salary bills';
bool schoolFinanceOutstanding(Map<String,dynamic> row){
  final amount=row['amountMinor'],paid=row['paidMinor'];
  if(amount is num&&paid is num)return amount>paid;
  return row['status']=='unpaid'||row['status']=='partial';
}

bool schoolHistoryCategory(String key)=>key.startsWith('Fee bills')||
    key=='Salary bills'||key=='My salary bills'||key.startsWith('Attendance · ')||
    const ['Examinations','My examinations','Classwork','My classwork'].contains(key);

/// Stable newest-first selection from the available verified source.
String schoolHistorySortKey(String key,Map<String,dynamic> row){
  if(key.startsWith('Fee bills')||key=='Salary bills'||key=='My salary bills'){
    final month=row['month'];
    if(month is String&&schoolHistoryDate('$month-01')!=null)return '$month-01';
    return row['createdAt']?.toString()??'';
  }
  if(key.startsWith('Attendance · '))return row['date']?.toString()??'';
  if(key=='Examinations'||key=='My examinations')return row['examDate']?.toString()??'';
  return row['dueDate']?.toString()??'';
}

/// Monthly bills overlap a selected interval if any day of their billing
/// month overlaps. Undated historical records are only included in all time.
bool schoolHistoryIncludes(String key,Map<String,dynamic> row,
    SchoolDownloadHistory history,DateTime now){
  if(!schoolHistoryCategory(key)||history.period==SchoolHistoryPeriod.all)return true;
  if(schoolFinanceHistoryCategory(key)&&schoolFinanceOutstanding(row))return true;
  final bounds=history.bounds(now)!;
  DateTime? first,last;
  if(key.startsWith('Fee bills')||key=='Salary bills'||key=='My salary bills'){
    final month=row['month'];
    if(month is String&&RegExp(r'^\d{4}-\d{2}$').hasMatch(month)){
      first=schoolHistoryDate('$month-01');
      if(first!=null)last=DateTime(first.year,first.month+1,0);
    }
    first??=schoolHistoryDate(row['createdAt']);
  }else if(key.startsWith('Attendance · ')){
    first=schoolHistoryDate(row['date']);
  }else if(key=='Examinations'||key=='My examinations'){
    first=schoolHistoryDate(row['examDate']);
  }else{
    first=schoolHistoryDate(row['dueDate']);
  }
  if(first==null)return false;
  last??=first;
  return !last.isBefore(bounds.start)&&!first.isAfter(bounds.end);
}
