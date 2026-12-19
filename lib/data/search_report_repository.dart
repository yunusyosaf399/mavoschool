import 'package:cloud_firestore/cloud_firestore.dart';
import 'finance_models.dart';
import 'school_repository.dart';

typedef ReportMap=Map<String,dynamic>;
String reportText(Object? value)=>value?.toString()??'';
String reportDate(DateTime d)=>d.toIso8601String().substring(0,10);

class SearchReportPeriod {
  const SearchReportPeriod(this.year,this.month);
  final int year;
  /// Zero means calendar year.
  final int month;
  DateTime get start=>DateTime(year,month==0?1:month);
  DateTime get end=>month==0?DateTime(year+1):DateTime(year,month+1);
  String get label=>month==0?'$year':financeMonth(start);
  String get firstMonth=>financeMonth(start);
  String get nextMonth=>financeMonth(end);
}

class SearchReport {
  const SearchReport(this.title,this.subtitle,this.columns,this.rows,{this.metrics=const {},this.note='',this.printable=true});
  final String title,subtitle,note;
  final List<String> columns;
  final List<List<String>> rows;
  final Map<String,String> metrics;
  final bool printable;
}

class SearchReportRepository {
  SearchReportRepository({FirebaseFirestore? firestore}):db=firestore??FirebaseFirestore.instance;
  final FirebaseFirestore db;
  static const server=GetOptions(source:Source.server);
  // No silent truncation. Large reports stop with a useful request for a
  // narrower period rather than returning an understated total.
  Future<List<QueryDocumentSnapshot<ReportMap>>> _all(Query<ReportMap> query,{int cap=12000})async{
    final result=<QueryDocumentSnapshot<ReportMap>>[];
    // FlutterFire document cursors require explicit range ordering before the
    // document-ID tie-breaker. Keep the same ordered query on every page.
    final ordered=query.orderBy(FieldPath.documentId);
    Query<ReportMap> next=ordered.limit(250);
    while(true){
      final page=await next.get(server).timeout(const Duration(seconds:30));
      if(page.metadata.isFromCache||page.metadata.hasPendingWrites){
        throw StateError('Report records are not server verified. Refresh when online.');
      }
      result.addAll(page.docs);
      if(result.length>cap)throw StateError('Report exceeds the safe read limit. Choose a smaller date range.');
      if(page.docs.length<250)break;
      next=ordered.startAfterDocument(page.docs.last).limit(250);
    }
    return result;
  }
  Query<ReportMap> _range(Query<ReportMap> q,String field,String start,String end)=>q.where(field,isGreaterThanOrEqualTo:start).where(field,isLessThan:end).orderBy(field);
  Query<ReportMap> _months(Query<ReportMap> q,String field,SearchReportPeriod p)=>_range(q,field,p.firstMonth,p.nextMonth);
  Query<ReportMap> _dates(Query<ReportMap> q,String field,SearchReportPeriod p)=>_range(q,field,reportDate(p.start),reportDate(p.end));
  String _money(int v)=>financeMoney(v);
  int _due(FinanceBill b)=>b.remainingMinor>0?b.remainingMinor:0;
  Map<String,String> _billMetrics(List<FinanceBill> bills)=>{'Billed':_money(bills.fold<int>(0,(n,b)=>n+b.amountMinor)),'Paid against bills':_money(bills.fold<int>(0,(n,b)=>n+b.paidMinor)),'Outstanding':_money(bills.fold<int>(0,(n,b)=>n+_due(b)))};

