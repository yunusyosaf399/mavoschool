import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import '../data/examination_repository.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';
import 'examinations_page.dart';
import 'school_cached_module.dart';
import 'academic_closures_page.dart';

class SyllabusTermCalendar extends StatefulWidget{
  const SyllabusTermCalendar({super.key,required this.yearId,required this.year,required this.role,this.tenant});
  final SchoolTenantScope? tenant;
  final String yearId,role;
  final SyllabusData year;
  @override State<SyllabusTermCalendar> createState()=>_SyllabusTermCalendarState();
}
class _SyllabusTermCalendarState extends State<SyllabusTermCalendar>{
  late final repo=SyllabusRepository(tenant:widget.tenant);
  late final exams=ExaminationRepository();
  bool get admin=>widget.role=='owner'||widget.role=='principal';
  bool get open=>widget.year['status']!='archived';
  int? get yearNumber=>academicSessionStart(syllabusText(widget.year['title']));
  CollectionReference<SyllabusData> get dates=>repo.years.doc(widget.yearId).collection('term_dates');
  List<String> get labels=>(widget.year['terms'] as List? ?? []).whereType<String>().toSet().toList();
  final ranges=<String,SyllabusData>{},cycles=<String,SyllabusData>{},drafts=<String,SyllabusData>{};
  bool busy=false;String? error,examError;
  @override void initState(){super.initState();_load();}
  Future<void> _load()async{
    if(busy)return;setState((){busy=true;error=null;examError=null;});
    try{
      final docs=await repo.list(dates);
      ranges..clear()..addEntries(docs.map((d)=>MapEntry(syllabusText(d.data()['term']),d.data())));
      cycles.clear();drafts.clear();
      if(widget.tenant==null&&admin&&yearNumber!=null){
        try{
          for(final term in labels.map(formalTermCategory).whereType<String>().toSet()){
            final id=termCycleId(yearNumber!,term);
            final cycle=await repo.get(exams.terms.doc(id));
            final draft=await repo.get(exams.termDrafts.doc(id));
            if(cycle.exists)cycles[term]=cycle.data()!;
            if(draft.exists)drafts[term]=draft.data()!;
          }
        }catch(e){examError=schoolErrorMessage(e);}
      }
    }catch(e){error=schoolErrorMessage(e);}
    finally{if(mounted)setState(()=>busy=false);}
  }
  DateTimeRange? range(String term){
    final d=ranges[term];
    final a=DateTime.tryParse(syllabusText(d?['startDate'])),b=DateTime.tryParse(syllabusText(d?['endDate']));
    return a==null||b==null||b.isBefore(a)?null:DateTimeRange(start:a,end:b);
  }
  Future<void> _edit(String term)async{
    final a=DateTime.tryParse(syllabusText(widget.year['start'])),b=DateTime.tryParse(syllabusText(widget.year['end']));
    if(a==null||b==null||b.isBefore(a))return;
    final existing=range(term);
    final choice=await showDateRangePicker(context:context,firstDate:a,lastDate:b,
      initialDateRange:existing!=null&&!existing.start.isBefore(a)&&!existing.end.isAfter(b)?existing:null,
      helpText:'Teaching dates — '+term);
    if(choice==null||!mounted)return;
    final conflict=ranges.entries.any((e){
      if(e.key==term||!labels.contains(e.key))return false;
      final other=range(e.key);
      return other!=null&&!choice.end.isBefore(other.start)&&!choice.start.isAfter(other.end);
    });
    if(conflict){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Teaching term dates overlap another term. Choose non-overlapping dates.')));return;}
    try{
      await repo.save(dates.doc(Uri.encodeComponent(term)),{'term':term,'startDate':syllabusDate(choice.start),'endDate':syllabusDate(choice.end)},expectedUpdatedAt:ranges[term]?['updatedAt']);
      if(mounted)await _load();
    }catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
  }
  String _actual(SyllabusData cycle){
    final actual=scheduledExamDates(examStringMap(cycle['slots']).keys.map((k)=>k.split('__').last));
    return actual==null?'No paper dates':actual.$1+' – '+actual.$2;
  }
  Future<void> _schedule(String term,String category)async{
    await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolCachedModule(title:'Examinations',categories:const ['Examinations','Classwork'],initialKind:'term',
      liveBuilder:(restored)=>ExaminationsPage(role:widget.role,initialTerm:category,initialYear:yearNumber,initialDateRange:range(term),
      openCreate:!restored&&cycles[category]?['status']!='closed'))));
    if(mounted)await _load();
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Term dates & examinations'),actions:[
    IconButton(tooltip:'Refresh terms',onPressed:busy?null:_load,icon:const Icon(Icons.refresh)),
  ]),body:ListView(padding:const EdgeInsets.all(16),children:[
    Text(syllabusText(widget.year['title']),style:Theme.of(context).textTheme.headlineSmall),
    Text(syllabusText(widget.year['start'])+' – '+syllabusText(widget.year['end'])),
    const SizedBox(height:8),
    const Text('Teaching dates are planning dates. Examination dates are assigned in the shared examination wizard. Saving a term does not publish an examination.'),
    if(busy)const LinearProgressIndicator(),
    if(error!=null)Text(error!),
    if(examError!=null)Text('Examination access: '+examError!),
    OutlinedButton.icon(onPressed:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>AcademicClosuresPage(yearId:widget.yearId,year:widget.year,canEdit:admin&&open,tenant:widget.tenant))),icon:const Icon(Icons.beach_access_outlined),label:const Text('School holidays & vacations')),
    if(labels.isEmpty)const Text('Add terms in Edit year / terms first.'),
    for(final term in labels)Builder(builder:(context){
      final category=formalTermCategory(term),period=range(term);
      final cycle=cycles[category],draft=drafts[category];
      return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(term,style:Theme.of(context).textTheme.titleMedium),
        Text(period==null?'Teaching dates not set':'Teaching: '+syllabusDate(period.start)+' – '+syllabusDate(period.end)),
        if(admin)...[
          if(cycle!=null)Text('Examination: '+syllabusText(cycle['status'])+' · '+_actual(cycle))
          else if(draft!=null)Text('Examination: shared draft · '+examDraftSheets(draft).length.toString()+' prepared classes')
          else if(widget.tenant!=null)const Text('Examination scheduling is not connected yet.')
          else if(examError==null)const Text('Examination: not scheduled'),
          if(category==null)const Text('To schedule a formal exam, use First Term, Mid Term or Final Term (Term 1–3 also supported).')
          else if(yearNumber==null)const Text('Use an academic year name such as 2026–2027 to link examinations.'),
          Wrap(spacing:8,runSpacing:6,children:[
            if(open)OutlinedButton.icon(onPressed:busy?null:()=>_edit(term),icon:const Icon(Icons.date_range),label:const Text('Set teaching dates')),
            if(widget.tenant==null&&category!=null&&yearNumber!=null&&examError==null&&(open||cycle!=null))
              FilledButton.tonalIcon(onPressed:busy?null:()=>_schedule(term,category),icon:const Icon(Icons.event_note),
                label:Text(cycle!=null?'Open existing examination':draft!=null?'Resume draft':'Plan examination')),
          ]),
        ],
      ])));
    }),
  ]));
}
