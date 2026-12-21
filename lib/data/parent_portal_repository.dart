import 'school_tenant_scope.dart';
import 'database_usage.dart';
import 'school_sync_session.dart';
import 'school_download_history.dart';
import 'parent_attendance_query.dart';
import 'analytics_period.dart';
import 'finance_history_query.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

// These views deliberately exclude other students, internal notes and full
// class rosters. Do not grant parents access to students or examinations.
Map<String,dynamic> parentPick(Map<String,dynamic> d,List<String> keys)=>
  {for(final key in keys)if(d.containsKey(key))key:d[key]};
Map<String,dynamic> _map(dynamic v)=>v is Map?Map<String,dynamic>.from(v):{};
const parentPaperFields=['classId','title','sessionTitle','kind','category','subject','examDate','paperType',
  'startMinute','endMinute','maxMarks','resultStatus','active','cycleId','rescheduleReason','syllabusCoverage'];
const parentCycleFields=['status','category','startDate','endDate','excludedDates'];
const parentAttendanceFields=['studentId','classId','date','status'];

void writeParentChildViews(void Function(DocumentReference<Map<String,dynamic>>,Map<String,dynamic>) set,
    FirebaseFirestore db,String id,Map<String,dynamic> d,{List<String>? history,String? className}) {
  final details=_map(d['details']);
  final student=_map(details['student']),academic=_map(details['academic']);
  final classId=(d['classId']??academic['classId']??'').toString();
  final profile={...parentPick(d,['fullName','admissionNo','rollNo','gender','status','active']),
    ...parentPick(student,['dateOfBirth','gender','nationality']),
    'classId':classId,
    if(academic['admissionDate']!=null)'admissionDate':academic['admissionDate'],
    if(academic['admissionDate']==null&&d['admittedAt'] is Timestamp)
      'admissionDate':(d['admittedAt'] as Timestamp).toDate().toIso8601String().split('T').first,
  };
  final child=db.collection('parent_children').doc(id);
  set(child,{'fullName':d['fullName']??'Student','guardianName':d['guardianName']??'','classId':classId,'className':className??classId,
    'academicYear':_map(_map(d['details'])['academic'])['academicYear']?.toString()??'',
    if(history!=null)'historyClassIds':FieldValue.arrayUnion(history)});
  set(db.collection('parent_profiles').doc(id),profile);
  set(db.collection('parent_documents').doc(id),{'photoPath':d['photoPath']??'','attachments':_map(d['attachments'])});
}
class ParentPortalRepository {
  ParentPortalRepository({FirebaseFirestore? db,FirebaseAuth? auth})
    :db=db??FirebaseFirestore.instance,auth=auth??FirebaseAuth.instance;
  final FirebaseFirestore db;
  final FirebaseAuth auth;
  static const server=GetOptions(source:Source.server);
  String get uid=>auth.currentUser?.uid??(throw StateError('Sign in again.'));
  Future<Map<String,dynamic>> _account()async{
    final account=(await db.collection('users').doc(uid).get(server)).data();
    if(account==null||account['active']!=true||account['removed']==true||account['role']!='parent'){
      throw StateError('This parent account is not active.');
    }
    return account;
  }
  // Grants are verified independently by the rules on each protected read.
  // Avoid overwriting an unchanged grant (including across app restarts).
  Future<void> _ensureClassGrant(String accountUid,String classId,String childId)async{
    if(uid!=accountUid)throw StateError('School account changed.');
    final ref=db.collection('parent_class_grants').doc(accountUid).collection('classes').doc(classId);
    final existing=await ref.get(server);
    if(uid!=accountUid)throw StateError('School account changed.');
    if(existing.data()?['studentId']!=childId)await ref.set({'studentId':childId});
  }
  List<String> _ids(Map<String,dynamic> a)=>(a['linkedStudentIds'] as List? ?? []).whereType<String>().toSet().toList();
  Future<Map<String,dynamic>> children()async{
    final a=await _account(),rows=<Map<String,dynamic>>[];
    for(final id in _ids(a)){
      final d=(await db.collection('parent_children').doc(id).get(server)).data();
      rows.add({'id':id,'name':d?['fullName']??id,'guardianName':d?['guardianName'],'className':d?['className'],'needsSync':d==null});
    }
    return {'rows':rows};
  }
  /// Daily history only: full-period analytics continue to use section().
  /// Recheck child linkage and permission before each page.
  Future<ParentAttendancePage> attendancePage(String id,SchoolDownloadHistory history,
      {QueryDocumentSnapshot<Map<String,dynamic>>? after})async{
    final accountUid=uid;
    final a=await _account();
    if(uid!=accountUid||!_ids(a).contains(id)||
        _map(a['permissions'])['parent_attendance']==false){
      throw StateError('Attendance access unavailable.');
    }
    final base=parentAttendanceHistoryQuery(
      db.collection('parent_attendance').doc(id).collection('days'),history,schoolHistoryNow())
      .orderBy(FieldPath.documentId,descending:true);
    if(after!=null&&after.reference.parent.path!='parent_attendance/$id/days'){
      throw StateError('Invalid attendance cursor.');
    }
    final page=await (after==null?base:base.startAfterDocument(after)).limit(50)
      .get(server).timeout(const Duration(seconds:20));
    if(uid!=accountUid||page.metadata.isFromCache||page.metadata.hasPendingWrites){
      throw StateError('Attendance page is not verified.');
    }
    DatabaseUsage.instance.record('Parent attendance',reads:page.docs.isEmpty?1:page.docs.length,queries:1);
    return ParentAttendancePage(
      {for(final d in page.docs)if(d.data()['status']!='unmarked')d.id:d.data()},
      page.docs.isEmpty?after:page.docs.last,page.docs.length==50);
  }
  Future<Map<String,dynamic>> section(String id,String section,{SchoolDownloadHistory? attendanceHistory,AnalyticsPeriod? feeOverviewPeriod})async{
    final accountUid=uid;
    final a=await _account();
    if(uid!=accountUid)throw StateError('School account changed.');
    if(!_ids(a).contains(id))throw StateError('This student is not linked to your account.');
    final key=const {'profile':'parent_profile','fees':'parent_fees','attendance':'parent_attendance',
      'exams':'parent_exams','tests':'parent_exams','assignments':'parent_exams','homework':'parent_exams','documents':'parent_documents'}[section];
    if(key==null||_map(a['permissions'])[key]==false)throw StateError('This section is unavailable.');
    if(section=='profile'){
      final p=(await db.collection('parent_profiles').doc(id).get(server)).data();
      if(p==null)throw StateError('Ask the school owner to sync parent records.');
      final c=(await db.collection('parent_children').doc(id).get(server)).data();
      return {'profile':{...p,'className':c?['className']??p['classId']}};
    }
    if(section=='documents'){
      final p=(await db.collection('parent_documents').doc(id).get(server)).data();
      if(p==null)throw StateError('Ask the school owner to sync parent records.');
      final files=_map(p['attachments']).values.whereType<Map>().map((f)=>Map<String,dynamic>.from(f)).toList();
      if(p['photoPath'] is String&&(p['photoPath'] as String).isNotEmpty){
        files.add({'path':p['photoPath'],'name':'Profile photo.webp','contentType':'image/webp'});
      }
      return {'rows':files.where((f)=>f['path'] is String&&
        ((f['path'] as String).startsWith('student-documents/$id/')||(f['path'] as String).startsWith('student-photos/$id/'))).toList()};
    }
    if(section=='fees'){
      final billQuery=db.collection('finance_fee_bills').where('studentId',isEqualTo:id);
      final months=feeOverviewPeriod==null?null:financeAnalyticsMonths(feeOverviewPeriod);
      void checkAccount(){if(uid!=accountUid)throw StateError('School account changed.');}
      final shared=feeOverviewPeriod==null?null:SchoolSyncSession.instance.completeFinanceBills(billQuery,uid:accountUid,includePaid:true,months:months);
      // Detailed receipts must remain complete, including a payment made
      // this month against an old bill. Only the overview narrows paid bills.
      final bills=shared??(feeOverviewPeriod==null?await _all(billQuery):
        await readFinanceHistory(billQuery,includePaid:true,months:months,checkAccount:checkAccount,scoped:true));
      if(feeOverviewPeriod!=null){
        checkAccount();
        final sales=await _all(db.collection('inventory_sales').where('customerType',isEqualTo:'student').where('customerId',isEqualTo:id));
        checkAccount();
        return {'rows':<Map<String,dynamic>>[
          for(final doc in bills)parentPick(doc.data(),['title','month','category','amountMinor','paidMinor','status','currency','dueDate','originalAmountMinor','adjustmentMinor']),
          for(final doc in sales){
            'title':doc.data()['itemName'],'category':doc.data()['department']??'stationery',
            'month':_month(doc.data()['soldAt']),'amountMinor':doc.data()['totalMinor'],
            'paidMinor':doc.data()['paidMinor']??doc.data()['totalMinor'],'status':doc.data()['paymentStatus']??'paid',
          },
        ]};
      }
      final sales=await _all(db.collection('inventory_sales').where('customerType',isEqualTo:'student').where('customerId',isEqualTo:id));
      final receipts=await _all(db.collection('finance_ledger').where('studentId',isEqualTo:id).where('sourceType',isEqualTo:'fee').where('direction',isEqualTo:'credit'));
      final reversals=await _all(db.collection('finance_ledger').where('studentId',isEqualTo:id).where('sourceType',isEqualTo:'fee_reversal').where('direction',isEqualTo:'debit'));
      final collections=await _all(db.collection('inventory_payments').where('customerId',isEqualTo:id));
      final byBill=<String,List<Map<String,dynamic>>>{};
      int? advanceMinor;
      try{
        final wallet=await db.collection('finance_student_advances').doc(id).get(server);
        final quick=await _all(db.collection('finance_quick_payments').where('studentId',isEqualTo:id));
        advanceMinor=(wallet.data()?['balanceMinor'] as num?)?.toInt()??0;
        final quickReversals=await _all(db.collection('finance_quick_reversal_links').where('studentId',isEqualTo:id));
        for(final reversal in quickReversals){
          final d=reversal.data();
          for(final a in (d['advanceAllocations'] as List? ?? []).whereType<Map>()){
            byBill.putIfAbsent('fee:'+a['billId'].toString(),()=>[]).add({'id':d['correctionId'],'amountMinor':-(a['amountMinor'] as int),'date':_day(d['createdAt']),'method':'Advance application reversed (not cash)','reference':d['paymentId']});
          }
        }
        for(final receipt in quick){
          final summary=_map(receipt.data()['summary']);
          for(final allocation in (summary['allocations'] as List? ?? []).whereType<Map>()){
            final amount=(allocation['advanceMinor'] as num?)?.toInt()??0;
            if(amount<=0)continue;
            byBill.putIfAbsent('fee:'+allocation['billId'].toString(),()=>[]).add({'id':receipt.id,'amountMinor':amount,'date':_day(receipt.data()['createdAt']),'method':'Advance applied (not new cash)','reference':summary['reference']});
          }
        }
      }on FirebaseException catch(e){if(e.code!='permission-denied')rethrow;}
      for(final receipt in receipts){
        final d=receipt.data();
        byBill.putIfAbsent('fee:${d['sourceId']}',()=>[]).add({
          'id':receipt.id,'amountMinor':d['amountMinor'],'date':_day(d['createdAt']),
          'method':d['method'],'reference':d['reference'],
        });
      }
      for(final receipt in reversals){
        final d=receipt.data();
        byBill.putIfAbsent('fee:${d['sourceId']}',()=>[]).add({'id':receipt.id,'amountMinor':-(d['amountMinor'] as int),'date':_day(d['createdAt']),'method':'Fee reversal / refund','reference':d['reference']});
      }
      for(final receipt in collections){
        final d=receipt.data();
        byBill.putIfAbsent('sale:${d['saleId']}',()=>[]).add({
          'id':receipt.id,'amountMinor':d['amountMinor'],'date':_day(d['collectedAt']),'method':d['method'],
        });
      }
      final rows=<Map<String,dynamic>>[
        for(final d in bills) {...parentPick(d.data(),['title','month','category','amountMinor','paidMinor','status','currency','dueDate','originalAmountMinor','adjustmentMinor']),
          'receipts':byBill['fee:${d.id}']??[]},
        for(final d in sales) {
          'title':'${d.data()['itemName']} × ${d.data()['quantity']}',
          'category':d.data()['department']??'stationery',
          'month':_month(d.data()['soldAt']),
          'amountMinor':d.data()['totalMinor'],
          'paidMinor':d.data()['paidMinor']??d.data()['totalMinor'],
          'status':d.data()['paymentStatus']??'paid',
          'currency':d.data()['currency'],
          'receipts':_saleReceipts(d.data(),byBill['sale:${d.id}']??[]),
        },
      ]..sort((a,b)=>(b['month']??'').toString().compareTo((a['month']??'').toString()));
      if(uid!=accountUid)throw StateError('School account changed.');
      return {'rows':rows,if(advanceMinor!=null)'advanceMinor':advanceMinor};
    }
    if(section=='attendance'){
      final attendanceQuery=db.collection('parent_attendance').doc(id).collection('days');
      final history=attendanceHistory??const SchoolDownloadHistory();
      final now=schoolHistoryNow();
      final shared=SchoolSyncSession.instance.completeParentAttendance(id,attendanceQuery,history,now,uid:accountUid);
      final docs=shared??await _attendancePages(parentAttendanceHistoryQuery(attendanceQuery,history,now),accountUid);
      if(uid!=accountUid)throw StateError('School account changed.');
      final rows=docs.map((d)=>d.data()).where((d)=>d['status']!='unmarked').toList()
        ..sort((a,b)=>(b['date']??'').toString().compareTo((a['date']??'').toString()));
      return {'rows':rows};
    }
    final child=(await db.collection('parent_children').doc(id).get(server)).data();
    if(child==null)throw StateError('Ask the school owner to sync parent records.');
    final current=child['classId']?.toString()??'';
    if(section=='assignments'||section=='homework'){
      final history=await _all(db.collection('parent_classwork_history').doc(id).collection('items'));
      final work=<String,Map<String,dynamic>>{for(final d in history)d.id:{...d.data(),'active':false}};
      if(current.isNotEmpty){
        await _ensureClassGrant(accountUid,current,id);
        for(final d in await _all(db.collection('classwork').where('classId',isEqualTo:current))){
          work[d.id]=d.data();
        }
      }
      final rows=work.entries.where((e)=>e.value['kind']==(section=='assignments'?'assignment':'homework')).map((e)=>{'id':e.key,...parentPick(e.value,['title','subject','instructions','syllabusCoverage','dueDate','active','kind','classId'])}).toList()
        ..sort((a,b)=>(b['dueDate']??'').toString().compareTo((a['dueDate']??'').toString()));
      return {'rows':rows};
    }
    final classes={current,...(child['historyClassIds'] as List? ?? []).whereType<String>()}..remove('');
    final rows=<Map<String,dynamic>>[];
    final cycles=<String,Map<String,dynamic>>{};
    for(final classId in classes){
      // Grants are not trusted claims: rules verify the linked child and
      // current or historical roster on every timetable read.
      await _ensureClassGrant(accountUid,classId,id);
      final docs=await _all(db.collection('parent_class_schedules').doc(classId).collection('papers'));
      for(final doc in docs){
        final paper=doc.data();
        if(section=='tests' ? paper['kind']!='test' : paper['kind']=='test')continue;
        if(paper['active']!=true&&paper['resultStatus']!='released')continue;
        Map<String,dynamic>? mark;
        if(paper['resultStatus']=='released'){
          try{
            mark=(await db.collection('examinations').doc(doc.id).collection('marks').doc(id).get(server)).data();
          }on FirebaseException catch(e){if(e.code!='permission-denied')rethrow;}
        }
        // Never show an old class's paper unless this child has a released mark.
        if(classId!=current&&mark==null)continue;
        final cycleId=paper['cycleId'];
        if(cycleId is String&&cycleId.isNotEmpty&&!cycles.containsKey(cycleId)){
          cycles[cycleId]=(await db.collection('parent_term_summaries').doc(cycleId).get(server)).data()??{};
        }
        final cycle=cycles[cycleId]??{};
        rows.add({...paper,'cycleStatus':cycle['status']??'',
          'academicSession':cycleId is String&&cycleId.isNotEmpty?cycleId:'${paper['sessionTitle']??paper['category']??'Unspecified'}',
          'schoolClosure':_map(cycle['excludedDates'])[paper['examDate']]??'',
          if(mark?['score'] is num)'score':mark!['score']});
      }
    }
    rows.sort((a,b)=>(b['examDate']??'').toString().compareTo((a['examDate']??'').toString()));
    return {'rows':rows};
  }

