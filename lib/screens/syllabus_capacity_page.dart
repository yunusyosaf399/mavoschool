import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/school_errors.dart';
import '../data/academic_timetable_repository.dart';

/// Estimate periods from weekly allocation and chosen working weekdays.
/// No assumption about a specific subject's daily timetable.
(int,double) teachingCapacity(String first,String last,Set<int> weekdays,int weeklyPeriods,
    List<SyllabusData> closures,Set<String> examDates){
  final a=DateTime.tryParse(first),b=DateTime.tryParse(last);
  if(a==null||b==null||b.isBefore(a)||weekdays.isEmpty||weeklyPeriods<0)return (0,0.0);
  final start=DateTime.utc(a.year,a.month,a.day),end=DateTime.utc(b.year,b.month,b.day);
  if(end.difference(start).inDays>730)throw ArgumentError('Select a range of at most two years.');
  int days=0;
  for(var d=start;!d.isAfter(end);d=d.add(const Duration(days:1))){
    final date=syllabusDate(d);
    if(!weekdays.contains(d.weekday)||examDates.contains(date))continue;
    if(closures.any((c)=>syllabusText(c['startDate']).compareTo(date)<=0&&syllabusText(c['endDate']).compareTo(date)>=0))continue;
    days++;
  }
  return (days,days*weeklyPeriods/weekdays.length);
}

