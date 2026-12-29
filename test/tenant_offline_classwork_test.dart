import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_admin_client.dart';
import 'package:suffah_high_school/data/tenant_teacher_classwork.dart';
import 'package:suffah_high_school/data/tenant_offline_classwork.dart';
import 'package:suffah_high_school/data/tenant_teacher_attendance.dart';

Map<String,dynamic> copy(Map<String,dynamic> data)=>Map<String,dynamic>.from(jsonDecode(jsonEncode(data)) as Map);
class WorkStorage implements TenantAttendanceStorage {
  final cache=<String,Map<String,dynamic>>{};
  Map<String,dynamic>? journal;
  @override Future<Map<String,dynamic>?> readCache(String key)async=>cache[key]==null?null:copy(cache[key]!);
  @override Future<void> writeCache(String key,Map<String,dynamic> value)async{cache[key]=copy(value);}
  @override Future<Map<String,dynamic>?> readOutbox()async=>journal==null?null:copy(journal!);
  @override Future<void> writeOutbox(Map<String,dynamic> value)async{journal=copy(value);}
}
const member=TenantTeacherClasswork(schoolId:'school-a',accountUid:'teacher-a');
final version=List.filled(64,'a').join();
String student(int i)=>'ST-2026-${i.toString().padLeft(4,'0')}';
Map<String,dynamic> listing(String kind)=>{'items':[{'id':'work-a','classId':'class-a','kind':kind,'active':true}]};
Map<String,dynamic> register({String kind='homework',int count=2,bool active=true,double? maximum,Map<String,dynamic> scores=const {}})=>
  {'work':{'classId':'class-a','kind':kind,'active':active,'offlineVersion':version},
   'roster':[for(var i=1;i<=count;i++){'id':student(i),'fullName':'Student $i','rollNo':'$i','guardianName':'','admissionNo':student(i)}],
   'scores':scores,'configured':maximum!=null,'maximum':maximum};

