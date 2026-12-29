import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_admin_client.dart';
import 'package:suffah_high_school/data/tenant_exam_member.dart';
import 'package:suffah_high_school/data/tenant_offline_exam.dart';
import 'package:suffah_high_school/data/tenant_teacher_attendance.dart';

Map<String,dynamic> copy(Map<String,dynamic> data)=>
    Map<String,dynamic>.from(jsonDecode(jsonEncode(data)) as Map);

class ExamStorage implements TenantAttendanceStorage {
  final cache=<String,Map<String,dynamic>>{};
  Map<String,dynamic>? journal;
  @override
  Future<Map<String,dynamic>?> readCache(String key)async=>cache[key]==null?null:copy(cache[key]!);
  @override
  Future<void> writeCache(String key,Map<String,dynamic> value)async{cache[key]=copy(value);}
  @override
  Future<Map<String,dynamic>?> readOutbox()async=>journal==null?null:copy(journal!);
  @override
  Future<void> writeOutbox(Map<String,dynamic> value)async{journal=copy(value);}
}
const member=TenantExamMember(schoolId:'school-a',accountUid:'teacher-a',role:'teacher');
final version=List.filled(64,'a').join();
Map<String,dynamic> register({int count=2,String status='draft',String kind='term',bool closed=false,
  Map<String,dynamic> scores=const {}}){
  final ids=List.generate(count,(i)=>'student-$i');
  return {'paper':{'classId':'class-a','kind':kind,'resultStatus':status,'maxMarks':100,
    'endAtMillis':1767225600000,'offlineVersion':version,'expectedStudentIds':ids,
    'rosterSnapshot':{for(final id in ids)id:{'fullName':id,'rollNo':id,'guardianName':''}}},
    'scores':scores,'closed':closed};
}
Map<String,dynamic> listing()=>{'items':[{'id':'paper-a','classId':'class-a','kind':'term'}]};

