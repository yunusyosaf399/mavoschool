import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/grade_policy.dart';
import 'package:suffah_high_school/data/grade_policy_repository.dart';
import 'package:suffah_high_school/data/dmc_print_documents.dart';
import 'package:suffah_high_school/data/authorization_storage.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  final policy=GradePolicy(name:'School policy',weights:{...defaultGradeWeights,'term':60,'homework':10,'assignment':10,'attendance':10,'activities':10},thresholds:defaultGradeThresholds);
  test('weighted results use actual score and configured percentage',(){
    expect(policy.problem,isNull);
    final scores={'term':const GradeScore(80,100),'homework':const GradeScore(8,10),'assignment':const GradeScore(15,20),'attendance':const GradeScore(18,20),'activities':const GradeScore(10,10)};
    expect(calculateWeightedGrade(policy,scores),82.5);
    expect(policy.grade(82.5),'A');
    scores.remove('homework');
    expect(calculateWeightedGrade(policy,scores),isNull);
    scores['homework']=const GradeScore(0,10);
    expect(calculateWeightedGrade(policy,scores),74.5);
  });
  test('invalid policy, double counted term or scores rejected',(){
    expect(GradePolicy(name:'Invalid',weights:{...defaultGradeWeights,'attendance':5},thresholds:defaultGradeThresholds).problem,isNotNull);
    expect(GradePolicy(name:'Invalid',weights:{...defaultGradeWeights,'term':50,'first':50},thresholds:defaultGradeThresholds).problem,isNotNull);
    expect(GradeScore.parse({'obtained':101,'maximum':100}),isNull);
    expect(GradeScore.parse({'obtained':0,'maximum':100})?.percent,0);
  });
  test('serial unique by examination and class, stable on reprint',(){
    expect(dmcSerial('2026_first','grade-4-a','ST-001'),dmcSerial('2026_first','grade-4-a','ST-001'));
    expect(dmcSerial('2026_first','grade-4-a','ST-001'),isNot(dmcSerial('2026_mid','grade-4-a','ST-001')));
    expect(dmcDocumentId('2026_first','grade-4-a','ST-001'),'2026_first__grade-4-a__ST-001');
    expect(()=>dmcDocumentId('a__b','c','d'),throwsArgumentError);
  });
  test('certificate badge always appears; only top three receive one winner badge',(){
    expect(DmcPrintDocuments.badgeKinds(1,9),[0,1]);
    expect(DmcPrintDocuments.badgeKinds(3,2),[0,2]);
    expect(DmcPrintDocuments.badgeKinds(3,3),[0,3]);
    expect(DmcPrintDocuments.badgeKinds(4,9),[0]);
    expect(DmcPrintDocuments.badgeKinds(null,null),[0]);
    expect(DmcPrintDocuments.badgeKindForPath('assets/exame/1st winner.png'),1);
    expect(DmcPrintDocuments.badgeKindForPath('assets/exame/2nd winner badge.PNG'),2);
    expect(DmcPrintDocuments.badgeKindForPath('assets/exame/3rd-winner.svg'),3);
    expect(DmcPrintDocuments.badgeKindForPath('assets/exame/Certificate Badge.png'),0);
    expect(DmcPrintDocuments.badgeKindForPath('assets/exame/4th winner.png'),isNull);
    expect(DmcPrintDocuments.badgeKindForPath('assets/exam/1st winner.png'),isNull);
  });
  test('one student snapshot includes actual and calculated totals and two pages per PDF certificate',()async{
    const student=DmcRosterStudent('ST-001','Jalal Khan','Malal Khan','1');
    final context=DmcContext(cycleId:'2026_first',classId:'grade-4-a',className:'Grade 4 – A',title:'First Term',year:'2026–2027',policyId:'p1',
      policy:GradePolicy(name:'Exam only',weights:defaultGradeWeights,thresholds:defaultGradeThresholds),start:'2026-04-01',end:'2026-06-30',
      roster:[student],subjects:const [DmcSubject('math','Mathematics'),DmcSubject('english','English')],
      scores:{student.id:{'math':{'term':const GradeScore(80,100)},'english':{'term':const GradeScore(45,50)}}},manual:{},cards:{});
    expect(context.missing(student.id),isEmpty);
    final card={...context.snapshot(student),'issueDate':'2026-07-01'};
    expect(card['actualTotal'],125);expect(card['actualMaximum'],150);expect(card['calculatedTotal'],170);
    expect(card['percentage'],85);expect(card['grade'],'A');
    final bytes=await DmcPrintDocuments.build([card,{...card,'classPosition':3,'classSize':5,'schoolPosition':9,'schoolSize':20}]);
    // A full class timetable must still fit two pages with the relocated awards.
    final manySubjects=List.generate(24,(i)=>{...gradeMap((card['subjects'] as List).first),'subject':'Subject '+(i+1).toString()});
    final dense=await DmcPrintDocuments.build([{...card,'subjects':manySubjects,'classPosition':1,'classSize':5}]);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(dense)).length,2);
    final signature=AppliedAuthorization(signature:const AuthorizationImage(kind:'signature',slot:1,name:'Test Authorized Officer',role:'Principal',version:'test'),signatureBytes:base64Decode('iVBORw0KGgoAAAANSUhEUgAAACAAAAAMCAYAAAADFL+5AAAAcUlEQVR4nGNgGOmAkZACEY2A/zD2mxsbCKonFTARazk2Pjb1hNQQ7QBSfY6snhSHYDUYl+UwcXQHYVNPrAdYiLUcF8ClHpvDsZlJ0Cf4LCTFobjMZ8InSQwgVS26eiZ6WY5THyzFkpJ9SM1q9DeQBAAA9fpZUgj4vEAAAAAASUVORK5CYII='));
    final controller=AppliedAuthorization(signature:const AuthorizationImage(kind:'signature',slot:4,name:'Test Controller',role:'Controller of Examination',version:'test'),signatureBytes:signature.signatureBytes);
    final signed=await DmcPrintDocuments.build([{...card,'subjects':manySubjects,'classPosition':1,'classSize':5}],authorization:signature,controllerAuthorization:controller);
    final controllerOnly=await DmcPrintDocuments.build([card],controllerAuthorization:controller);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(controllerOnly)).length,2);
    await expectLater(DmcPrintDocuments.build([card],authorization:controller),throwsArgumentError);
    await expectLater(DmcPrintDocuments.build([card],controllerAuthorization:signature),throwsArgumentError);
    expect(signed.take(4),[37,80,68,70]);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(signed)).length,2,reason:'Signing must preserve two-page DMC layout');
    await expectLater(DmcPrintDocuments.build([card],authorization:const AppliedAuthorization(badge:AuthorizationImage(kind:'badge',slot:1,name:'Test seal',role:'School seal',version:'test'))),throwsArgumentError);
    await expectLater(DmcPrintDocuments.build([card],authorization:const AppliedAuthorization(signature:AuthorizationImage(kind:'signature',slot:1,name:'Missing image',role:'Principal',version:'test'))),throwsArgumentError);
    expect(bytes.take(4),[37,80,68,70]);
    final pdf=latin1.decode(bytes);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf).length,4);
    final registered=await DmcPrintDocuments.build([{...card,'branding':{'name':'Registered School','address':'School Street','phones':'123'},'subjects':manySubjects,'classPosition':1,'classSize':5}],registeredSchool:true);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(registered)).length,2);
    await expectLater(DmcPrintDocuments.build([card],registeredSchool:true),throwsStateError);
    final before=jsonEncode(card);
    final clock=Stopwatch()..start();
    final batch=await DmcPrintDocuments.build([for(var i=0;i<10;i++){...card,'serial':'TEST-'+i.toString()}]);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(batch)).length,20);
    expect(jsonEncode(card),before,reason:'Rendering must not mutate the issued snapshot');
    // Synthetic measurement only, not a physical-device latency promise.
    // ignore: avoid_print
    print('DMC synthetic 10-card batch: ${clock.elapsedMilliseconds} ms, ${batch.length} bytes');
  });
}
