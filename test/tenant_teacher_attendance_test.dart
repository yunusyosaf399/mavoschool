import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_admin_client.dart';
import 'package:suffah_high_school/data/teacher_offline_grant.dart';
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
  group('attendance-only offline entry grant',(){
    final verified=DateTime.utc(2026,12,29,6);
    final grant=<String,dynamic>{'uid':'uid-a','email':'teacher@example.test','schoolId':'school-a',
      'staffId':'teacher-a','classId':'class-a','role':'teacher','purpose':'attendance',
      'verifiedAt':verified.millisecondsSinceEpoch};
    TeacherOfflineGrant? decode(Map<String,dynamic> value,{String uid='uid-a',String email='teacher@example.test',
      bool emailVerified=true,DateTime? now})=>TeacherOfflineGrant.decode(value,uid:uid,email:email,
        emailVerified:emailVerified,now:now??verified.add(const Duration(hours:1)));
    test('valid grant binds identity and assigned school and class',(){
      final result=decode(grant,email:'Teacher@example.test');
      expect(result?.schoolId,'school-a');
      expect(result?.staffId,'teacher-a');
      expect(result?.classId,'class-a');
      expect(result?.expiresAt,verified.add(const Duration(hours:24)));
    });
    test('rejects expired, future-dated, unverified and mismatched identity',(){
      expect(decode(grant,now:verified.add(const Duration(hours:24))),isNull);
      expect(decode(grant,now:verified.subtract(const Duration(seconds:1))),isNull);
      expect(decode(grant,emailVerified:false),isNull);
      expect(decode(grant,uid:'uid-b'),isNull);
      expect(decode(grant,email:'other@example.test'),isNull);
    });
    test('rejects other roles, capabilities, invalid school paths and revoked records',(){
      expect(decode({...grant,'role':'owner'}),isNull);
      expect(decode({...grant,'purpose':'finance'}),isNull);
      expect(decode({...grant,'schoolId':'other/school'}),isNull);
      expect(decode({'invalid':true}),isNull);
    });
  });

  test('confirmed attendance reports can be downloaded but permission denial never falls back to cache',()async{
    final storage=MemoryAttendanceStorage();
    var mode='online';
    final rows=[{'date':date,'total':2,'present':1,'absent':0,'late':0,'leave':0}];
    final service=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>'uid-a',
      transport:(action,values,school)async{
        expect(school,'school-a');
        if(action=='attendanceTeacherRegister')return register();
        expect(action,'attendanceTeacherReport');
        expect(values,{'classId':'class-a','referenceDate':date,'period':'month','year':2026,'month':12});
        if(mode=='offline')throw SchoolAdminNetworkError('Offline');
        if(mode=='denied')throw StateError('Permission denied');
        return {'assignment':assignment,'rows':rows};
      });
    await service.loadRegister('class-a',date);
    await service.queue('class-a',date,{'student-a':'late'});
    Future<({List<Map<String,dynamic>> rows,bool offline})> report()=>service.reportForDisplay('class-a',date,period:'month',year:2026,month:12);
    final online=await report();
    expect(online.offline,isFalse);
    expect(online.rows,rows);
    mode='offline';
    final saved=await report();
    expect(saved.offline,isTrue);
    expect(saved.rows,rows);
    mode='denied';
    await expectLater(report(),throwsStateError);
    expect(await service.pendingCount(),1);
  });

  test('malformed report totals and different class assignments are rejected',()async{
    final storage=MemoryAttendanceStorage();
    var wrongClass=false;
    final service=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>'uid-a',
      transport:(action,values,school)async=>{'assignment':wrongClass?{...assignment,'classId':'other'}:assignment,
        'rows':[{'date':date,'total':1,'present':2,'absent':0,'late':0,'leave':0}]});
    Future<({List<Map<String,dynamic>> rows,bool offline})> report()=>service.reportForDisplay('class-a',date,period:'month',year:2026,month:12);
    await expectLater(report(),throwsFormatException);
    wrongClass=true;
    await expectLater(report(),throwsFormatException);
    expect(storage.cache,isEmpty);
  });

  test('offline fallback overlays pending marks but rejects permission failures',()async{
    final storage=MemoryAttendanceStorage();
    var mode='online';
    final service=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>'uid-a',
      transport:(action,values,school)async{
        if(mode=='offline')throw SchoolAdminNetworkError('Offline');
        if(mode=='denied')throw StateError('Permission denied');
        return register();
      });
    await service.loadRegister('class-a',date);
    await service.queue('class-a',date,{'student-a':'late'},expected:{'student-a':'present'});
    mode='offline';
    final display=await service.registerForDisplay('class-a',date);
    expect(display.offline,isTrue);
    expect(display.pending,{'student-a':'late'});
    expect(display.register['marks'],{'student-a':'present'});
    mode='denied';
    await expectLater(service.registerForDisplay('class-a',date),throwsStateError);
    expect(await service.pendingCount(),1);
  });

  test('a changed downloaded register cannot replace the original displayed expected values',()async{
    final storage=MemoryAttendanceStorage();
    final service=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>'uid-a',
      transport:(action,values,school)async=>register());
    await service.loadRegister('class-a',date);
    await expectLater(service.queue('class-a',date,{'student-a':'late'},expected:{'student-a':'absent'}),throwsStateError);
    expect(await service.pendingCount(),0);
  });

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
    final service=TenantTeacherAttendance(schoolId:'school-a',accountUid:'uid-a',storage:storage,currentUid:()=>'uid-a',
      transport:(action,values,school)async{
        if(action=='attendanceTeacherRegister')return register();
        expect(action,'attendanceTeacherSave');
        expect(values['expected'],{'student-a':'present'});
        throw StateError('Attendance conflict');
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