  Future<SearchReport> bills(SearchReportPeriod p,{String studentId='',String staffId='',String name=''})async{
    final salary=staffId.isNotEmpty;
    Query<ReportMap> q=db.collection(salary?'finance_salary_bills':'finance_fee_bills');
    if(studentId.isNotEmpty)q=q.where('studentId',isEqualTo:studentId);
    if(salary)q=q.where('staffId',isEqualTo:staffId);
    // Single-person history needs only an existing single-field index.
    // For school reports, restrict reads to the selected billing period.
    final scoped=studentId.isNotEmpty||salary;
    final docs=await _all(scoped?q:_months(q,'month',p));
    final bills=docs.map(FinanceBill.fromSnapshot).where((b)=>b.month.compareTo(p.firstMonth)>=0&&b.month.compareTo(p.nextMonth)<0).toList()
      ..sort((a,b)=>a.month.compareTo(b.month));
    final title=salary?'Salary report':studentId.isEmpty?'All students fee report':'Student fee details';
    if(!scoped){
      final students=await _all(db.collection('students'));
      final classes=await _all(db.collection('classes'));
      final names={for(final d in classes) d.id:SchoolClass.fromSnapshot(d).label};
      final byStudent=<String,List<FinanceBill>>{};
      for(final b in bills)byStudent.putIfAbsent(b.studentId,()=>[]).add(b);
      final rows=<List<String>>[];
      for(final d in students){
        final s=StudentRecord.fromSnapshot(d);
        if(s.isDraft)continue;
        final values=byStudent.remove(s.id)??[];
        final totals=_billMetrics(values);
        rows.add([s.fullName,s.admissionNo,names[s.classId]??s.classId,totals['Billed']!,totals['Paid against bills']!,totals['Outstanding']!]);
      }
      // Preserve charges for historical or missing student profiles.
      for(final e in byStudent.entries){
        final totals=_billMetrics(e.value);
        rows.add([e.value.first.studentName,e.key,e.value.first.className,totals['Billed']!,totals['Paid against bills']!,totals['Outstanding']!]);
      }
      rows.sort((a,b)=>a[0].compareTo(b[0]));
      return SearchReport(title,p.label,['Student','Admission','Current class','Billed','Paid','Outstanding'],rows,metrics:_billMetrics(bills),note:'Billing-period totals; paid amounts reflect all payments against these bills, not cash received during this period.');
    }
    return SearchReport(title,'$name · ${p.label}',['Month','Charge','Billed','Paid','Outstanding'],[
      for(final b in bills)[b.month,b.title.isEmpty?b.category:b.title,_money(b.amountMinor),_money(b.paidMinor),_money(_due(b))],
    ],metrics:_billMetrics(bills),note:'Billing-period totals. Payments may have been collected in another month.');
  }

  Future<SearchReport> cash(SearchReportPeriod p)async{
    final docs=await _all(_months(db.collection('finance_ledger'),'postedMonth',p));
    final credits=<String,int>{},debits=<String,int>{};
    for(final d in docs){
      final e=FinanceEntry.fromSnapshot(d);
      if(e.direction=='credit')credits.update(e.postedMonth,(v)=>v+e.amountMinor,ifAbsent:()=>e.amountMinor);
      if(e.direction=='debit')debits.update(e.postedMonth,(v)=>v+e.amountMinor,ifAbsent:()=>e.amountMinor);
    }
    final c=credits.values.fold<int>(0,(a,b)=>a+b),d=debits.values.fold<int>(0,(a,b)=>a+b);
    final months=[for(var m=p.start;m.isBefore(p.end);m=DateTime(m.year,m.month+1))financeMonth(m)];
    return SearchReport('School income & expenditure',p.label,['Month','Credit / cash in','Debit / cash out','Net cash'],[
      for(final m in months)[m,_money(credits[m]??0),_money(debits[m]??0),_money((credits[m]??0)-(debits[m]??0))],
    ],metrics:{'Total credit / income':_money(c),'Total debit':_money(d),'Net cash':_money(c-d)},note:'Actual posted finance-ledger cash movements. Not an accrual profit statement; inventory sales are not added a second time.');
  }

  Future<SearchReport> attendance(SearchReportPeriod p,String id,String name,{required bool owner})async{
    final docs=owner?await _all(db.collectionGroup('marks').where('studentId',isEqualTo:id)):
      await _all(_dates(db.collection('parent_attendance').doc(id).collection('days'),'date',p));
    final rows=docs.where((d)=>!owner||d.reference.path.startsWith('attendance_days/')).map((d)=>d.data()).where((d)=>const ['present','absent','late','leave'].contains(d['status'])&&reportText(d['date']).compareTo(reportDate(p.start))>=0&&reportText(d['date']).compareTo(reportDate(p.end))<0).toList()
      ..sort((a,b)=>reportText(a['date']).compareTo(reportText(b['date'])));
    int count(String s)=>rows.where((r)=>r['status']==s).length;
    final rate=rows.isEmpty?'—':((count('present')+count('late'))/rows.length*100).toStringAsFixed(1)+'%';
    return SearchReport('Student attendance report','$name · ${p.label}',['Date','Class ID','Status'],[
      for(final r in rows)[reportText(r['date']),reportText(r['classId']),reportText(r['status'])],
    ],metrics:{'Present':count('present').toString(),'Absent':count('absent').toString(),'Late':count('late').toString(),'Leave':count('leave').toString(),'Attendance':rate},note:'Based on saved student attendance history. Unmarked days are not counted. Legacy records may require the existing attendance sync.');
  }

