import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_download_history.dart';

void main(){
  final now=DateTime(2026,12,5,14);
  test('seven and thirty days include today and exactly six or twenty-nine prior days',(){
    final seven=const SchoolDownloadHistory(period:SchoolHistoryPeriod.days7).bounds(now)!;
    final thirty=const SchoolDownloadHistory(period:SchoolHistoryPeriod.days30).bounds(now)!;
    expect(seven.start,DateTime(2026,11,29));
    expect(seven.end,DateTime(2026,12,5));
    expect(thirty.start,DateTime(2026,11,6));
    expect(schoolHistoryIncludes('Attendance · S1',{'date':'2026-11-29'},
      const SchoolDownloadHistory(period:SchoolHistoryPeriod.days7),now),isTrue);
    expect(schoolHistoryIncludes('Attendance · S1',{'date':'2026-11-28'},
      const SchoolDownloadHistory(period:SchoolHistoryPeriod.days7),now),isFalse);
  });
  test('automatic parent history uses thirty school calendar days and explicit all time is separate',(){
    final clock=schoolHistoryNow(DateTime.utc(2026,12,4,20));
    expect(schoolHistoryDateRange(parentAutomaticHistory,clock),(from:'2026-11-06',to:'2026-12-05'));
    expect(schoolHistoryDateRange(const SchoolDownloadHistory(),clock),isNull);
    expect(schoolHistoryCovers(parentAutomaticHistory,const SchoolDownloadHistory(),clock),isFalse);
    final month=SchoolDownloadHistory(period:SchoolHistoryPeriod.custom,start:DateTime(2026,12,1),end:DateTime(2026,12,5));
    expect(schoolHistoryCovers(parentAutomaticHistory,month,clock),isTrue);
    final older=SchoolDownloadHistory(period:SchoolHistoryPeriod.custom,start:DateTime(2026,10,1),end:DateTime(2026,12,5));
    expect(schoolHistoryCovers(parentAutomaticHistory,older,clock),isFalse);
    expect(schoolHistoryCovers(const SchoolDownloadHistory(),older,clock),isTrue);
    expect(schoolHistoryCovers(month,parentAutomaticHistory,clock),isFalse);
  });
  test('calendar months clamp month-end dates rather than using fixed 90/180 days',(){
    final end=DateTime(2026,5,31);
    expect(const SchoolDownloadHistory(period:SchoolHistoryPeriod.months3).bounds(end)!.start,DateTime(2026,2,28));
    expect(const SchoolDownloadHistory(period:SchoolHistoryPeriod.months6).bounds(end)!.start,DateTime(2025,11,30));
  });
  test('monthly fees and salaries are included when their billing month overlaps',(){
    final range=SchoolDownloadHistory(period:SchoolHistoryPeriod.custom,start:DateTime(2026,11,29),end:DateTime(2026,12,5));
    for(final key in ['Fee bills','Fee bills · S1','Salary bills','My salary bills']){
      expect(schoolHistoryIncludes(key,{'month':'2026-11'},range,now),isTrue);
      expect(schoolHistoryIncludes(key,{'month':'2026-12'},range,now),isTrue);
      expect(schoolHistoryIncludes(key,{'month':'2026-10'},range,now),isFalse);
      expect(schoolHistoryIncludes(key,{'createdAt':'2026-12-01T10:00:00'},range,now),isTrue);
    }
  });
  test('exam and assignment dates use their own fields, and directories stay unfiltered',(){
    final range=const SchoolDownloadHistory(period:SchoolHistoryPeriod.days7);
    expect(schoolHistoryIncludes('Examinations',{'examDate':'2026-12-05'},range,now),isTrue);
    expect(schoolHistoryIncludes('Classwork',{'dueDate':'2026-11-28'},range,now),isFalse);
    expect(schoolHistoryIncludes('My classwork',{'dueDate':'2026-12-06'},range,now),isFalse);
    expect(schoolHistoryIncludes('Classwork',{'dueDate':'2026-02-31'},range,now),isFalse);
    expect(schoolHistoryIncludes('Classwork',{},range,now),isFalse);
    expect(schoolHistoryIncludes('Classwork',{},const SchoolDownloadHistory(),now),isTrue);
    for(final key in ['Students','Classes','Staff']){
      expect(schoolHistoryIncludes(key,{'createdAt':'2000-01-01'},range,now),isTrue);
    }
  });
  test('academic year and custom bounds serialize independently from retention',(){
    final year=SchoolDownloadHistory(period:SchoolHistoryPeriod.academicYear,
      start:DateTime(2026,4,1),end:DateTime(2027,3,31),academicLabel:'2026–2027');
    final restored=SchoolDownloadHistory.fromMap(year.toMap());
    expect(restored.period,SchoolHistoryPeriod.academicYear);
    expect(restored.label,contains('2026–2027'));
    expect(restored.bounds(now)!.start,DateTime(2026,4,1));
    expect(restored.bounds(now)!.end,DateTime(2027,3,31));
    expect(schoolHistoryIncludes('Examinations',{'examDate':'2027-03-31'},restored,now),isTrue);
    expect(schoolHistoryIncludes('Examinations',{'examDate':'2027-04-01'},restored,now),isFalse);
    expect(SchoolDownloadHistory.fromMap({'period':'custom','start':'2027-01-01','end':'2026-01-01'}).period,SchoolHistoryPeriod.all);
    expect(schoolHistoryDate('2026-02-31'),isNull);
  });
}
