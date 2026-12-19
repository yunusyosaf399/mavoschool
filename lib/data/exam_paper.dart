import 'dart:convert';
import 'paper_math.dart';

const paperQuestionTypes = ['MCQ','Fill in the blanks','True / false','Short question','Long question','Matching','Mathematics','Numerical','Comprehension','Translation','Diagram-based','Custom'];
const paperLanguages = ['English','Urdu','Arabic','Bilingual'];
bool canCreateExamPaper(String role) => const ['owner','principal','teacher'].contains(role);
/// Active, unmarked, not-yet-ended term papers only (Pakistan time).
bool eligibleScheduledTermPaper(Map<String,dynamic> paper,DateTime now){
  if(paper['kind']!='term'||paper['active']!=true||
    (paper['resultStatus']??'draft')!='draft')return false;
  final marked=paper['markedStudentIds'];
  if(marked!=null&&(marked is! List||marked.isNotEmpty))return false;
  final raw=paper['examDate'];
  if(raw is! String||!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw))return false;
  final day=DateTime.tryParse(raw);
  if(day==null||day.toIso8601String().substring(0,10)!=raw)return false;
  final local=now.toUtc().add(const Duration(hours:5));
  final today=DateTime(local.year,local.month,local.day);
  if(day.isBefore(today))return false;
  if(day.isAfter(today))return true;
  final end=paper['endMinute'];
  if(end is int&&end>=0&&end<1440)return local.hour*60+local.minute<end;
  return true;
}
bool paperNeedsLegacyMarksCheck(Map<String,dynamic> paper)=>
    paper['cycleId'] is! String||(paper['cycleId'] as String).isEmpty||paper['markedStudentIds'] is! List;

bool paperRtl(String text) => RegExp(r'[\u0600-\u06ff\u0750-\u077f\u08a0-\u08ff]').hasMatch(text);

String _field(dynamic value, int max, {bool required = false}) {
  if (value is! String || value.length > max || (required && value.trim().isEmpty)) {
    throw const FormatException('Invalid or overly long paper text.');
  }
  return value.trim();
}

class PaperQuestion {
  PaperQuestion({required this.type, required this.text, required this.marks,
    this.options = const [], this.answer = ''});
  final String type, text, answer;
  final int marks;
  final List<String> options;
  factory PaperQuestion.fromJson(dynamic raw) {
    if (raw is! Map || !paperQuestionTypes.contains(raw['type']) ||
        raw['marks'] is! int || raw['marks'] < 1 || raw['marks'] > 100) {
      throw const FormatException('Invalid question type or marks (1–100).');
    }
    final options = raw['options'] ?? [];
    if (options is! List || options.length > 8) {
      throw const FormatException('Use at most eight options.');
    }
    final values = options.map((v) => _field(v, 300, required:true)).toList();
    if (raw['type'] == 'MCQ' && (values.length < 2 || values.toSet().length != values.length)) {
      throw const FormatException('MCQs require at least two distinct options.');
    }
    final text=_field(raw['text'],1800,required:true);
    final answer=_field(raw['answer']??'',1200);
    for(final value in [text,...values,answer]){paperMathParts(value);}
    return PaperQuestion(type:raw['type'] as String,text:text,marks:raw['marks'] as int,options:List.unmodifiable(values),answer:answer);
  }
  Map<String,dynamic> toJson()=>{'type':type,'text':text,'marks':marks,'options':options,'answer':answer};
}

class PaperDraft {
  PaperDraft({this.title='Examination',this.className='',this.subject='',this.language='English',
    this.duration='',this.instructions='',this.date='',List<PaperQuestion>? questions})
    : questions=questions??[];
  final String title,className,subject,language,duration,instructions,date;
  final List<PaperQuestion> questions;
  int get totalMarks=>questions.fold(0,(total,q)=>total+q.marks);
  Map<String,dynamic> toJson()=>{'version':1,'title':title,'className':className,'subject':subject,
    'language':language,'duration':duration,'instructions':instructions,'date':date,'questions':questions.map((q)=>q.toJson()).toList()};
  factory PaperDraft.parse(String text) {
    if(text.length>1000000) throw const FormatException('Draft exceeds the 1 MB text limit.');
    final raw=jsonDecode(text);
    if(raw is! Map||raw['version']!=1||raw['questions'] is! List||raw['questions'].length>200||
      !paperLanguages.contains(raw['language'])) throw const FormatException('Invalid paper draft.');
    return PaperDraft(title:_field(raw['title'],160),className:_field(raw['className'],100),
      subject:_field(raw['subject'],100),language:raw['language'] as String,
      duration:_field(raw['duration'],100),instructions:_field(raw['instructions'],1800),date:_field(raw['date']??'',30),
      questions:(raw['questions'] as List).map(PaperQuestion.fromJson).toList());
  }
}