  Future<SearchReport> studentResults(SearchReportPeriod p,String id,String name,{required bool owner})async{
    // Owner can query the existing cross-collection marks index. Principal
    // uses the permitted examination collections, without any new rule grant.
    final records=<({ReportMap exam,num score})>[];
    if(owner){
      final docs=await _all(db.collectionGroup('marks').where('studentId',isEqualTo:id));
      for(final mark in docs){
        if(!mark.reference.path.startsWith('examinations/')||mark.reference.path.split('/').length!=4)continue;
        final score=mark.data()['score'];
        if(score is! num)continue;
        final paper=(await mark.reference.parent.parent!.get(server)).data();
        if(paper!=null&&_releasedIn(paper,p))records.add((exam:paper,score:score));
      }
    }else{
      final papers=await _all(_dates(db.collection('examinations'),'examDate',p),cap:1000);
      for(final paper in papers){
        if(!_releasedIn(paper.data(),p))continue;
        final mark=(await paper.reference.collection('marks').doc(id).get(server)).data();
        if(mark?['score'] is num)records.add((exam:paper.data(),score:mark!['score'] as num));
      }
    }
    records.sort((a,b)=>reportText(a.exam['examDate']).compareTo(reportText(b.exam['examDate'])));
    num obtained=0,maximum=0;
    for(final r in records){obtained+=r.score;maximum+=r.exam['maxMarks'] as num;}
    return SearchReport('Released results / DMC','$name · ${p.label}',['Date','Exam / term','Class','Subject','Marks','Maximum'],[
      for(final r in records)[reportText(r.exam['examDate']),reportText(r.exam['sessionTitle']??r.exam['title']),reportText(r.exam['className']),reportText(r.exam['subject']),r.score.toString(),reportText(r.exam['maxMarks'])],
    ],metrics:{'Released papers':records.length.toString(),'Marks':obtained.toString(),'Maximum':maximum.toString(),'Percentage':maximum==0?'—':(obtained/maximum*100).toStringAsFixed(1)+'%'},note:'Released papers with recorded scores only. Missing or draft scores are excluded, not treated as zero. Select the desired month or year; this is a detailed marks report, not a promotion decision.');
  }
  bool _releasedIn(ReportMap e,SearchReportPeriod p){
    final date=reportText(e['examDate']);
    return e['resultStatus']=='released'&&e['maxMarks'] is num&&(e['maxMarks'] as num)>0&&date.compareTo(reportDate(p.start))>=0&&date.compareTo(reportDate(p.end))<0;
  }

  Future<SearchReport> schoolResults(SearchReportPeriod p)async{
    final papers=await _all(_dates(db.collection('examinations'),'examDate',p),cap:1000);
    final rows=<List<String>>[];
    int count=0,paperCount=0;num obtained=0,maximum=0;
    for(final d in papers){
      final e=d.data();
      if(!_releasedIn(e,p))continue;
      final marks=await _all(d.reference.collection('marks'),cap:12000);
      final scores=marks.map((m)=>m.data()['score']).whereType<num>().toList();
      count+=scores.length;
      if(count>12000)throw StateError('Too many recorded marks for this report. Choose a month instead.');
      final max=e['maxMarks'] as num;
      final total=scores.fold<num>(0,(n,s)=>n+s),possible=max*scores.length;
      obtained+=total;maximum+=possible;paperCount++;
      rows.add([reportText(e['examDate']),reportText(e['sessionTitle']??e['title']),reportText(e['className']),reportText(e['subject']),scores.length.toString(),total.toString(),possible.toString(),possible==0?'—':(total/possible*100).toStringAsFixed(1)+'%']);
    }
    rows.sort((a,b)=>a[0].compareTo(b[0]));
    return SearchReport('School released results report',p.label,['Date','Exam','Class','Subject','Scores','Obtained','Possible','Average %'],rows,metrics:{
      'Released papers':paperCount.toString(),'Recorded scores':count.toString(),'Weighted average':maximum==0?'—':(obtained/maximum*100).toStringAsFixed(1)+'%',
    },note:'Weighted by total possible marks. Only released recorded scores are included; missing marks are not treated as zero.');
  }