void main(){
 test('independent register synchronization preserves other conflicting work and its maximum',()async{
   final storage=WorkStorage();
   final sent=<String>[];
   final service=TenantOfflineClasswork(member:member,storage:storage,currentUid:()=>'teacher-a',
     transport:(action,values)async{
       if(action=='classworkTeacherRegister')return register();
       expect(action,'classworkOfflineSaveScores');
       sent.add(values['workId'] as String);
       if(values['workId']=='work-a')throw StateError('Maximum marks changed');
       expect(values['maximum'],30);
       expect(values['scores'],{student(1):12.0});
       return {'saved':1};
     });
   await service.registerForDisplay('work-a');
   await service.queue('work-a',version,20,{student(1):0});
   await service.registerForDisplay('work-b');
   await service.queue('work-b',version,30,{student(1):12});
   await expectLater(service.syncPending(),throwsStateError);
   expect(await service.syncPending(workId:'work-b'),1);
   expect(sent,['work-a','work-b']);
   expect(await service.pendingForWork('work-a'),{student(1):{'score':0.0,'maximum':20.0}});
   expect(await service.pendingForWork('work-b'),isEmpty);
   expect(await service.pendingCount(),1);
 });
 test('an online list that revokes the activity prevents reopening its cached roster',()async{
   final storage=WorkStorage();
   var mode='online';
   final service=TenantOfflineClasswork(member:member,storage:storage,currentUid:()=>'teacher-a',
     transport:(action,values)async{
       if(mode=='offline')throw SchoolAdminNetworkError('Offline');
       if(action=='classworkTeacherList')return mode=='revoked'?{'items':[]}:listing('homework');
       return register();
     });
   await service.listForDisplay();
   await service.registerForDisplay('work-a');
   await service.queue('work-a',version,10,{student(1):4});
   mode='revoked';
   expect((await service.listForDisplay()).items,isEmpty);
   mode='offline';
   await expectLater(service.registerForDisplay('work-a'),throwsStateError);
   expect(await service.pendingCount(),1);
 });

 for(final kind in ['homework','assignment','activity']){
  test('$kind downloads and queues zero marks with the selected maximum',()async{
    final storage=WorkStorage();
    var offline=false;
    final service=TenantOfflineClasswork(member:member,storage:storage,currentUid:()=>'teacher-a',
      transport:(action,values)async{
        if(offline)throw SchoolAdminNetworkError('Offline');
        return action=='classworkTeacherList'?listing(kind):register(kind:kind);
      });
    await service.listForDisplay();
    await service.registerForDisplay('work-a');
    offline=true;
    expect((await service.listForDisplay()).offline,isTrue);
    expect(await service.queue('work-a',version,20,{student(1):0}),1);
    final loaded=await service.registerForDisplay('work-a');
    expect(loaded.offline,isTrue);
    expect(loaded.pending,{student(1):{'score':0.0,'maximum':20.0}});
    await expectLater(service.queue('work-a',version,10,{student(2):5}),throwsStateError);
  });
 }
 test('configured maximum, saved scores, roster and definition cannot be changed locally',()async{
   final storage=WorkStorage();
   var active=true;
   final service=TenantOfflineClasswork(member:member,storage:storage,currentUid:()=>'teacher-a',
     transport:(action,values)async=>register(active:active,maximum:10,scores:{student(1):{'score':7,'maximum':10}}));
   await service.registerForDisplay('work-a');
   await expectLater(service.queue('work-a',version,20,{student(2):5}),throwsStateError);
   await expectLater(service.queue('work-a',version,10,{student(1):8}),throwsStateError);
   await expectLater(service.queue('work-a',version,10,{student(3):5}),throwsStateError);
   await expectLater(service.queue('work-a','changed',10,{student(2):5}),throwsStateError);
   await expectLater(service.queue('work-a',version,10,{student(2):11}),throwsFormatException);
   active=false;
   await service.registerForDisplay('work-a');
   await expectLater(service.queue('work-a',version,10,{student(2):5}),throwsStateError);
   expect(await service.pendingCount(),0);
 });
 test('confirmed chunks are acknowledged and rejected remainder survives restart',()async{
   final storage=WorkStorage();
   var attempts=0;
   final service=TenantOfflineClasswork(member:member,storage:storage,currentUid:()=>'teacher-a',
     transport:(action,values)async{
       if(action=='classworkTeacherRegister')return register(count:205);
       expect(action,'classworkOfflineSaveScores');
       expect(values['maximum'],20);
       expect(values['offlineVersion'],version);
       final scores=values['scores'] as Map;
       attempts++;
       if(attempts==1){expect(scores.length,200);return {'saved':200};}
       expect(scores.length,5);
       throw StateError('Maximum marks changed');
     });
   await service.registerForDisplay('work-a');
   expect(await service.queue('work-a',version,20,{for(var i=1;i<=205;i++)student(i):0.0}),205);
   await expectLater(service.syncPending(),throwsStateError);
   expect((await service.pendingForWork('work-a')).length,5);
   final restarted=TenantOfflineClasswork(member:member,storage:storage,currentUid:()=>'teacher-a',
     transport:(action,values)async{
       expect(action,'classworkOfflineSaveScores');
       expect((values['scores'] as Map).length,5);
       expect(values['maximum'],20);
       return {'saved':0};
     });
   expect(await restarted.syncPending(workId:'work-a'),5);
   expect(await restarted.pendingCount(),0);
 });
 test('expired downloads and explicit permission denial fail closed',()async{
   final storage=WorkStorage();
   var mode='online',now=DateTime.utc(2026,12,29);
   final service=TenantOfflineClasswork(member:member,storage:storage,currentUid:()=>'teacher-a',clock:()=>now,
     transport:(action,values)async{
       if(mode=='offline')throw SchoolAdminNetworkError('Offline');
       if(mode=='denied')throw StateError('Permission denied');
       return action=='classworkTeacherList'?listing('homework'):register();
     });
   await service.listForDisplay();
   await service.registerForDisplay('work-a');
   mode='denied';
   await expectLater(service.registerForDisplay('work-a'),throwsStateError);
   mode='offline';
   await expectLater(service.registerForDisplay('work-a'),throwsStateError);
   mode='online';
   await service.registerForDisplay('work-a');
   now=now.add(const Duration(hours:24));
   mode='offline';
   await expectLater(service.listForDisplay(),throwsStateError);
   await expectLater(service.registerForDisplay('work-a'),throwsStateError);
 });
 test('wrong school journal and changed account cannot synchronize',()async{
   final storage=WorkStorage()..journal={'uid':'teacher-a','schoolId':'school-b','kind':'classwork','jobs':[]};
   String? uid='teacher-a';
   final service=TenantOfflineClasswork(member:member,storage:storage,currentUid:()=>uid,
     transport:(action,values)async=>throw StateError('Unexpected server call'));
   await expectLater(service.pendingCount(),throwsFormatException);
   uid='teacher-b';
   await expectLater(service.syncPending(),throwsStateError);
 });
}