  static List<Map<String,dynamic>> _saleReceipts(Map<String,dynamic> sale,List<Map<String,dynamic>> later){
    final paid=sale['paidMinor']??sale['totalMinor'];
    final collected=later.fold<num>(0,(sum,r)=>sum+(r['amountMinor'] is num?r['amountMinor'] as num:0));
    final initial=paid is num?paid-collected:0;
    return [
      if(initial>0) {'id':sale['saleId'],'amountMinor':initial,'date':_day(sale['soldAt']),'method':sale['paymentMethod'],'initial':true},
      ...later,
    ]..sort((a,b)=>(b['date']??'').toString().compareTo((a['date']??'').toString()));
  }
  static String _day(dynamic value){
    if(value is! Timestamp)return '';
    return value.toDate().toUtc().add(const Duration(hours:5)).toIso8601String().split('T').first;
  }
  static Future<void> archiveClasswork(FirebaseFirestore db,String id,String classId)async{
    // Capture only records already created before transfer; never grant
    // access to future work posted to a former class.
    final work=await _all(db.collection('classwork').where('classId',isEqualTo:classId));
    for(final d in work){
      await db.collection('parent_classwork_history').doc(id).collection('items').doc(d.id)
        .set(parentPick(d.data(),['title','subject','instructions','syllabusCoverage','dueDate','kind','classId','active']));
    }
  }
  static String _month(dynamic value){
    if(value is! Timestamp)return '';
    final date=value.toDate().toUtc().add(const Duration(hours:5));
    return '${date.year}-${date.month.toString().padLeft(2,'0')}';
  }
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> _attendancePages(
      Query<Map<String,dynamic>> query,String accountUid)async{
    final result=<QueryDocumentSnapshot<Map<String,dynamic>>>[];
    while(true){
      if(uid!=accountUid)throw StateError('School account changed.');
      final page=await (result.isEmpty?query:query.startAfterDocument(result.last)).limit(250).get(server);
      if(uid!=accountUid)throw StateError('School account changed.');
      result.addAll(page.docs);
      if(page.docs.length<250)return result;
    }
  }

