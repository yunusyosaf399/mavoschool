import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:suffah_high_school/data/database_usage.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late bool owner;
  late DatabaseUsage usage;
  const key='database_usage_v1';
  DatabaseUsage newUsage()=>DatabaseUsage.forTesting(clock:()=>now,ownerCheck:()=>owner);
  setUp((){
    SharedPreferences.setMockInitialValues({});
    now=DateTime.utc(2026,12,6,10);
    owner=true;
    usage=newUsage();
  });
  tearDown(()=>usage.dispose());

  test('counts separate metrics and modules without counting invalid inputs',()async{
    await usage.initialize();
    usage.record('Finance payments',reads:2,writes:3);
    usage.record('Finance payments',reads:4,cacheHits:1);
    usage.record('Timetable',deletes:5,writes:1);
    usage.record('Finance payments',reads:-9);
    usage.record('Unknown private label',reads:100);
    expect(usage.totals(),{
      'Finance payments':{'reads':6,'writes':3,'cacheHits':1},
      'Timetable':{'deletes':5,'writes':1},
    });
  });
  test('day rollover, month boundaries and zero-filled daily series',()async{
    now=DateTime.utc(2026,11,30,23,59);
    usage.record('Analytics',reads:9);
    now=DateTime.utc(2026,12,1);
    usage.record('Analytics',reads:12);
    now=DateTime.utc(2026,12,3);
    usage.record('Analytics',reads:4);
    await usage.initialize();
    expect(usage.totals()['Analytics']?['reads'],4);
    expect(usage.totals(month:true)['Analytics']?['reads'],16);
    expect(usage.daily('reads',days:4),{
      '2026-11-30':9,'2026-12-01':12,'2026-12-02':0,'2026-12-03':4,
    });
  });
  test('non-owner cannot record or inspect existing counters',()async{
    usage.record('Analytics',reads:8);
    await usage.initialize();
    owner=false;
    usage.record('Analytics',reads:50);
    expect(usage.totals(),isEmpty);
    expect(usage.daily('reads',days:1).values.single,0);
    owner=true;
    expect(usage.totals()['Analytics']?['reads'],8);
  });
  test('flush waits for initialization and counters survive recreation',()async{
    usage.record('Attendance writes',writes:21);
    await usage.flush();
    final restored=newUsage();
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.totals()['Attendance writes']?['writes'],21);
    final raw=(await SharedPreferences.getInstance()).getString(key)!;
    expect(jsonDecode(raw),{'2026-12-06':{'Attendance writes':{'writes':21}}});
  });
  test('retention prunes old and future days and ignores unsupported data',()async{
    SharedPreferences.setMockInitialValues({key:jsonEncode({
      '2026-10-01':{'Analytics':{'reads':99}},
      '2026-12-07':{'Analytics':{'reads':99}},
      '2026-12-06':{'Analytics':{'reads':5,'writes':-1,'unknown':7},'unknown module':{'reads':9}},
      '2026-12-05':{'Analytics':{'reads':'not a count'}},
    })});
    usage.record('Analytics',reads:3);
    await usage.flush();
    expect(usage.totals(month:true),{'Analytics':{'reads':8}});
    final saved=jsonDecode((await SharedPreferences.getInstance()).getString(key)!) as Map;
    expect(saved.keys,['2026-12-06']);
  });
  test('malformed local JSON does not prevent further recording',()async{
    SharedPreferences.setMockInitialValues({key:'invalid json'});
    await usage.initialize();
    usage.record('Timetable',deletes:2);
    expect(usage.totals()['Timetable']?['deletes'],2);
  });
  test('individual counters saturate and invalid chart requests fail',()async{
    usage.record('Analytics',reads:1000000000);
    usage.record('Analytics',reads:30);
    await usage.initialize();
    expect(usage.totals()['Analytics']?['reads'],1000000000);
    expect(()=>usage.daily('reads',days:32),throwsArgumentError);
    expect(()=>usage.daily('invalid'),throwsArgumentError);
  });
}
