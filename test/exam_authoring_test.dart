import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/exam_authoring_repository.dart';
import 'package:suffah_high_school/data/exam_paper.dart';

void main(){
 test('scope keys are deterministic and safe for document paths',(){
   expect(examAuthoringKey('class/subject'),isNot(contains('/')));
   expect(examAuthoringKey('a'),isNot(examAuthoringKey('b')));
 });
 test('question bank deduplicates without changing questions or answers',(){
   final q=PaperQuestion(type:'Short question',text:'What is 2 + 2?',marks:2,answer:'4');
   final questions=mergeAuthoringQuestions([q],[q]);
   expect(questions.length,1);
   final loaded=PaperDraft.parse(encodeAuthoringDraft(PaperDraft(questions:questions)));
   expect(loaded.questions.single.answer,'4');
   expect(loaded.totalMarks,2);
 });
}