  static Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> _all(Query<Map<String,dynamic>> query)async{
    final result=<QueryDocumentSnapshot<Map<String,dynamic>>>[];
    final ordered=query.orderBy(FieldPath.documentId);
    while(true){
      final page=await (result.isEmpty?ordered:ordered.startAfterDocument(result.last)).limit(250).get(server);
      result.addAll(page.docs);
      if(page.docs.length<250)return result;
    }
  }

  static Future<String> classLabel(FirebaseFirestore db,String id,{SchoolTenantScope? tenant})async{
    if(id.isEmpty)return '';
    final c=(await (tenant?.collection('classes') ?? db.collection('classes')).doc(id).get(server)).data();
    if(c==null)return id;
    final name=[c['name'],c['section']].whereType<String>().where((s)=>s.isNotEmpty).join(' – ');
    return name.isEmpty?id:name;
  }
  static Future<void> syncPaper(FirebaseFirestore db,String id)async{
    final p=(await db.collection('examinations').doc(id).get(server)).data();
    if(p==null||p['classId'] is! String)return;
    await db.collection('parent_class_schedules').doc(p['classId'] as String).collection('papers').doc(id).set(parentPick(p,parentPaperFields));
  }
  static Future<void> syncCycle(FirebaseFirestore db,String id)async{
    final p=(await db.collection('exam_term_cycles').doc(id).get(server)).data();
    if(p!=null)await db.collection('parent_term_summaries').doc(id).set(parentPick(p,parentCycleFields));
  }

