import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/teacher_prefetch_policy.dart';

void main(){
  final now=DateTime(2026,12,5,12);
  test('active draft examinations stay eligible independent of date',(){
    expect(teacherAutoPrefetchRegister('exam',{'active':true,'resultStatus':'draft','examDate':'2026-01-01'},now),isTrue);
    expect(teacherAutoPrefetchRegister('exam',{'active':true,'resultStatus':'released'},now),isFalse);
    expect(teacherAutoPrefetchRegister('exam',{'active':false},now),isFalse);
  });
  test('classwork prefetch includes recent, upcoming and undated active work',(){
    for(final due in ['2026-11-05','2026-12-05','2027-01-01',null]){
      expect(teacherAutoPrefetchRegister('classwork',{'active':true,'dueDate':due},now),isTrue);
    }
    expect(teacherAutoPrefetchRegister('classwork',{'active':true,'dueDate':'2026-11-04'},now),isFalse);
    expect(teacherAutoPrefetchRegister('classwork',{'active':false,'dueDate':'2026-12-05'},now),isFalse);
  });
  test('startup cache freshness checks shape, expiry and future timestamps',(){
    final rows={'savedAt':now.millisecondsSinceEpoch,'rows':[]};
    expect(teacherPreparationFresh(rows,now,const Duration(hours:6),'rows',list:true),isTrue);
    expect(teacherPreparationFresh(rows,now.add(const Duration(hours:6)),const Duration(hours:6),'rows',list:true),isFalse);
    expect(teacherPreparationFresh(rows,now.subtract(const Duration(seconds:1)),const Duration(hours:6),'rows',list:true),isFalse);
    expect(teacherPreparationFresh(rows,now,const Duration(hours:6),'marks'),isFalse);
    expect(teacherPreparationFresh({...rows,'invalid':true},now,const Duration(hours:6),'rows',list:true),isFalse);
  });
  test('score reuse requires matching verified metadata and a short original freshness interval',(){
    Map<String,dynamic> saved(Duration age,{String signature='same'})=>{'savedAt':now.subtract(age).millisecondsSinceEpoch,'prefetchSignature':signature,'scores':{'student':{'score':12}}};
    expect(teacherScorePrefetchFresh(saved(const Duration(hours:5)), 'same',now),isTrue);
    expect(teacherScorePrefetchFresh(saved(const Duration(hours:6)), 'same',now),isFalse);
    expect(teacherScorePrefetchFresh(saved(const Duration(hours:1),signature:'changed'), 'same',now),isFalse);
    expect(teacherScorePrefetchFresh(saved(const Duration(minutes:-1)), 'same',now),isFalse);
    expect(teacherScorePrefetchFresh(null,'same',now),isFalse);
    expect(teacherScorePrefetchFresh({'savedAt':now.millisecondsSinceEpoch,'prefetchSignature':'same'},'same',now),isFalse);
  });
}
