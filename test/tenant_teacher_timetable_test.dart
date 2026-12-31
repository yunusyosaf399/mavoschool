import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/tenant_teacher_timetable.dart';

const staff='EMP-2026-0001';
Map<String,dynamic> fixture()=> {
 'staffId':staff,
 'year':{'id':'y1','title':'2026','status':'active','start':'2026-01-01','end':'2026-12-31'},
 'schedule':{'id':'s1','mode':'daily','status':'active','days':[1,2,3,4,5],'fridayEnd':720},
 'revision':2,
 'branding':{'name':'Registered School','address':'School address','phone':'123','email':'school@example.test','privateNotes':'excluded'},
 'items':[{'id':'p1','staffId':staff,'classId':'c','className':'Grade 1','subjectId':'math','subject':'Math','assignmentId':'a1','weekday':1,'startMinute':720,'endMinute':780}],
};
TeacherTimetableData parse(Map<String,dynamic> data,{bool substitutions=false})=>TeacherTimetableData.fromData(data,staffId:staff,substitutions:substitutions);
void main(){
 test('daily periods retain original Friday half-day rules and registered print identity',(){
   final data=parse(fixture());
   expect(data.schedule!.actualDays(data.items.single),[1,2,3,4]);
   expect(data.branding.name,'Registered School');
   expect(data.branding.phones,'123');
   expect(data.brandingData.containsKey('privateNotes'),isFalse);
   expect(data.items.single['_recordId'],'p1');
 });
 test('foreign employee, archived schedules and invalid periods fail closed',(){
   final data=fixture();
   expect(()=>parse({...data,'staffId':'EMP-2026-0002'}),throwsStateError);
   final item=(data['items'] as List).single as Map;
   expect(()=>parse({...data,'items':[{...item,'staffId':'EMP-2026-0002'}]}),throwsFormatException);
   expect(()=>parse({...data,'items':[{...item,'endMinute':720}]}),throwsFormatException);
   expect(()=>parse({...data,'schedule':{...data['schedule'],'status':'archived'}}),throwsFormatException);
   expect(()=>parse({...data,'items':[item,item]}),throwsFormatException);
 });
 test('changed timetable revision, school branding and assigned periods invalidate print snapshot',(){
   final initial=parse(fixture());
   expect(initial.matches(parse(fixture())),isTrue);
   final data=fixture();
   expect(initial.matches(parse({...data,'revision':3})),isFalse);
   expect(initial.matches(parse({...data,'branding':{'name':'Changed school'}})),isFalse);
   expect(initial.matches(parse({...data,'items':[]})),isFalse);
 });
 test('substitution notices retain stale status and allow empty active schedule',(){
   final data=fixture();
   final notice={'id':'n1','classId':'c','className':'Grade 1','subject':'Math','periodId':'p1','date':'2026-12-01','startMinute':480,'endMinute':540,'scheduleId':'s1','timetableRevision':1,'stale':true};
   expect(parse({...data,'items':[notice]},substitutions:true).items.single['stale'],isTrue);
   expect(()=>parse({...data,'items':[{...notice,'stale':false}]},substitutions:true),throwsFormatException);
   expect(parse({...data,'schedule':null,'revision':-1,'items':[notice]},substitutions:true).schedule,isNull);
   expect(parse({...data,'schedule':null,'revision':-1,'items':[]}).items,isEmpty);
 });
}
