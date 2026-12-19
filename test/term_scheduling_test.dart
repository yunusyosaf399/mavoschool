import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/examination_repository.dart';
import 'package:suffah_high_school/data/staff_repository.dart';

void main(){
  test('syllabus term aliases use existing annual examination keys',(){
    expect(academicSessionStart(' 2026 – 2027 '),2026);
    expect(academicSessionStart('2026–2028'),isNull);
    expect(termCycleId(2026,formalTermCategory('Term 1')!),termCycleId(2026,'First Term'));
    expect(formalTermCategory('Second Term'),'Mid Term');
    expect(formalTermCategory('Term 3'),'Final Term');
    expect(formalTermCategory('Custom term'),isNull);
  });
  test('actual examination range uses first and last scheduled paper',(){
    expect(scheduledExamDates(['2027-02-14','2027-02-10','2027-02-12']),('2027-02-10','2027-02-14'));
    expect(scheduledExamDates([]),isNull);
  });
  test('duplicate assessment keys ignore teacher and title case',(){
    const a=TeacherAssignment(id:'a',staffId:'a',classId:'class-a',subject:'Math',subjectId:'math',active:true);
    const b=TeacherAssignment(id:'b',staffId:'b',classId:'class-a',subject:'Math',subjectId:'math',active:true);
    final id=assessmentDocumentId(a,'test','2026-11-30','Monthly Test');
    expect(id,assessmentDocumentId(b,'test','2026-11-30','monthly test'));
    expect(id,isNot(assessmentDocumentId(a,'test','2026-12-01','Monthly Test')));
    expect(id,isNot(assessmentDocumentId(a,'test','2026-11-30','Weekly Test')));
    expect(assessmentDocumentId(a,'homework','2026-11-30',' Exercise 1 '),assessmentDocumentId(b,'homework','2026-11-30','exercise 1'));
    expect(assessmentDocumentId(a,'assignment','2026-11-30','Exercise 1'),isNot(assessmentDocumentId(a,'homework','2026-11-30','Exercise 1')));
  });
  test('legacy drafts convert to class sheets without losing pending dates',(){
    final legacy=<String,dynamic>{'classId':'c1','papers':[{'date':'2027-01-01'}],'pendingDates':['Math|Theory']};
    final sheets=examDraftSheets(legacy);
    expect(sheets.keys,['c1']);
    expect(sheets['c1']!['pendingDates'],['Math|Theory']);
    final multi=examDraftSheets({'classSchedules':{'c1':sheets['c1'],'c2':{'papers':[],'pendingDates':[]}}});
    expect(multi.length,2);
    expect(sameExamDraftValue(multi['c1'],sheets['c1']),isTrue);
    multi.remove('c1');
    expect(multi.keys,['c2']);
    expect(sheets.keys,['c1']);
  });
  test('draft comparison detects changed schedules and ignores map key order',(){
    expect(sameExamDraftValue({'a':1,'b':[2]}, {'b':[2],'a':1}),isTrue);
    expect(sameExamDraftValue({'a':1,'b':[2]}, {'b':[3],'a':1}),isFalse);
  });

}