  Future<SearchReport> schoolAttendance(SearchReportPeriod p)async{
    final days=await _all(_dates(db.collection('attendance_days'),'date',p),cap:3000);
    final students=await _all(db.collection('students'));
    final classes=await _all(db.collection('classes'));
    final names={for(final d in students)d.id:StudentRecord.fromSnapshot(d)};
    final labels={for(final d in classes)d.id:SchoolClass.fromSnapshot(d).label};
    final byStudent=<String,Map<String,int>>{};
    final totals=<String,int>{};
    int read=0;
    for(final day in days){
      final marks=await _all(day.reference.collection('marks'));
      read+=marks.length;
      if(read>12000)throw StateError('Attendance report exceeds the safe read limit. Choose a month instead.');
      for(final mark in marks){
        final d=mark.data(),status=reportText(d['status']);
        if(!const ['present','absent','late','leave'].contains(status))continue;
        final id=reportText(d['studentId']);
        if(id.isEmpty)continue;
        byStudent.putIfAbsent(id,()=>{}).update(status,(n)=>n+1,ifAbsent:()=>1);
        totals.update(status,(n)=>n+1,ifAbsent:()=>1);
      }
    }
    final rows=<List<String>>[];
    String rate(Map<String,int> counts){
      final n=counts.values.fold<int>(0,(a,b)=>a+b);
      return n==0?'—':(((counts['present']??0)+(counts['late']??0))/n*100).toStringAsFixed(1)+'%';
    }
    for(final id in {...names.keys,...byStudent.keys}){
      final s=names[id];if(s?.isDraft==true&&!byStudent.containsKey(id))continue;
      final counts=byStudent[id]??{};
      rows.add([s?.fullName??id,s?.admissionNo??id,labels[s?.classId]??s?.classId??'',for(final status in ['present','absent','late','leave'])(counts[status]??0).toString(),rate(counts)]);
    }
    rows.sort((a,b)=>a[0].compareTo(b[0]));
    return SearchReport('All students attendance report',p.label,['Student','Admission','Current class','Present','Absent','Late','Leave','Attendance'],rows,
      metrics:{'Recorded attendance':rate(totals),'Recorded marks':totals.values.fold<int>(0,(a,b)=>a+b).toString()},note:'Based on saved registers, including historical classes. Unmarked days are excluded; current class is shown for identification.');
  }

  Future<SearchReport> assessments(SearchReportPeriod p,{String staffId='',String name='',bool resultsOnly=false})async{
    final teacher=staffId.isNotEmpty;
    final exams=db.collection('examinations'),work=db.collection('classwork');
    final papers=await _all(teacher?exams.where('staffId',isEqualTo:staffId):_dates(exams,'examDate',p));
    final rows=<List<String>>[];
    int released=0,submitted=0,draft=0,workCount=0;
    for(final d in papers){
      final e=d.data(),date=reportText(e['examDate']);
      if(date.compareTo(reportDate(p.start))<0||date.compareTo(reportDate(p.end))>=0)continue;
      final status=reportText(e['resultStatus']);
      if(resultsOnly&&status!='released')continue;
      if(status=='released')released++;else if(status=='submitted')submitted++;else{draft++;}
      rows.add([date,reportText(e['className']),reportText(e['subject']),reportText(e['sessionTitle']??e['title']),status,reportText(e['maxMarks'])]);
    }
    if(!resultsOnly){
      final items=await _all(teacher?work.where('staffId',isEqualTo:staffId):_dates(work,'dueDate',p));
      for(final d in items){
        final e=d.data(),date=reportText(e['dueDate']);
        if(date.compareTo(reportDate(p.start))<0||date.compareTo(reportDate(p.end))>=0)continue;
        workCount++;
        rows.add([date,reportText(e['className']??e['classId']),reportText(e['subject']),reportText(e['title']),e['active']==false?'Archived':reportText(e['kind']),'—']);
      }
    }
    rows.sort((a,b)=>a[0].compareTo(b[0]));
    return SearchReport(resultsOnly?'School released results report':teacher?'Teacher assessment report':'School examinations & assessments',teacher?'$name · ${p.label}':p.label,['Date','Class','Subject','Assessment','Status','Maximum marks'],rows,metrics:{'Released papers':released.toString(),'Submitted':submitted.toString(),'Draft / other':draft.toString(),'Classwork':workCount.toString()},note:'Paper and classwork status report. For individual scores use the student DMC or the examination marks review screen.');
  }
}
