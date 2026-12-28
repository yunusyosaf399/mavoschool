import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/tenant_teacher_attendance.dart';

Map<String,dynamic> copy(Map<String,dynamic> data)=>
    Map<String,dynamic>.from(jsonDecode(jsonEncode(data)) as Map);

class MemoryAttendanceStorage implements TenantAttendanceStorage {
  final cache=<String,Map<String,dynamic>>{};
  Map<String,dynamic>? outbox;
  @override
  Future<Map<String,dynamic>?> readCache(String key)async=>cache[key]==null?null:copy(cache[key]!);
  @override
  Future<void> writeCache(String key,Map<String,dynamic> value)async{cache[key]=copy(value);}
  @override
  Future<Map<String,dynamic>?> readOutbox()async=>outbox==null?null:copy(outbox!);
  @override
  Future<void> writeOutbox(Map<String,dynamic> value)async{outbox=copy(value);}
}
const date='2026-12-28';
const assignment={'classId':'class-a','staffId':'teacher-a','className':'Class A','active':true};
Map<String,dynamic> register()=>{'assignment':assignment,'date':date,
  'students':[
    {'id':'student-a','classId':'class-a','name':'Student A','rollNo':'1','guardianName':'Guardian'},
    {'id':'student-b','classId':'class-a','name':'Student B','rollNo':'2','guardianName':'Guardian'},
  ],
  'marks':{'student-a':'present'}};

void main(){
  test('queue stores only changed roster marks and verified expected values',()async{
    final storage=MemoryAttendanceStorage();
    final service=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>'uid-a',
      transport:(action,values,school)async{
        expect(school,'school-a');
        expect(action,'attendanceTeacherRegister');
        return register();
      });
    await service.loadRegister('class-a',date);
    expect(await service.queue('class-a',date,{'student-a':'present','student-b':'absent'}),1);
    expect(await service.pendingCount(),1);
    expect((storage.outbox!['jobs'] as List).single,{
      'classId':'class-a','date':date,'changes':{'student-b':'absent'},'expected':{'student-b':'unmarked'},
    });
    await expectLater(service.queue('class-a',date,{'student-b':'late'}),throwsStateError);
    await expectLater(service.queue('class-a',date,{'outside':'present'}),throwsStateError);
  });
  test('pending work survives restart and conflict; only confirmation acknowledges it',()async{
    final storage=MemoryAttendanceStorage();
    var conflict=true;
    final service=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>'uid-a',
      transport:(action,values,school)async{
        if(action=='attendanceTeacherRegister')return register();
        expect(action,'attendanceTeacherSave');
        expect(values['expected'],{'student-a':'present'});
        if(conflict)throw StateError('Attendance conflict');
        return {'saved':0};
      });
    await service.loadRegister('class-a',date);
    await service.queue('class-a',date,{'student-a':'late'});
    await expectLater(service.syncPending(),throwsStateError);
    expect(await service.pendingCount(),1);
    final restarted=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>'uid-a',
      transport:(action,values,school)async{
        expect(values['expected'],{'student-a':'present'});
        expect(values['changes'],{'student-a':'late'});
        expect(school,'school-a');
        return {'saved':0};
      });
    expect(await restarted.pendingCount(),1);
    expect(await restarted.syncPending(),1);
    expect(await restarted.pendingCount(),0);
    expect(await restarted.cachedRegister('class-a',date),isNull);
  });
  test('wrong school journal and changed session fail without sending records',()async{
    final storage=MemoryAttendanceStorage();
    storage.outbox={'schoolId':'school-b','uid':'uid-a','jobs':[]};
    String? uid='uid-a';
    final service=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>uid,
      transport:(action,values,school)async=>throw StateError('Unexpected server call'));
    await expectLater(service.pendingCount(),throwsFormatException);
    uid='uid-b';
    await expectLater(service.syncPending(),throwsStateError);
  });
}
