import 'dart:convert';
import 'package:suffah_high_school/data/school_print_identity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/exam_paper.dart';
import 'package:suffah_high_school/data/exam_paper_pdf.dart';
import 'package:suffah_high_school/data/paper_math.dart';
import 'package:suffah_high_school/data/paper_math_catalog.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  final mcq={'type':'MCQ','text':'2² = ?','marks':1,'options':['2','4'],'answer':'4'};
  test('Only authorized school roles get paper creator',(){
    for(final role in ['owner','principal','teacher']){expect(canCreateExamPaper(role),isTrue);}
    for(final role in ['parent','student','examiner','']){expect(canCreateExamPaper(role),isFalse);}
  });
  test('Active unmarked upcoming term papers only (Pakistan time)',(){
    final now=DateTime.utc(2026,12,3,10);
    final future={'kind':'term','active':true,'resultStatus':'draft','examDate':'2026-12-04','markedStudentIds':<String>[],'cycleId':'2026_final'};
    expect(eligibleScheduledTermPaper(future,now),isTrue);
    expect(eligibleScheduledTermPaper({...future,'examDate':'2026-11-01'},now),isFalse);
    expect(eligibleScheduledTermPaper({...future,'active':false},now),isFalse);
    expect(eligibleScheduledTermPaper({...future,'kind':'test'},now),isFalse);
    expect(eligibleScheduledTermPaper({...future,'resultStatus':'submitted'},now),isFalse);
    expect(eligibleScheduledTermPaper({...future,'resultStatus':'released'},now),isFalse);
    expect(eligibleScheduledTermPaper({...future,'markedStudentIds':['student']},now),isFalse);
    expect(eligibleScheduledTermPaper({...future,'examDate':'2026-12-03','endMinute':899},now),isFalse);
    expect(eligibleScheduledTermPaper({...future,'examDate':'2026-12-03','endMinute':901},now),isTrue);
    expect(eligibleScheduledTermPaper({...future,'examDate':'2026-02-31'},now),isFalse);
    expect(paperNeedsLegacyMarksCheck(future),isFalse);
    expect(paperNeedsLegacyMarksCheck({...future,'cycleId':null}),isTrue);
  });
  test('Manual questions validate type, marks, options and math',(){
    expect(PaperQuestion.fromJson(mcq).marks,1);
    expect(()=>PaperQuestion.fromJson({...mcq,'options':['4','4']}),throwsFormatException);
    expect(()=>PaperQuestion.fromJson({...mcq,'marks':-1}),throwsFormatException);
    expect(()=>PaperQuestion.fromJson({...mcq,'text':r'\(\unknown{x}\)'}),throwsFormatException);
  });
  test('Matrix, calculus bounds, and simultaneous scripts',(){
    final matrix=parsePaperMath(r'\bmatrix{1&2;3&4}').children.single;
    expect(matrix.kind,'matrix');
    expect(matrix.children.length,2);
    expect(matrix.children.first.children.length,2);
    expect(()=>parsePaperMath(r'\matrix{1&2;3}'),throwsFormatException);
    expect(parsePaperMath(r'\limits{\sum}{i=1}{n}').children.single.kind,'limits');
    expect(parsePaperMath(r'\limits{\int}{0}{1}x dx').children.first.kind,'limits');
    expect(parsePaperMath(r'x_i^2').children.single.kind,'scripts');
    expect(parsePaperMath(r'\root{3}{x}').children.single.kind,'indexedroot');
  });
  test('Ribbon default structures parse and names are searchable',(){
    for(final tool in mathTools.where((t)=>t.fields.isNotEmpty)){
      expect(()=>parsePaperMath(tool.expression(tool.defaults)),returnsNormally,reason:tool.name);
    }
    expect(searchMathTools('Structures','partial').any((t)=>t.name=='Partial derivative'),isTrue);
    expect(searchMathTools('Greek','alpha').any((t)=>t.glyph=='α'),isTrue);
    expect(searchMathTools('Matrices','').length,4);
    expect(searchMathTools('Unicode','n-ary summation').any((t)=>t.glyph=='∑'),isTrue);
    expect(searchMathTools('Unicode','mathematical bold capital a').any((t)=>t.glyph=='𝐀'),isTrue);
    expect(parsePaperMath('𝐀').children.single.text,'𝐀');
  });
  test('Math uses structured fraction, root and script layout',(){
    final parts=paperMathParts(r'Solve \(\frac{x^{2}}{\sqrt{4}}\)');
    final fraction=parts.last.math!.children.single;
    expect(fraction.kind,'frac');
    expect(fraction.children[0].children.single.kind,'sup');
    expect(fraction.children[1].children.single.kind,'sqrt');
    expect(()=>parsePaperMath(r'\frac{a}'),throwsFormatException);
    expect(()=>parsePaperMath(r'\unknown{x}'),throwsFormatException);
  });
  test('Instruction bullets and bold spans',(){
    final item=paperInstructionLines('- Answer **five** questions.').single;
    expect(item.bullet,isTrue);
    expect(item.spans[1].text,'five');
    expect(item.spans[1].bold,isTrue);
  });
  test('Draft round trip and total marks',(){
    final draft=PaperDraft(title:'Midterm',className:'9',subject:'Math',language:'Urdu',
      questions:[PaperQuestion.fromJson(mcq),PaperQuestion(type:'Short question',text:'سوال لکھیں',marks:3)]);
    final restored=PaperDraft.parse(jsonEncode(draft.toJson()));
    expect(restored.totalMarks,4);
    expect(paperRtl(restored.questions.last.text),isTrue);
    expect(restored.duration,isEmpty);
  });
  test('PDF and separate answer key generate',()async{
    final draft=PaperDraft(title:'Midterm',className:'9',subject:'Math',language:'Urdu',
      date:'2026-12-03',instructions:'- Answer **all** questions.',
      questions:[PaperQuestion.fromJson(mcq),PaperQuestion(type:'Short question',text:'سوال لکھیں۔',marks:3),
        PaperQuestion(type:'Mathematics',text:r'Solve \(\frac{x^2}{\sqrt{4}}\)',marks:5),PaperQuestion(type:'Mathematics',text:r'\(\limits{\int}{0}{1} x^2 dx\) and \(\bmatrix{1&2;3&4}\)',marks:5)]);
    final paper=await ExamPaperPdf.build(draft);
    final key=await ExamPaperPdf.build(draft,answerKey:true);
    final registered=await ExamPaperPdf.build(draft,branding:const RegisteredPrintIdentity(name:'Registered School'));
    expect(ascii.decode(registered.take(4).toList()),'%PDF');
    expect(ascii.decode(paper.take(4).toList()),'%PDF');
    expect(ascii.decode(key.take(4).toList()),'%PDF');
    expect(paper,isNot(orderedEquals(key)));
  });
  test('Font size regenerates PDF with mixed question types',()async{
    final draft=PaperDraft(title:'First Term',className:'9',subject:'Mathematics',
      questions:[
        PaperQuestion.fromJson(mcq),
        PaperQuestion(type:'True / false',text:'A square has four sides.',marks:1),
        PaperQuestion(type:'Mathematics',text:r'Evaluate \(\frac{x^2}{2}\)',marks:4),
        PaperQuestion(type:'Short question',text:'Explain your reasoning.',marks:3),
      ]);
    final small=await ExamPaperPdf.build(draft,fontSize:9);
    final large=await ExamPaperPdf.build(draft,fontSize:18);
    expect(ascii.decode(small.take(4).toList()),'%PDF');
    expect(ascii.decode(large.take(4).toList()),'%PDF');
    expect(small,isNot(orderedEquals(large)));
    await expectLater(ExamPaperPdf.build(draft,fontSize:25),throwsFormatException);
  });

}
