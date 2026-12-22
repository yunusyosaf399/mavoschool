import 'package:flutter/material.dart';
import '../data/student_promotion_repository.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_errors.dart';
import '../data/finance_models.dart';
import '../data/syllabus_repository.dart';

class StudentEnrollmentHistoryPage extends StatefulWidget{
  const StudentEnrollmentHistoryPage({super.key,required this.studentId,required this.name,this.tenant});
  final SchoolTenantScope? tenant;
  final String studentId,name;
  @override State<StudentEnrollmentHistoryPage> createState()=>_StudentEnrollmentHistoryPageState();
}
class _StudentEnrollmentHistoryPageState extends State<StudentEnrollmentHistoryPage>{
  late final _repo=StudentPromotionRepository(tenant:widget.tenant);
  late final _history=_repo.history(widget.studentId);
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Enrollment history')),
    body:FutureBuilder(future:_history,builder:(context,snapshot){
      if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final records=snapshot.data!;
      return ListView(padding:const EdgeInsets.all(16),children:[
        Text(widget.name,style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:12),
        if(records.isEmpty)const Text('No recorded promotions yet. Earlier records remain in their original modules.'),
        for(final h in records)Card(child:ListTile(
          leading:const Icon(Icons.history_edu),
          title:Text('${h['fromClassName']} → ${h['toClassName']}'),
          subtitle:Text('Previous year: ${StudentPromotionRepository.map(h['previousAcademic'])['academicYear']??'Not recorded'}\nPromoted: ${StudentPromotionRepository.day(h['closedAt'])} · New year: ${h['academicYear']}'),
          trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>_EnrollmentDetail(repo:_repo,entry:h))))),
      ]);
    }));
}
class _EnrollmentDetail extends StatefulWidget{
  const _EnrollmentDetail({required this.repo,required this.entry});
  final StudentPromotionRepository repo;
  final Map<String,dynamic> entry;
  @override State<_EnrollmentDetail> createState()=>_EnrollmentDetailState();
}
class _EnrollmentDetailState extends State<_EnrollmentDetail>{
  final _loads=<String,Future<List<Map<String,dynamic>>>>{};
  String _kind='attendance';
  static const _types={'attendance':'Attendance','exams':'Exams & tests','papers':'Scheduled papers','fees':'Fee bills','receipts':'Receipts at promotion','classwork':'Assignments & homework','syllabus':'Syllabus'};
  @override Widget build(BuildContext context){
    final h=widget.entry,academic=StudentPromotionRepository.map(h['previousAcademic']);
    final paths=StudentPromotionRepository.map(h['records']);
    return Scaffold(appBar:AppBar(title:Text(h['fromClassName'].toString())),body:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('Previous enrollment · ${academic['academicYear']??'Year not recorded'} · ${academic['term']??'Term not recorded'}'),
        Text('Closed ${StudentPromotionRepository.day(h['closedAt'])} · Promoted to ${h['toClassName']}'),
        if(h['legacyStartUnknown']==true)const Text('Original start date was not recorded. Older same-class records may span more than one enrollment. Unverified classwork is labelled.'),
        const Text('Bills and marks are linked to their original records; subsequent payments and authorized corrections remain visible.'),
        const SizedBox(height:8),
        SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
          for(final e in _types.entries)Padding(padding:const EdgeInsets.only(right:6),child:ChoiceChip(
            label:Text('${e.value} (${e.key=='syllabus'?h['syllabusCount']??0:e.key=='classwork'?h['classworkCount']??0:(paths[e.key] as List?)?.length??0})'),
            selected:_kind==e.key,onSelected:(_)=>setState(()=>_kind=e.key))),
        ])),
      ])),
      const Divider(height:1),
      Expanded(child:FutureBuilder(future:_loads.putIfAbsent(_kind,()=>widget.repo.records(h,_kind)),builder:(context,snapshot){
        if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
        if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
        final rows=snapshot.data!;
        if(rows.isEmpty)return Center(child:Text(_kind=='syllabus'?'No preserved syllabus. '+(h['syllabusMatch']??'This promotion predates syllabus tracking.').toString():'No saved records in this category.'));
        return ListView.builder(itemCount:rows.length,itemBuilder:(context,i){
          final d=rows[i];
          if(d['unavailable']==true)return ListTile(title:Text(d['id'].toString()),subtitle:const Text('Original record unavailable'));
          if(_kind=='syllabus')return Card(child:ExpansionTile(title:Text(syllabusText(d['subject'])),subtitle:Text(syllabusText(d['yearTitle'])+' · '+syllabusText(d['className'])),children:[for(final t in syllabusRows(d['topics']))ListTile(title:Text(syllabusText(t['chapter'])+' — '+syllabusText(t['topic'])),subtitle:Text(syllabusText(t['objective'])))]));
          String title='',detail='';
          switch(_kind){
            case 'attendance':title='${d['date']}';detail='${d['status']}';break;
            case 'exams':title='${d['subject']??d['title']??'Examination'} · ${d['examDate']??''}';detail='${d['score']??'—'} / ${d['maxMarks']??'—'} · ${d['resultStatus']??''}';break;
            case 'papers':title='${d['subject']??d['title']??'Paper'} · ${d['examDate']??''}';detail='Maximum marks: ${d['maxMarks']??'—'} · ${d['resultStatus']??''}';break;
            case 'fees':title='${d['title']??'Fee'} · ${d['month']??''}';detail='Billed ${financeMoney((d['amountMinor'] as num? ?? 0).toInt())} · Paid ${financeMoney((d['paidMinor'] as num? ?? 0).toInt())}';break;
            case 'receipts':title='${d['id']}';detail='${financeMoney((d['amountMinor'] as num? ?? 0).toInt())} · ${StudentPromotionRepository.day(d['createdAt'])}';break;
            default:title='${d['title']??'Classwork'}';detail='${d['kind']??''} · ${d['subject']??''} · Due ${d['dueDate']??''}${d['membershipVerified']==true?'':' · Enrollment not verified'}\n${d['instructions']??''}';
          }
          return ListTile(title:Text(title),subtitle:Text(detail));
        });
      })),
    ]));
  }
}
