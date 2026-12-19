import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_search_directory.dart';
import 'package:suffah_high_school/data/search_report_repository.dart';
import 'package:suffah_high_school/data/school_repository.dart';
import 'package:suffah_high_school/data/staff_repository.dart';
import 'package:suffah_high_school/screens/record_search_pages.dart';
import 'package:suffah_high_school/data/academic_print_documents.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  const directory=SchoolSearchDirectory([],[],[]);
  const student=StudentRecord(id:'ST1',admissionNo:'1001',fullName:'Example Student',classId:'c1',guardianName:'',guardianPhone:'',gender:'',rollNo:'10001',active:true);
  const teacher=StaffMember(id:'EMP1',staffNo:'EMP1',fullName:'Example Teacher',roleType:'teacher',designation:'Teacher',phone:'',active:true);
  test('search supports multi-term names and action keywords',(){
    expect(schoolSearchMatches('invoice student',['Example Student','Print invoice']),isTrue);
    expect(schoolSearchMatches('EMP1 salary',['EMP1 Teacher','Salary report']),isTrue);
    expect(schoolSearchMatches('missing',['Example Student']),isFalse);
  });
  test('owner access actions are not offered to principals or IT administrators',(){
    final owner=SchoolRecordSearch('owner',{},directory);
    final principal=SchoolRecordSearch('principal',{'principal_exams':false,'principal_syllabus':false},directory);
    final it=SchoolRecordSearch('it_admin',{},directory);
    expect(owner.staffActions(teacher).map((a)=>a.id),contains('access'));
    expect(principal.staffActions(teacher).map((a)=>a.id),isNot(contains('access')));
    expect(it.staffActions(teacher).map((a)=>a.id),isNot(contains('access')));
    expect(principal.studentActions(student).map((a)=>a.id),isNot(contains('result')));
    expect(owner.studentActions(student).map((a)=>a.id),containsAll(['profile','fees','invoice','certificate','result','attendance']));
  });
  test('calendar year and December boundaries do not include next year',(){
    const year=SearchReportPeriod(2026,0),dec=SearchReportPeriod(2026,12);
    expect(year.firstMonth,'2026-01');expect(year.nextMonth,'2027-01');
    expect(dec.firstMonth,'2026-12');expect(dec.nextMonth,'2027-01');
    expect(dec.end,DateTime(2027));
  });
  test('search report PDF renders branded report',()async{
    const report=SearchReport('Released results / DMC','Example Student · 2026',['Subject','Score'],[['Math','90']],metrics:{'Released papers':'1'});
    final pdf=await AcademicPrintDocuments.searchReport(report);
    expect(pdf.take(4),[37,80,68,70]);
  });
}
