import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/bilingual_admission_pdf.dart';
import 'package:suffah_high_school/data/teacher_contract_policy.dart';
import 'package:suffah_high_school/data/staff_admin_documents.dart';
import 'package:suffah_high_school/data/staff_experience_letter.dart';
import 'package:suffah_high_school/screens/staff_experience_letter_dialog.dart';
import 'package:flutter/material.dart';
import 'package:suffah_high_school/data/staff_repository.dart';
import 'package:suffah_high_school/data/student_id_cards.dart';

void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 const staff=StaffMember(id:'e1',staffNo:'EMP-2026-0001',fullName:'Example Teacher',roleType:'teacher',designation:'Science teacher',phone:'Private phone',active:true,joinDate:'2026-01-01');
 const old=StaffMember(id:'e2',staffNo:'EMP-2026-0002',fullName:'Former Teacher',roleType:'teacher',designation:'Teacher',phone:'',active:false);
 test('blank forms contain no staff values, contract decisions are manual',(){
   for(final k in StaffDocumentKind.values.where((k)=>k.blankAllowed)){
     expect(makeStaffDocument(k,blank:true,staff:staff).sections.expand((s)=>s.fields).every((f)=>f.value.isEmpty),isTrue);
   }
   expect(()=>makeStaffDocument(StaffDocumentKind.contract,blank:false,staff:staff),throwsArgumentError);
   final r=makeStaffDocument(StaffDocumentKind.contract,blank:true);
   expect(r.sections.last.fields.every((f)=>f.value.isEmpty),isTrue);
   expect(r.note,contains('Draft'));
   expect(()=>makeStaffDocument(StaffDocumentKind.verification,blank:false,staff:old),throwsArgumentError);
   expect(staffIdQr(staff),'SUFFAH-STAFF:EMP-2026-0001');
 });
 test('teacher policy includes all 13 bilingual sections and each approved clause',(){
   expect(teacherPolicy.where((r)=>r.heading).length,13);
   expect(teacherPolicy.where((r)=>!r.heading).length,55);
   expect(teacherPolicy.every((r)=>r.en.isNotEmpty&&r.ur.isNotEmpty),isTrue);
   expect(contractIdentityFields.keys,containsAll(['Employee name','CNIC / identity number','Phone','Email','Address']));
   expect(contractPayFields.keys,containsAll(['Basic salary (PKR)','Allowances / benefits']));
 });
 test('typed teacher contract renders the same multi-page policy as handwritten mode',()async{
   final bytes=await BilingualAdmissionPdf.buildEmploymentContract(values:{
     'Employee name':'محمد علی','Designation':'Teacher','Basic salary (PKR)':'38000',
     'Phone':'03000000000','Address':'Sakhra, Swat','Joining date':'2026-12-13',
   });
   expect(bytes.take(4),[37,80,68,70]);
   expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,greaterThanOrEqualTo(5));
 },timeout:const Timeout(Duration(minutes:2)));
 test('staff forms and letters produce PDFs',()async{
   for(final k in StaffDocumentKind.values.where((k)=>k!=StaffDocumentKind.idCard&&k!=StaffDocumentKind.experience)){
     final bytes=await StaffAdminPdf.build(makeStaffDocument(k,blank:k.blankAllowed,staff:staff));
     expect(bytes.take(4),[37,80,68,70],reason:k.name);
   }
 });
 test('experience letter requires verified service and never infers performance',(){
   StaffExperienceLetter letter(ExperiencePerformance p,{String paragraph='',bool confirmed=true,DateTime? end})=>StaffExperienceLetter(
     name:staff.fullName,designation:staff.designation,from:DateTime(2026,1,1),to:end??DateTime(2026,2,1),issued:DateTime(2026,3,1),
     performance:p,paragraph:paragraph,confirmed:confirmed);
   final neutral=letter(ExperiencePerformance.factual);
   expect(neutral.opening,startsWith('This is to certify that Example Teacher'));
   expect(neutral.opening,contains('1 January 2026'));
   expect(neutral.assessment,isEmpty);
   expect(letter(ExperiencePerformance.excellent).assessment,contains('excellent'));
   expect(letter(ExperiencePerformance.custom,paragraph:'Verified laboratory work.').assessment,'Verified laboratory work.');
   expect(()=>letter(ExperiencePerformance.custom),throwsArgumentError);
   expect(()=>letter(ExperiencePerformance.good,confirmed:false),throwsArgumentError);
   expect(()=>letter(ExperiencePerformance.factual,end:DateTime(2025,1,1)),throwsArgumentError);
   expect(()=>makeStaffDocument(StaffDocumentKind.experience,blank:false,staff:staff),throwsArgumentError);
 });
 test('formal default and custom experience letters generate single-page PDFs',()async{
   for(final mode in [ExperiencePerformance.good,ExperiencePerformance.custom]){
     final letter=StaffExperienceLetter(name:staff.fullName,designation:staff.designation,from:DateTime(2026,1,1),
       to:DateTime(2026,2,1),issued:DateTime(2026,3,1),performance:mode,confirmed:true,
       paragraph:mode==ExperiencePerformance.custom?'The employee contributed to laboratory activities.':'');
     final bytes=await StaffExperiencePdf.build(letter);
     expect(bytes.take(4),[37,80,68,70]);
     expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,1);
   }
 });
 testWidgets('experience editor defaults to factual wording and requires confirmation',(tester)async{
   await tester.pumpWidget(MaterialApp(home:Scaffold(body:StaffExperienceLetterDialog(staff:staff))));
   await tester.pumpAndSettle();
   expect(find.text('Service verification only'),findsOneWidget);
   expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton,'Preview certificate')).onPressed,isNull);
   expect(find.text('Service end / through'),findsOneWidget);
 });
 test('staff ID cards have two sides and reject inactive records',()async{
   final o=StaffCardOptions(issued:DateTime(2026,1,1),validUntil:DateTime(2027,1,1));
   await expectLater(StaffIdCards.build([old],o),throwsArgumentError);
   final bytes=await StaffIdCards.build([staff],o);
   expect(bytes.take(4),[37,80,68,70]);
   expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,2);
   final individual=await StaffIdCards.build([staff],StaffCardOptions(issued:o.issued,validUntil:o.validUntil,layout:StudentIdLayout.individual));
   expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(individual)).length,2);
 });
}
