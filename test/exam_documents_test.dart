import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/exam_documents_repository.dart';
import 'package:suffah_high_school/data/exam_document_print.dart';
import 'package:suffah_high_school/data/grade_policy.dart';
import 'package:suffah_high_school/data/school_print_identity.dart';

final policy=GradePolicy(name:'School policy',weights:defaultGradeWeights,thresholds:defaultGradeThresholds);
ExamDocumentPaper paper({String id='paper-1',String subject='Mathematics'})=>ExamDocumentPaper(id,{
  'cycleId':'term-2026','sessionTitle':'Final Term 2026','category':'Final Term','kind':'term',
  'classId':'grade8','className':'Grade 8 A','subject':subject,'paperType':'Theory',
  'examDate':'2026-12-10','startMinute':540,'endMinute':600,'maxMarks':100,'active':true,
  'expectedStudentIds':['a','b','c'],'rosterSnapshot':{
    'a':{'fullName':'Example Student','rollNo':'00002','guardianName':'Parent A'},
    'b':{'fullName':'Student محمد','rollNo':'00001','guardianName':'Parent B'},
    'c':{'fullName':'Third Student','rollNo':'00003'},
  },
});
int pages(List<int> bytes)=>RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length;
void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('formal roster is locked, validated and sorted numerically',(){
    final p=paper(),students=examDocumentRoster(p);
    expect(students.map((s)=>s.id),['b','a','c']);
    expect(students.first.roll,'00001');
    final bad=ExamDocumentPaper(p.id,{...p.data,'expectedStudentIds':['a']});
    expect(()=>examDocumentRoster(bad),throwsStateError);
  });
  test('missing and zero scores differ; grades follow assigned thresholds',(){
    final p=paper(),students=examDocumentRoster(p);
    final d=ExamDocumentData(papers:[p],students:students,scores:{'a':85,'b':0},policy:policy);
    expect(d.percent(students[0]),'0.00%');
    expect(d.grade(students[0]),'F');
    expect(d.percent(students[1]),'85.00%');
    expect(d.grade(students[1]),'A');
    expect(d.percent(students[2]),'');
    expect(d.grade(students[2]),'');
    expect(d.remark(students[2]),'Not recorded');
    expect(examDocumentWeight(p,policy),100);
    expect(examDocumentWeight(p,null),isNull);
    final named=GradePolicy(name:'Named',weights:{...defaultGradeWeights,'term':0,'first':20,'mid':30,'final':50},
      thresholds:defaultGradeThresholds);
    expect(examDocumentWeight(p,named),50);
  });
  test('manual marks sheet never prints saved scores, grades, weights or remarks',(){
    final p=paper(), students=examDocumentRoster(p);
    final d=ExamDocumentData(papers:[p],students:students,
      scores:{'a':85,'b':0},remarks:{'a':'Previously marked'},policy:policy);
    final rows=ExamDocumentPrint.manualMarksRows(d);
    expect(rows.length,3);
    for(final row in rows){
      expect(row.length,10);
      expect(row[3],p.className);
      expect(row[4],p.subject);
      expect(row[6],'100');
      for(final col in [5,7,8,9])expect(row[col],'');
    }
  });
  test('marks and attendance registers generate valid PDFs',()async{
    final p=paper(),students=examDocumentRoster(p);
    final d=ExamDocumentData(papers:[p],students:students,scores:{'a':85,'b':0},policy:policy);
    for(final kind in [ExamDocumentKind.marks,ExamDocumentKind.attendance]){
      final bytes=await ExamDocumentPrint.build(kind,d);
      expect(bytes.take(4),[37,80,68,70]);
      expect(pages(bytes),1);
    }
    final blank=ExamDocumentData(papers:[p],students:students,blankMarks:true);
    expect(blank.grade(students.first),'');
    expect(blank.remark(students.first),'');
  });
  test('roll slips print two per A4 page, odd final slot stays empty',()async{
    final p=paper(),students=examDocumentRoster(p);
    for(final count in [1,2,3,4,5]){
      final data=ExamDocumentData(papers:[p,paper(id:'paper-2',subject:'English')],
        students:List.generate(count,(i)=>ExamDocumentStudent('s'+i.toString(),
          students[i%3].name,(i+1).toString(),'Parent')));
      final bytes=await ExamDocumentPrint.build(ExamDocumentKind.slips,data);
      expect(bytes.take(4),[37,80,68,70]);
      expect(pages(bytes),(count+1)~/2);
    }
  });
  test('registered school documents preserve manual registers and two slips per A4 without legacy logo',()async{
    final p=paper(),d=ExamDocumentData(papers:[p],students:examDocumentRoster(p),blankMarks:true);
    const branding=RegisteredPrintIdentity(name:'Registered School',address:'School Street');
    for(final kind in ExamDocumentKind.values){final bytes=await ExamDocumentPrint.build(kind,d,branding:branding);expect(bytes.take(4),[37,80,68,70]);expect(pages(bytes),kind==ExamDocumentKind.slips?2:1);}
  });
  test('student photos decode safely and corrupt images fall back',(){
    final source=img.encodePng(img.Image(width:20,height:30));
    final photo=ExamDocumentPrint.printablePhoto(source);
    expect(photo,isNotNull);
    final decoded=img.decodeJpg(photo!);
    expect(decoded?.width,20);
    expect(decoded?.height,30);
    expect(ExamDocumentPrint.printablePhoto(Uint8List.fromList([1,2,3])),isNull);
    expect(ExamDocumentPrint.printablePhoto(null),isNull);
  });
  test('maximum 16-paper slip fits one half A4 for each student',()async{
    final p=paper();
    final data=ExamDocumentData(papers:List.generate(16,(i)=>paper(id:'paper-'+i.toString(),
      subject:'Subject '+i.toString())),students:examDocumentRoster(p).take(2).toList());
    final bytes=await ExamDocumentPrint.build(ExamDocumentKind.slips,data,photos:{
      data.students.first.id:img.encodePng(img.Image(width:48,height:58)),
      data.students.last.id:Uint8List.fromList([1,2,3]),
    });
    expect(pages(bytes),1);
  });
}
