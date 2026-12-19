import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_syllabus_ai.dart';

void main(){
 test('PDF file check does not require a selectable text layer',()async{
   final temp=await Directory.systemTemp.createTemp('school-ai-test');
   try{
     final pdf=File('${temp.path}/scanned.pdf');
     await pdf.writeAsString('%PDF-1.7\nimage-only test header');
     expect(await validateLocalAiPdf(pdf),await pdf.length());
     await pdf.writeAsString('invalid');
     await expectLater(validateLocalAiPdf(pdf),throwsFormatException);
   }finally{await temp.delete(recursive:true);}
 });
 test('exact duplicates are removed without replacing existing topics',(){
   expect(aiUniqueTopics([{'chapter':'Unit 1','topic':' Addition '},{'chapter':'Unit 1','topic':'Subtraction'}],[{'chapter':'unit 1','topic':'addition'}]).single['topic'],'Subtraction');
 });
 test('AI rows validate and never import arbitrary IDs or dates',(){
   final row={'chapter':'Unit 1','topic':'Addition','pages':'PDF 3','periods':3,'objective':'Add integers','term':'First Term','due':'','id':'untrusted'};
   final year={'terms':['First Term']};
   expect(validateAiTopics([row],year).single.containsKey('id'),false);
   expect(()=>validateAiTopics([{...row,'due':'2027-01-01'}],year),throwsFormatException);
   expect(()=>validateAiTopics([{...row,'periods':0}],year),throwsFormatException);
   expect(()=>validateAiTopics([{...row,'pages':'PDF 1001'}],year),throwsFormatException);
   expect(validateAiTopics(List.filled(100,row),year).length,100);
   expect(()=>validateAiTopics(List.filled(101,row),year),throwsFormatException);
 });

 test('portable JSON validates academic identity and normalizes page references',(){
   final base={'subject':'Math','className':'Grade 3 – A'},year={'title':'2026–2027','terms':['First Term']};
   final row={'chapter':'Numbers','topic':'Addition','pages':'3-5','periods':3,'objective':'Add numbers','term':'First Term','due':'','id':'ignore'};
   final envelope=syllabusJsonEnvelope(base,year,[row]);
   final json=jsonEncode(envelope);
   final result=parseSyllabusJson(json,base,year);
   expect((result['topics'] as List).single['pages'],'PDF 3–5');
   expect((result['topics'] as List).single.containsKey('id'),false);
   expect(()=>parseSyllabusJson(json,{...base,'subject':'English'},year),throwsFormatException);
   final fence=String.fromCharCode(96)*3;
   expect(parseSyllabusJson(fence+'json\n'+json+'\n'+fence,base,year)['version'],1);
   expect(()=>parseSyllabusJson('{"version":1}',base,year),throwsFormatException);
 });
 test('manual prompt contains exact selected academic context and JSON instructions',(){
   final prompt=syllabusAiPrompt({'subject':'Urdu','className':'Grade 3 A'},{'title':'2026-2027','terms':['First Term']},term:'First Term',language:'Urdu');
   expect(prompt,contains('Grade 3 A'));
   expect(prompt,contains('Urdu'));
   expect(prompt,contains('First Term'));
   expect(prompt,contains('"version": 1'));
 });
}