class SyllabusCapacityPage extends StatefulWidget{
  const SyllabusCapacityPage({super.key,required this.repo,required this.plan,required this.year,required this.done,required this.partial,required this.linked,required this.admin,required this.staffId});
  final SyllabusRepository repo;final SyllabusData plan,year;
  final Set<String> done;final Map<String,int> partial;final List<SyllabusData> linked;final bool admin;final String staffId;
  @override State<SyllabusCapacityPage> createState()=>_SyllabusCapacityPageState();
}
class _SyllabusCapacityPageState extends State<SyllabusCapacityPage>{
  late final future=_load();
  List<SyllabusData> terms=[],closures=[];
  final weekdays=<int>{1,2,3,4,5,6};
  final weekly=TextEditingController();
  String term='';bool allClassDates=false;
  final examDates=<String>{};
  final periodsByDay=<int,int>{};bool exact=true;
  Future<void> _load()async{
    final year=widget.repo.years.doc(syllabusText(widget.plan['yearId']));
    terms=(await widget.repo.list(year.collection('term_dates'))).map((d)=>d.data()).toList();
    closures=(await widget.repo.list(year.collection('closures'))).map((d)=>d.data()).toList();
    examDates.addAll(widget.linked.where((p)=>p['kind']=='term').map((p)=>syllabusText(p['date'])));
    if(widget.admin&&widget.repo.tenant==null){try{
      final docs=await widget.repo.list(widget.repo.db.collection('examinations').where('classId',isEqualTo:widget.plan['classId']));
      examDates.addAll(docs.where((d)=>(d.data()['kind']??'term')=='term'&&(d.data()['active']==true||d.data()['resultStatus']=='released')).map((d)=>syllabusText(d.data()['examDate'])));
      allClassDates=true;
    }catch(_){/* Keep the authorized subject-only fallback. */}}
    try{
      final timetable=AcademicTimetableRepository(widget.repo);
      final yearId=syllabusText(widget.plan['yearId']);
      final schedule=await timetable.active(yearId);
      final rows=await timetable.load(yearId,
        staffId:widget.admin?null:widget.staffId,classId:widget.admin?syllabusText(widget.plan['classId']):null);
      if((await timetable.active(yearId))?.id!=schedule?.id)throw StateError('Timetable changed. Refresh.');
      for(final row in rows){
        final d=row.data()!;
        if(d['classId']!=widget.plan['classId']||d['subjectId']!=widget.plan['subjectId'])continue;
        for(final day in (schedule??TimetableSchedule.legacy).actualDays(d)){
          periodsByDay[day]=(periodsByDay[day]??0)+1;
        }
      }
    }catch(_){exact=false;}
    try{
      final d=(await widget.repo.get(widget.repo.collection('classes').doc(syllabusText(widget.plan['classId']))
        .collection('subjects').doc(syllabusText(widget.plan['subjectId'])))).data();
      if(mounted)weekly.text=syllabusText(d?['weeklyPeriods']);
    }catch(_){/* The user can enter weekly periods if catalog access is disabled. */}
  }
  @override void dispose(){weekly.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Teaching capacity')),
    body:FutureBuilder<void>(future:future,builder:(context,snapshot){
      if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
      if(snapshot.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
      final range=terms.where((t)=>t['term']==term).firstOrNull;
      final first=syllabusText(range?['startDate']??widget.year['start']),last=syllabusText(range?['endDate']??widget.year['end']);

      final useTimetable=exact&&periodsByDay.isNotEmpty;
      final perWeek=int.tryParse(weekly.text)??0;
      (int,double)? cap;String? error;
      try{
        if(useTimetable){
          int days=0;double periods=0;
          for(final entry in periodsByDay.entries){
            final v=teachingCapacity(first,last,{entry.key},entry.value,closures,examDates);
            days+=v.$1;periods+=v.$2;
          }
          cap=(days,periods);
        }else{cap=teachingCapacity(first,last,weekdays,perWeek,closures,examDates);}
      }catch(e){error=e.toString();}
      final topics=syllabusRows(widget.plan['topics']).where((t)=>term.isEmpty||t['term']==term).toList();
      final required=topics.fold<int>(0,(n,t)=>n+(t['periods'] as int? ?? 1));
      final complete=required*syllabusCompletion(topics,widget.done,partial:widget.partial);
      return ListView(padding:const EdgeInsets.all(16),children:[
        Text(syllabusText(widget.plan['subject'])+' · '+syllabusText(widget.plan['className'])),
        DropdownButtonFormField<String>(initialValue:term,isExpanded:true,decoration:const InputDecoration(labelText:'Teaching period'),
          items:[const DropdownMenuItem(value:'',child:Text('Full academic year')),for(final d in terms)DropdownMenuItem(value:syllabusText(d['term']),child:Text(syllabusText(d['term'])))],
          onChanged:(v)=>setState(()=>term=v??'')),
        Text(first+' – '+last),
        if(periodsByDay.isNotEmpty)SwitchListTile(title:const Text('Use configured weekly timetable'),value:exact,onChanged:(v)=>setState(()=>exact=v)),
        if(!useTimetable)TextField(controller:weekly,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Weekly subject periods'),onChanged:(_)=>setState((){})),
        const SizedBox(height:10),
        if(!useTimetable)const Text('Teaching weekdays'),
        if(!useTimetable)Wrap(spacing:6,children:[for(var day=1;day<=7;day++)FilterChip(label:Text(const ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'][day-1]),selected:weekdays.contains(day),
          onSelected:(selected)=>setState((){if(selected){weekdays.add(day);}else{weekdays.remove(day);}}))]),
        const SizedBox(height:10),
        Text(closures.length.toString()+' recorded school closures/vacations · '+examDates.length.toString()+(allClassDates?' class exam dates':' linked subject paper dates')),
        if(error!=null)Text(error),
        if(cap!=null)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(cap.$1.toString()+' available teaching days',style:Theme.of(context).textTheme.titleLarge),
          Text((useTimetable?'Timetabled available periods: ':'Estimated available periods: ')+cap.$2.toStringAsFixed(1)),
          Text('Required periods: '+required.toString()),
          Text('Completed equivalents: '+complete.toStringAsFixed(1)),
          Text('Reserve / shortfall: '+(cap.$2-required).toStringAsFixed(1),style:TextStyle(color:cap.$2<required?Theme.of(context).colorScheme.error:null,fontWeight:FontWeight.bold)),
        ]))),
        Text((useTimetable?'Counts configured weekly periods. ':'Estimate assumes periods are evenly distributed across selected weekdays. ')+'It excludes recorded closures and '+(allClassDates?'formal examination dates for this class.':'available formal examination dates for this subject; other class paper dates may be missing.')+' No curriculum is changed.'),
      ]);
    }));
}