void main(){
  test('submission requires no queued scores and a fresh matching online register',()async{
    final storage=ExamStorage();
    var offline=false,confirmed=false,submissions=0;
    final scores={'student-0':0.0,'student-1':25.0};
    final service=TenantOfflineExam(member:member,storage:storage,currentUid:()=>'teacher-a',
      transport:(action,values)async{
        if(offline)throw SchoolAdminNetworkError('Offline');
        if(action=='examTeacherRegister')return register(scores:confirmed?{
          'student-0':{'score':0},'student-1':{'score':25}}:{'student-1':{'score':25}});
        if(action=='examOfflineSaveMarks'){confirmed=true;return {'saved':1};}
        expect(action,'examSubmit');
        expect(values['expectedScores'],scores);
        submissions++;
        return {};
      });
    await service.registerForDisplay('paper-a');
    await service.queue('paper-a',version,scores);
    await expectLater(service.submitConfirmed('paper-a',version,scores),throwsStateError);
    expect(submissions,0);
    expect(await service.syncPending(examId:'paper-a'),1);
    offline=true;
    await expectLater(service.submitConfirmed('paper-a',version,scores),throwsA(isA<SchoolAdminNetworkError>()));
    offline=false;
    await expectLater(service.submitConfirmed('paper-a',version,{'student-0':1,'student-1':25}),throwsStateError);
    await expectLater(service.submitConfirmed('paper-a','changed',scores),throwsStateError);
    await service.submitConfirmed('paper-a',version,scores);
    expect(submissions,1);
  });

  test('per-paper synchronization does not replay another paper blocked by a conflict',()async{
    final storage=ExamStorage();
    final sent=<String>[];
    final service=TenantOfflineExam(member:member,storage:storage,currentUid:()=>'teacher-a',
      transport:(action,values)async{
        if(action=='examTeacherRegister')return register();
        expect(action,'examOfflineSaveMarks');
        sent.add(values['examId'] as String);
        if(values['examId']=='paper-a')throw StateError('Paper changed');
        return {'saved':1};
      });
    await service.registerForDisplay('paper-a');
    await service.queue('paper-a',version,{'student-0':10});
    await service.registerForDisplay('paper-b');
    await service.queue('paper-b',version,{'student-0':20});
    expect(await service.syncPending(examId:'paper-b'),1);
    expect(sent,['paper-b']);
    expect(await service.pendingForExam('paper-a'),{'student-0':10.0});
    expect(await service.pendingForExam('paper-b'),isEmpty);
    expect(await service.pendingCount(),1);
  });

  test('downloaded exam list and register retain pending zero marks offline',()async{
    final storage=ExamStorage();
    var offline=false;
    final service=TenantOfflineExam(member:member,storage:storage,currentUid:()=>'teacher-a',
      transport:(action,values)async{
        if(offline)throw SchoolAdminNetworkError('Offline');
        return action=='examTeacherList'?listing():register(scores:{'student-1':{'score':25}});
      });
    await service.listForDisplay();
    await service.registerForDisplay('paper-a');
    expect(await service.queue('paper-a',version,{'student-0':0,'student-1':25}),1);
    offline=true;
    expect((await service.listForDisplay()).offline,isTrue);
    final loaded=await service.registerForDisplay('paper-a');
    expect(loaded.offline,isTrue);
    expect(loaded.pending,{'student-0':0.0});
    expect(await service.pendingCount(),1);
    await expectLater(service.queue('paper-a',version,{'student-0':3}),throwsStateError);
  });

  test('queue rejects saved mark corrections, foreign students, changed version and locked paper',()async{
    final storage=ExamStorage();
    var status='draft';
    final service=TenantOfflineExam(member:member,storage:storage,currentUid:()=>'teacher-a',
      transport:(action,values)async=>register(status:status,kind:'test',scores:{'student-1':{'score':25}}));
    await service.registerForDisplay('paper-a');
    await expectLater(service.queue('paper-a',version,{'student-1':26}),throwsStateError);
    await expectLater(service.queue('paper-a',version,{'foreign':1}),throwsStateError);
    await expectLater(service.queue('paper-a',version,{'student-0':101}),throwsFormatException);
    await expectLater(service.queue('paper-a','changed',{'student-0':1}),throwsStateError);
    status='released';
    await service.registerForDisplay('paper-a');
    await expectLater(service.queue('paper-a',version,{'student-0':1}),throwsStateError);
    expect(await service.pendingCount(),0);
  });

  test('confirmed chunks are acknowledged while a rejected remainder survives restart',()async{
    final storage=ExamStorage();
    var attempts=0;
    final service=TenantOfflineExam(member:member,storage:storage,currentUid:()=>'teacher-a',
      transport:(action,values)async{
        if(action=='examTeacherRegister')return register(count:205);
        expect(action,'examOfflineSaveMarks');
        expect(values['offlineVersion'],version);
        final scores=values['scores'] as Map,expected=values['expected'] as Map;
        expect(expected.keys.toSet(),scores.keys.toSet());
        expect(expected.values.every((v)=>v==null),isTrue);
        attempts++;
        if(attempts==1){expect(scores.length,200);return {'saved':200};}
        expect(scores.length,5);
        throw StateError('Paper changed');
      });
    await service.registerForDisplay('paper-a');
    expect(await service.queue('paper-a',version,{for(var i=0;i<205;i++)'student-$i':0.0}),205);
    await expectLater(service.syncPending(),throwsStateError);
    expect(await service.pendingCount(),1);
    final restarted=TenantOfflineExam(member:member,storage:storage,currentUid:()=>'teacher-a',
      transport:(action,values)async{
        expect(action,'examOfflineSaveMarks');
        expect((values['scores'] as Map).length,5);
        return {'saved':0};
      });
    expect(await restarted.syncPending(),5);
    expect(await restarted.pendingCount(),0);
  });

  test('authorization rejection never uses cached registers and expired cache cannot reopen',()async{
    final storage=ExamStorage();
    var mode='online',now=DateTime.utc(2026,12,29);
    final service=TenantOfflineExam(member:member,storage:storage,currentUid:()=>'teacher-a',clock:()=>now,
      transport:(action,values)async{
        if(mode=='offline')throw SchoolAdminNetworkError('Offline');
        if(mode=='denied')throw StateError('Permission denied');
        return action=='examTeacherList'?listing():register();
      });
    await service.listForDisplay();
    await service.registerForDisplay('paper-a');
    mode='denied';
    await expectLater(service.registerForDisplay('paper-a'),throwsStateError);
    mode='offline';
    await expectLater(service.registerForDisplay('paper-a'),throwsStateError);
    mode='online';
    await service.registerForDisplay('paper-a');
    now=now.add(const Duration(hours:24));
    mode='offline';
    await expectLater(service.listForDisplay(),throwsStateError);
    await expectLater(service.registerForDisplay('paper-a'),throwsStateError);
  });

  test('wrong school journal or changed signed-in account never submits queued marks',()async{
    final storage=ExamStorage()..journal={'uid':'teacher-a','schoolId':'school-b','kind':'exam','jobs':[]};
    String? uid='teacher-a';
    final service=TenantOfflineExam(member:member,storage:storage,currentUid:()=>uid,
      transport:(action,values)async=>throw StateError('Unexpected server call'));
    await expectLater(service.pendingCount(),throwsFormatException);
    uid='teacher-b';
    await expectLater(service.syncPending(),throwsStateError);
  });
}
