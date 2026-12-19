import 'dart:typed_data';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/chat_local_cache.dart';
import 'package:suffah_high_school/data/voice_cache.dart';

void main(){
  test('chat projection restores text, attachments and nanosecond timestamps',(){
    final row=LocalChatMessage('m',{'kind':'file','createdAt':Timestamp(100,123456789),
      'attachment':{'bytes':Blob(Uint8List.fromList([1,2,3])),'name':'file.pdf'}});
    final restored=LocalChatMessage.fromMap(row.toMap());
    expect(restored.id,'m');
    expect((restored.data['createdAt'] as Timestamp).nanoseconds,123456789);
    expect((restored.data['attachment']['bytes'] as Blob).bytes,[1,2,3]);
  });
  test('cache merges older overlap but removes hidden and replaced rows',(){
    LocalChatMessage row(String id,int time)=>LocalChatMessage(id,{'createdAt':Timestamp(time,0)});
    final old=[row('b',2),row('a',1),row('hidden',0)];
    final current=[row('c',3),row('b',2)];
    expect(mergeChatCacheWindow(old,current,{'hidden'},completeWindow:false).map((r)=>r.id),['c','b','a']);
    expect(mergeChatCacheWindow(old,current,{},completeWindow:true).map((r)=>r.id),['c','b']);
    expect(mergeChatCacheWindow(old,[row('d',4)],{},completeWindow:false).map((r)=>r.id),['d']);
  });
  test('delivery acknowledgments persist across sessions and read upgrades once',()async{
    Map<String,dynamic>? disk;
    ChatReceiptCache cache()=>ChatReceiptCache(load:(_)async=>disk,
      save:(_,value)async{disk=value;},current:(_)=>true);
    var c=cache(),commits=0;
    Future<void> commit(int _)async{commits++;}
    await Future.wait([c.run('u','t','m',1,commit),c.run('u','t','m',1,commit)]);
    expect(commits,1);
    c=cache();
    await c.run('u','t','m',1,commit);
    expect(commits,1);
    await c.run('u','t','m',2,commit);
    await c.run('u','t','m',2,commit);
    expect(commits,2);
    await c.run('u','t','m',3,commit);
    expect(commits,3);
  });
  test('failed playback receipt persists for later retry and is not marked done',()async{
    Map<String,dynamic>? disk;
    ChatReceiptCache cache()=>ChatReceiptCache(load:(_)async=>disk,
      save:(_,value)async{disk=value;},current:(_)=>true);
    final c=cache();
    await expectLater(c.run('u','t','m',3,(_)async=>throw StateError('offline')),throwsStateError);
    expect((disk!['done'] as Map).containsKey('t/m'),isFalse);
    expect(disk!['pending']['t/m'],3);
    var commits=0;
    await cache().flush('u','t',(id,level)async{expect(id,'m');expect(level,3);commits++;});
    expect(commits,1);
    expect((disk!['pending'] as Map).isEmpty,isTrue);
  });
  test('offline playback queues one durable receipt without a server call',()async{
    Map<String,dynamic>? disk;
    ChatReceiptCache cache()=>ChatReceiptCache(load:(_)async=>disk,
      save:(_,value)async{disk=value;},current:(_)=>true);
    final c=cache();
    await c.defer('u','t','m',3);
    await c.defer('u','t','m',3);
    expect(disk!['pending'],{'t/m':3});
    var commits=0;
    await cache().flush('u','t',(id,level)async{expect(id,'m');expect(level,3);commits++;});
    expect(commits,1);
    expect(disk!['pending'],isEmpty);
  });
  test('retained voice cache rejects expired, malformed and one-play audio',(){
    final now=DateTime.utc(2026,12,17);
    final payload={'audio':base64Encode([1,2,3]),'expiry':now.add(const Duration(days:7)).millisecondsSinceEpoch,'mode':'7days'};
    expect(retainedVoiceBytes(payload,now:now),[1,2,3]);
    expect(retainedVoiceBytes({...payload,'mode':'played'},now:now),isNull);
    expect(retainedVoiceBytes({...payload,'audio':'!!'},now:now),isNull);
    expect(retainedVoiceBytes(payload,now:now.add(const Duration(days:8))),isNull);
  });
  test('voice retention header requires valid unexpired metadata',(){
    expect(voiceRetentionHeaders({}),isNull);
    expect(voiceRetentionHeaders({'x-school-voice-expires':'2000-01-01T00:00:00Z','x-school-voice-mode':'14days'}),isNull);
    final expiry=DateTime.now().add(const Duration(days:7)).toUtc();
    expect(voiceRetentionHeaders({'x-school-voice-expires':expiry.toIso8601String(),'x-school-voice-mode':'7days'})?.mode,'7days');
  });
}