  // One-time repair for pre-existing records, also usable after old app builds.
  // Only owner can enumerate parent accounts. Writes are idempotent.
  Future<int> syncExisting()async{
    final users=await db.collection('users').where('role',isEqualTo:'parent').get(server);
    final ids=<String>{for(final u in users.docs)if(u.data()['removed']!=true)
      ...(u.data()['linkedStudentIds'] as List? ?? []).whereType<String>()};
    final classes=await db.collection('classes').get(server);
    for(final id in ids){
      final child=(await db.collection('students').doc(id).get(server)).data();
      if(child==null||child['status']=='draft')continue;
      final history=<String>[];
      for(final c in classes.docs){
        if((await db.collection('class_rosters').doc(c.id).collection('students').doc(id).get(server)).exists)history.add(c.id);
      }
      final batch=db.batch();
      writeParentChildViews((ref,data)=>batch.set(ref,data,ref.parent.id=='parent_children'?SetOptions(merge:true):null),db,id,child,history:history);
      final classId=child['classId'];
      final klass=classes.docs.where((d)=>d.id==classId).firstOrNull?.data();
      if(klass!=null)batch.set(db.collection('parent_children').doc(id),{'className':
        [klass['name'],klass['section']].whereType<String>().where((s)=>s.isNotEmpty).join(' – ')},SetOptions(merge:true));
      await batch.commit();
      final marks=await db.collectionGroup('marks').where('studentId',isEqualTo:id).get(server);
      // Attendance provides dated evidence of former-class membership.
      // Restore only work published on a day with a recorded attendance
      // mark for that child in that class; never assume continuous enrollment.
      final verifiedDays=<String,Set<String>>{};
      for(final m in marks.docs){
        final parent=m.reference.parent.parent;
        if(parent==null||parent.parent.id!='attendance_days'||m.id!=id)continue;
        final d=m.data(),klass=d['classId'],date=d['date'];
        if(klass is String&&klass!=classId&&date is String&&
          ['present','late','absent','leave'].contains(d['status'])){
          verifiedDays.putIfAbsent(klass,()=>{}).add(date);
        }
      }
      for(final entry in verifiedDays.entries){
        if(!history.contains(entry.key))continue;
        final work=await _all(db.collection('classwork').where('classId',isEqualTo:entry.key));
        for(final item in work){
          final d=item.data();
          if(!entry.value.contains(_day(d['createdAt'])))continue;
          final target=db.collection('parent_classwork_history').doc(id).collection('items').doc(item.id);
          if((await target.get(server)).exists)continue;
          await target.set(parentPick(d,['title','subject','instructions','syllabusCoverage','dueDate','kind','classId','active']));
        }
      }
      for(final m in marks.docs){
        final parent=m.reference.parent.parent;
        if(parent==null||parent.parent.id!='attendance_days'||m.id!=id)continue;
        await db.collection('parent_attendance').doc(id).collection('days').doc(parent.id).set(parentPick(m.data(),parentAttendanceFields));
      }
    }
    final papers=await db.collection('examinations').get(server);
    for(final p in papers.docs){await syncPaper(db,p.id);}
    final cycles=await db.collection('exam_term_cycles').get(server);
    for(final c in cycles.docs){await syncCycle(db,c.id);}
    return ids.length;
  }
}

class ParentAttendancePage{
  const ParentAttendancePage(this.rows,this.cursor,this.hasMore);
  final Map<String,Map<String,dynamic>> rows;
  final QueryDocumentSnapshot<Map<String,dynamic>>? cursor;
  final bool hasMore;
}
