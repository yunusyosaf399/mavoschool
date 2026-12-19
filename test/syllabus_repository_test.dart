import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/syllabus_repository.dart';
import 'package:suffah_high_school/data/academic_timetable_repository.dart';
import 'package:suffah_high_school/data/syllabus_excel_import.dart';
import 'package:suffah_high_school/screens/syllabus_capacity_page.dart';
void main(){
  test('progress is weighted by planned periods',(){
    final topics=<SyllabusData>[{'id':'a','periods':2},{'id':'b','periods':8}];
    expect(syllabusCompletion(topics,{'a'}),.2);
    expect(syllabusCompletion(topics,{'a','b','unrelated'}),1);
    expect(syllabusCompletion([],{}),0);
  });
  test('academic dates sort consistently',(){
    expect(syllabusDate(DateTime(2027,2,3)),'2027-02-03');
  });
  test('assessment suggests only topics due by the paper date',(){
    final topics=<SyllabusData>[
      {'id':'a','chapter':'Numbers','topic':'Place value','due':'2026-11-01'},
      {'id':'b','chapter':'Fractions','topic':'Compare fractions','due':'2026-11-30'},
      {'id':'c','chapter':'Geometry','topic':'Angles','due':'2026-12-01'},
      {'id':'d','chapter':'Revision','topic':'Review','due':''},
    ];
    final ids=syllabusDueTopicIds(topics,'2026-11-30');
    expect(ids,{'a','b'});
    final snapshot=syllabusCoverageText('2026–2027',topics,ids);
    expect(snapshot,'2026–2027\nNumbers — Place value\nFractions — Compare fractions');
    topics[0]['topic']='Updated title';
    expect(snapshot,contains('Place value'));
    expect(syllabusCoverageText('2026–2027',topics,{}),'');
  });
  test('copy resets schedule without mutating the original topic',(){
    final old=<SyllabusData>[{'id':'x','chapter':'Unit 1','topic':'Algebra','due':'2026-10-01','term':'First Term','periods':12}];
    final copied=syllabusCopyTopics(old);
    expect(copied.single['due'],'');
    expect(copied.single['term'],'');
    expect(copied.single['periods'],12);
    expect(old.single['due'],'2026-10-01');
  });
  test('enrollment year matching handles common label formatting',(){
    expect(syllabusYearKey(' 2026 – 2027 '),syllabusYearKey('2026-2027'));
    expect(syllabusYearKey(null),'');
  });

  test('partial topic completion is weighted by teaching periods',(){
    final topics=<SyllabusData>[{'id':'a','periods':2},{'id':'b','periods':8}];
    expect(syllabusCompletion(topics,{'a'},partial:{'b':50}),closeTo(.6,.0001));
    expect(syllabusCompletion(topics,{},partial:{'b':25}),closeTo(.2,.0001));
    expect(syllabusPartial({'a':120,'b':-5,'c':'not an int'}),{'a':100,'b':0});
  });
  test('academic year prevents duplicate names, overlaps and multiple active years',(){
    final old=<String,dynamic>{'title':'2026–2027','start':'2026-04-01','end':'2027-03-31','status':'active'};
    final next=<String,dynamic>{'title':'2027–2028','start':'2027-04-01','end':'2028-03-31','status':'planning'};
    expect(validateSyllabusYear(next,[old]),isNull);
    expect(validateSyllabusYear({...next,'title':'2026-2027'},[old]),contains('already exists'));
    expect(validateSyllabusYear({...next,'start':'2027-03-31'},[old]),contains('overlaps'));
    expect(validateSyllabusYear({...next,'status':'active'},[old]),contains('active'));
    expect(validateSyllabusYear({...next,'start':'2027-02-30'},[]),isNotNull);
  });

  test('teaching capacity excludes weekends, closures and exams without double counting',(){
    final value=teachingCapacity('2027-01-04','2027-01-10',{1,2,3,4,5,6},12,
      [{'startDate':'2027-01-05','endDate':'2027-01-06'}],{'2027-01-06','2027-01-08'});
    expect(value.$1,3);
    expect(value.$2,6);
  });

  test('timetable detects class and teacher overlaps, permits adjoining periods',(){
    final base=<String,dynamic>{'weekday':1,'classId':'c1','staffId':'t1','startMinute':480,'endMinute':520};
    expect(timetableConflict(base,{...base,'startMinute':500,'endMinute':540}),isTrue);
    expect(timetableConflict(base,{...base,'classId':'c2','startMinute':500,'endMinute':540}),isTrue);
    expect(timetableConflict(base,{...base,'staffId':'t2','startMinute':500,'endMinute':540}),isTrue);
    expect(timetableConflict(base,{...base,'startMinute':520,'endMinute':560}),isFalse);
    expect(timetableConflict(base,{...base,'weekday':2}),isFalse);
  });
  test('generated Excel template imports with the original topic data',(){
    final rows=parseSyllabusWorkbook(syllabusImportTemplate(),{'start':'2026-04-01','end':'2027-03-31','terms':['First Term']});
    expect(rows.length,1);
    expect(rows.single['chapter'],'Unit 1');
    expect(rows.single['topic'],'Example topic');
    expect(rows.single['periods'],5);
  });

}
