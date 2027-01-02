import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/tenant_teacher_syllabus.dart';

const staff='EMP-2026-0001';
Map<String,dynamic> summary()=>{'assignmentId':'a1','classId':'c','subjectId':'math','className':'Grade 1','subject':'Math','topicCount':1,'completion':0.5};
Map<String,dynamic> base()=>{'staffId':staff,'year':{'id':'y1','title':'2026–2027','status':'active','start':'2026-01-01','end':'2027-01-01','terms':['First Term']}};
Map<String,dynamic> detail()=>{...base(),'assignment':summary(),'plan':{...summary(),'yearId':'y1','published':true,'topics':[{'id':'t1','chapter':'Numbers','topic':'Addition','periods':4}]},'progress':{'completed':[],'partial':{'t1':50},'note':'Half taught','updatedAt':null},'lessons':[],'dailyLessons':[],'revisions':[],'progressHistory':[]};
void main(){
 test('valid assigned curriculum summaries and details preserve weighted progress',(){
   expect(TenantTeacherSyllabus.validate({...base(),'items':[summary()]},staffId:staff)['items'],hasLength(1));
   final d=TenantTeacherSyllabus.validate(detail(),staffId:staff,yearId:'y1',assignmentId:'a1');
   expect(d['progress']['partial'],{'t1':50});
 });
 test('wrong teacher, wrong year and foreign assignment are rejected',(){
   expect(()=>TenantTeacherSyllabus.validate({...base(),'staffId':'EMP-2026-0002','items':[]},staffId:staff),throwsStateError);
   expect(()=>TenantTeacherSyllabus.validate(detail(),staffId:staff,yearId:'old',assignmentId:'a1'),throwsFormatException);
   expect(()=>TenantTeacherSyllabus.validate(detail(),staffId:staff,yearId:'y1',assignmentId:'a2'),throwsStateError);
 });
 test('invalid summary progress and duplicate assignments are rejected',(){
   expect(()=>TenantTeacherSyllabus.validate({...base(),'items':[{...summary(),'completion':1.5}]},staffId:staff),throwsFormatException);
   expect(()=>TenantTeacherSyllabus.validate({...base(),'items':[summary(),summary()]},staffId:staff),throwsFormatException);
 });
 test('invalid progress topic and completed/partial overlap are rejected',(){
   expect(()=>TenantTeacherSyllabus.validate({...detail(),'progress':{'completed':[],'partial':{'foreign':50}}},staffId:staff,assignmentId:'a1'),throwsFormatException);
   expect(()=>TenantTeacherSyllabus.validate({...detail(),'progress':{'completed':['t1'],'partial':{'t1':50}}},staffId:staff,assignmentId:'a1'),throwsFormatException);
 });
}
