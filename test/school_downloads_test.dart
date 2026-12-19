import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:suffah_high_school/data/school_downloads.dart';
import 'package:suffah_high_school/data/school_change_feed.dart';

void main(){
  test('downloaded student summaries exclude confidential profile fields',(){
    final row=projectSchoolDownloadRow('Students','ST-1',{
      'admissionNo':'ST-1','fullName':'Example student','classId':'C1','rollNo':'4',
      'active':true,'guardianPhone':'private','address':'private',
      'healthNotes':'private','documents':{'private':true},
    });
    expect(row,{'id':'ST-1','admissionNo':'ST-1','fullName':'Example student',
      'classId':'C1','rollNo':'4','active':true});
  });
  test('staff and finance summaries exclude account, payment and private fields',(){
    expect(projectSchoolDownloadRow('Staff','T1',{
      'fullName':'Example teacher','designation':'Teacher','email':'private',
      'phone':'private','salary':1000,'contract':'private',
    }),{'id':'T1','fullName':'Example teacher','designation':'Teacher'});
    for(final category in ['Fee bills','Fee bills · ST-1','Salary bills','My salary bills']){
      expect(projectSchoolDownloadRow(category,'bill',{
        'amountMinor':5000,'paidMinor':0,'month':'2026-12',
        'bankAccount':'private','updatedBy':'private','privateNotes':'private',
      }),{'id':'bill','amountMinor':5000,'paidMinor':0,'month':'2026-12'});
    }
  });
  test('only supported category fields and scalar data are stored',(){
    final time=Timestamp.fromDate(DateTime.utc(2026,12,5));
    final row=projectSchoolDownloadRow('My examinations','E1',{
      'title':'Test','examDate':time,'maxMarks':100,'rosterSnapshot':{'private':true},
      'subject':['invalid'],
    });
    expect(row.keys,unorderedEquals(['id','title','examDate','maxMarks']));
    expect(row['examDate'],time.toDate().toIso8601String());
    expect(schoolDownloadFields('Messages'),isEmpty);
  });
  test('portal cache is fresh only within its explicit lifetime',(){
    final now=DateTime.utc(2026,12,14);
    final freshness=const Duration(minutes:15);
    expect(portalCacheFresh(now.millisecondsSinceEpoch,now,freshness),isTrue);
    expect(portalCacheFresh(now.subtract(freshness).millisecondsSinceEpoch,now,freshness),isFalse);
    expect(portalCacheFresh(now.add(const Duration(seconds:1)).millisecondsSinceEpoch,now,freshness),isFalse);
    expect(portalCacheFresh(null,now,freshness),isFalse);
  });
  test('expiry is bounded and rejects missing and future timestamps',(){
    final now=DateTime.utc(2026,12,5);
    expect(schoolDownloadFresh(now.millisecondsSinceEpoch,now),isTrue);
    expect(schoolDownloadFresh(now.subtract(const Duration(days:7)).millisecondsSinceEpoch,now),isTrue);
    expect(schoolDownloadFresh(now.subtract(const Duration(days:7,seconds:1)).millisecondsSinceEpoch,now),isFalse);
    expect(schoolDownloadFresh(now.add(const Duration(seconds:1)).millisecondsSinceEpoch,now),isFalse);
    expect(schoolDownloadFresh(null,now),isFalse);
  });
  test('retention cannot exceed seven days and preferences are scope-bound',(){
    final now=DateTime.utc(2026,12,5);
    final old=now.subtract(const Duration(days:2)).millisecondsSinceEpoch;
    expect(schoolDownloadFresh(old,now,retentionDays:1),isFalse);
    expect(schoolDownloadFresh(old,now,retentionDays:3),isTrue);
    expect(schoolDownloadRetention(30),7);
    expect(schoolDownloadRetention(1.0),7);
    expect(schoolDownloadFresh(now.subtract(const Duration(days:8)).millisecondsSinceEpoch,now,retentionDays:30),isFalse);
    final policy={'scope':'scope-one','retentionDays':3,'disabled':['Students','Unauthorized']};
    final matching=schoolDownloadPolicy(policy,'scope-one',{'Students','Staff'});
    expect(matching.disabled,{'Students'});
    expect(matching.retentionDays,3);
    final other=schoolDownloadPolicy(policy,'scope-two',{'Students','Staff'});
    expect(other.disabled,isEmpty);
    expect(other.retentionDays,7);
  });
  test('delta detects only changed rows, including removals and reordered rows',(){
    final before=<Map<String,dynamic>>[
      {'id':'A','fullName':'A'},{'id':'B','fullName':'B'},{'id':'C','fullName':'C'},
    ];
    final after=<Map<String,dynamic>>[
      {'id':'A','fullName':'A'},{'id':'B','fullName':'New B'},{'id':'D','fullName':'D'},
    ];
    final delta=compareSchoolDownloads(before,after);
    expect([delta.added,delta.modified,delta.removed],[1,1,1]);
    expect(delta.changedBuckets,{schoolDownloadBucket('B'),schoolDownloadBucket('C'),schoolDownloadBucket('D')});
    expect(compareSchoolDownloads(before,before).changed,isFalse);
    final reorder=compareSchoolDownloads(before,before.reversed.toList());
    expect(reorder.orderChanged,isTrue);
    expect(reorder.changedBuckets,isEmpty);
  });

  group('encrypted checkpoint storage protocol',(){
    const uid='cache-test-user',category='Students',scope='verified-scope';
    const channel=MethodChannel('suffah/attendance_offline');
    final disk=<String,String>{};
    final writes=<String>[];
    bool failManifest=false;
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp((){
      debugDefaultTargetPlatformOverride=TargetPlatform.android;
      disk.clear();writes.clear();failManifest=false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel,(call)async{
          final args=Map<String,dynamic>.from(call.arguments as Map);
          if(call.method=='schoolDownloadFileSizes'){
            final prefix='${args['uid']}/cache_sync_';
            return <String,int>{for(final entry in disk.entries)
              if(entry.key.startsWith(prefix))
                '${entry.key.split('/').last}.bin':utf8.encode(entry.value).length};
          }
          final name=args['name'] as String;
          final key='${args['uid']}/$name';
          if(call.method=='read')return disk[key];
          if(call.method=='write'){
            if(failManifest&&!name.contains('_b'))throw PlatformException(code:'simulated_disk_failure');
            disk[key]=args['data'] as String;
            writes.add(name);
            return true;
          }
          if(call.method=='removeSchoolDownload'){disk.remove(key);return true;}
          throw PlatformException(code:'unexpected_method');
        });
    });
    tearDown((){
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,null);
      debugDefaultTargetPlatformOverride=null;
    });
    final initial=<Map<String,dynamic>>[
      {'id':'A','fullName':'One'},{'id':'B','fullName':'Two'},{'id':'C','fullName':'Three'},
    ];
    test('only one changed shard is written; unchanged and order-only snapshots avoid shard writes',()async{
      expect(await writeSchoolDownloadCheckpointForTest(uid,category,scope,initial),3);
      writes.clear();
      expect(await writeSchoolDownloadCheckpointForTest(uid,category,scope,initial),0);
      expect(writes,isEmpty);
      final next=<Map<String,dynamic>>[
        initial[0],{'id':'B','fullName':'Updated'},initial[2],
      ];
      expect(await writeSchoolDownloadCheckpointForTest(uid,category,scope,next),1);
      expect(writes.length,2); // one shard and its commit manifest
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))!.rows,next);
      expect(await readSchoolDownloadCheckpointForTest(uid,category,'different-scope'),isNull);
      expect(await readSchoolDownloadCheckpointForTest('another-user',category,scope),isNull);
      writes.clear();
      expect(await writeSchoolDownloadCheckpointForTest(uid,category,scope,next.reversed.toList()),0);
      expect(writes.length,1); // only the manifest
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))!.rows,next.reversed.toList());
    });
    test('failed checkpoint leaves previous complete snapshot readable',()async{
      await writeSchoolDownloadCheckpointForTest(uid,category,scope,initial);
      final next=<Map<String,dynamic>>[{'id':'A','fullName':'Changed'},initial[1],initial[2]];
      failManifest=true;
      await expectLater(writeSchoolDownloadCheckpointForTest(uid,category,scope,next),throwsA(isA<PlatformException>()));
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))!.rows,initial);
      failManifest=false;
      expect(await writeSchoolDownloadCheckpointForTest(uid,category,scope,next),1);
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))!.rows,next);
    });
    test('server cursor and encrypted rows commit together, including interrupted writes',()async{
      final checkedAt=DateTime.now().toUtc();
      SchoolFeedResult result(int revision,List<Map<String,dynamic>> rows)=>
        SchoolFeedResult(rows,SchoolFeedCheckpoint(scope:scope,category:category,
          generation:'generation-one',revision:revision,reconciledAt:checkedAt));
      await writeSchoolFeedCheckpointForTest(uid,category,scope,result(10,initial));
      expect((await readSchoolFeedCheckpointForTest(uid,category,scope))?.revision,10);
      expect(await readSchoolFeedCheckpointForTest(uid,category,'other'),isNull);
      final next=<Map<String,dynamic>>[{'id':'A','fullName':'Changed'},initial[1],initial[2]];
      failManifest=true;
      await expectLater(writeSchoolFeedCheckpointForTest(uid,category,scope,result(11,next)),
        throwsA(isA<PlatformException>()));
      expect((await readSchoolFeedCheckpointForTest(uid,category,scope))?.revision,10);
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))?.rows,initial);
      failManifest=false;
      await writeSchoolFeedCheckpointForTest(uid,category,scope,result(11,next));
      expect((await readSchoolFeedCheckpointForTest(uid,category,scope))?.revision,11);
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))?.rows,next);
      writes.clear();
      await writeSchoolFeedCheckpointForTest(uid,category,scope,result(12,next));
      expect(writes.length,1);
      expect((await readSchoolFeedCheckpointForTest(uid,category,scope))?.revision,12);
      await removeSchoolDownloadCategoryForTest(uid,category);
      expect(await readSchoolFeedCheckpointForTest(uid,category,scope),isNull);
    });
    test('cashbook checkpoint supports more than 1000 rows and commits the exact cursor atomically',()async{
      final rows=[for(var i=0;i<1201;i++){'id':'ledger-$i','amountMinor':100}];
      final cursor={'id':'ledger-1200','seconds':1797240000,'nanos':123456789};
      await writeCashbookStorageForTest(uid,scope,rows,{'cursor':cursor});
      final saved=await readCashbookStorageForTest(uid,scope);
      expect(saved?['rows'],rows);expect(saved?['cursor'],cursor);
      expect(await readCashbookStorageForTest(uid,'other-scope'),isNull);
      final next=[...rows,{'id':'ledger-1201','amountMinor':200}];
      final nextCursor={...cursor,'id':'ledger-1201'};
      failManifest=true;
      await expectLater(writeCashbookStorageForTest(uid,scope,next,{'cursor':nextCursor}),throwsA(isA<PlatformException>()));
      expect((await readCashbookStorageForTest(uid,scope))?['cursor'],cursor);
      expect((await readCashbookStorageForTest(uid,scope))?['rows'],rows);
      failManifest=false;
      await writeCashbookStorageForTest(uid,scope,next,{'cursor':nextCursor});
      expect((await readCashbookStorageForTest(uid,scope))?['cursor'],nextCursor);
      expect((await readCashbookStorageForTest(uid,scope))?['rows'],next);
    });
    test('removed records disappear from the committed snapshot and obsolete shard storage',()async{
      await writeSchoolDownloadCheckpointForTest(uid,category,scope,initial);
      final next=[initial[0],initial[2]];
      expect(await writeSchoolDownloadCheckpointForTest(uid,category,scope,next),0);
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))!.rows,next);
      expect(disk.keys.any((key)=>key.contains('_b${schoolDownloadBucket('B')}_')),isFalse);
      await writeSchoolDownloadCheckpointForTest(uid,category,scope,[]);
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))!.rows,isEmpty);
      expect(disk.keys.any((key)=>key.contains('_b')),isFalse);
    });
    test('category usage measures file sizes and removal leaves other categories and outbox untouched',()async{
      await writeSchoolDownloadCheckpointForTest(uid,category,scope,initial);
      await writeSchoolDownloadCheckpointForTest(uid,'Staff',scope,[{'id':'T1','fullName':'Teacher'}]);
      disk['$uid/job_saved']='pending encrypted outbox';
      disk['$uid/cache_roster_C1']='teacher roster';
      disk['$uid/cache_sync_policy']='download preferences';
      final before=await schoolDownloadUsageForTest(uid,['Students','Staff']);
      expect(before.categories['Students'],greaterThan(0));
      expect(before.categories['Staff'],greaterThan(0));
      expect(before.total,before.categories.values.fold<int>(0,(n,size)=>n+size)+utf8.encode('download preferences').length);
      expect((await schoolDownloadUsageForTest('other-user',['Students'])).total,0);
      await removeSchoolDownloadCategoryForTest(uid,'Students');
      final after=await schoolDownloadUsageForTest(uid,['Students','Staff']);
      expect(after.categories['Students'],0);
      expect(after.categories['Staff'],before.categories['Staff']);
      expect(disk['$uid/job_saved'],'pending encrypted outbox');
      expect(disk['$uid/cache_roster_C1'],'teacher roster');
      expect(disk['$uid/cache_sync_policy'],'download preferences');
      expect(await readSchoolDownloadCheckpointForTest(uid,'Students',scope),isNull);
      expect((await readSchoolDownloadCheckpointForTest(uid,'Staff',scope))!.rows.single['id'],'T1');
    });
    test('legacy encrypted category migrates without changing records',()async{
      await writeSchoolDownloadCheckpointForTest(uid,category,scope,initial);
      final manifest=disk.keys.singleWhere((key)=>!key.contains('_b'));
      disk.clear();
      disk[manifest]=jsonEncode({'scope':scope,'category':category,
        'savedAt':DateTime.now().millisecondsSinceEpoch,'truncated':false,'rows':initial});
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))!.rows,initial);
      expect(await writeSchoolDownloadCheckpointForTest(uid,category,scope,initial),3);
      expect((jsonDecode(disk[manifest]!) as Map)['version'],2);
      expect((await readSchoolDownloadCheckpointForTest(uid,category,scope))!.rows,initial);
    });
  });

}
