import 'school_admin_client.dart';
import 'school_tenant_scope.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'parent_portal_repository.dart';
import 'school_user_service.dart';
import 'school_repository.dart';
import 'syllabus_repository.dart';

/// Promotion changes placement, never identity or historic financial/academic records.
class StudentPromotionRepository {
  StudentPromotionRepository({FirebaseFirestore? db,FirebaseAuth? auth,this.tenant})
      :db=db??FirebaseFirestore.instance,auth=auth??FirebaseAuth.instance;
  final SchoolTenantScope? tenant;
  static const tenantPromotionEnabled=bool.fromEnvironment('TENANT_PROMOTION_UI');
  static const tenantYearClosingEnabled=bool.fromEnvironment('TENANT_YEAR_CLOSING_UI');
  bool get canPromote=>tenant==null||tenantPromotionEnabled;
  bool get canCloseYear=>tenant==null||(tenantPromotionEnabled&&tenantYearClosingEnabled);
  Future<Map<String,dynamic>> reviewYearClosing({required String sourceYearId,required String targetYearId,bool finalize=false}){
    _owner();
    if(!canCloseYear)throw StateError('Academic-year closing is not enabled.');
    return SchoolAdminClient().request(finalize?'academicYearClosingFinalize':'academicYearClosingPreview',{
      'sourceYearId':sourceYearId,'targetYearId':targetYearId,if(finalize)'confirm':true,
    },tenant?.schoolId);
  }
  final FirebaseFirestore db;
  CollectionReference<Map<String,dynamic>> _collection(String name)=>tenant?.collection(name)??db.collection(name);
  final FirebaseAuth auth;
  static const server=GetOptions(source:Source.server);
  static Map<String,dynamic> map(dynamic v)=>v is Map?Map<String,dynamic>.from(v):{};
  static String label(Map<String,dynamic> c,String id){
    final s=[c['name'],c['section']].whereType<String>().where((v)=>v.isNotEmpty).join(' – ');
    return s.isEmpty?id:s;
  }
  static String day(dynamic v)=>v is Timestamp?v.toDate().toUtc().add(const Duration(hours:5)).toIso8601String().split('T').first:'';
  static bool validYear(String s){
    final m=RegExp(r'^([0-9]{4})[-–]([0-9]{4})$').firstMatch(s);
    return m!=null&&int.parse(m[2]!)==int.parse(m[1]!)+1;
  }
  static bool inPeriod(String date,String start,String end)=>date.isEmpty||(start.isEmpty||date.compareTo(start)>=0)&&date.compareTo(end)<=0;
  void _owner(){if(auth.currentUser?.uid!=(tenant?.uid??schoolOwnerUid))throw StateError('Only the owner can promote students.');}
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> _all(Query<Map<String,dynamic>> q)async{
    final result=<QueryDocumentSnapshot<Map<String,dynamic>>>[];
    final ordered=q.orderBy(FieldPath.documentId);
    while(true){
      final page=await (result.isEmpty?ordered:ordered.startAfterDocument(result.last)).limit(250).get(server);
      result.addAll(page.docs);
      if(page.docs.length<250)return result;
    }
  }
  Future<(List<SchoolClass>,List<StudentRecord>)> loadPlacement()async{
    _owner();
    final results=await Future.wait([_all(_collection('classes')),_all(_collection('students'))]);
    final classes=results[0].map(SchoolClass.fromSnapshot).toList()..sort((a,b)=>a.label.compareTo(b.label));
    final students=results[1].map(StudentRecord.fromSnapshot).where((s)=>s.active&&!s.isDraft).toList()..sort((a,b)=>a.fullName.compareTo(b.fullName));
    return (classes,students);
  }
  String operationId()=>_collection('student_enrollment_history').doc().id;
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> loadAcademicYears(){_owner();return _all(_collection('academic_years'));}
  Future<List<Map<String,dynamic>>> history(String id)async{
    _owner();
    final docs=await _all(_collection('student_enrollment_history').where('studentId',isEqualTo:id));
    return docs.map((d)=>{'id':d.id,...d.data()}).toList()
      ..sort((a,b)=>(b['closedAt'] as Timestamp).compareTo(a['closedAt'] as Timestamp));
  }
  /// Snapshot the exact existing record paths at the time of promotion.
  /// Existing bills and marks remain authoritative, including later corrections
  /// and collections against old balances. No fee or exam is recreated.
  Future<void> promote({required String studentId,required String fromClass,
    required String toClass,required String academicYear,required String term,
    required String operationId,required List<QueryDocumentSnapshot<Map<String,dynamic>>> classwork,String? sourceYearId,String? targetYearId})async{
    _owner();
    if(!canPromote||((sourceYearId!=null||targetYearId!=null)&&!canCloseYear))throw StateError('Tenant placement changes are not enabled.');
    if(!validYear(academicYear)||!['Annual','Term 1','Term 2','Term 3'].contains(term)||(fromClass==toClass&&sourceYearId==null)||fromClass.isEmpty||toClass.isEmpty)throw ArgumentError('Choose different classes and a valid academic year.');
    if(tenant!=null||SchoolAdminClient.atomicDirectoryWrites||sourceYearId!=null){
      await SchoolAdminClient().request('directoryPromoteStudent',{
        'studentId':studentId,'fromClass':fromClass,'toClass':toClass,
        'academicYear':academicYear,'term':term,'operationId':operationId,
        if(sourceYearId!=null)'sourceYearId':sourceYearId,
        if(targetYearId!=null)'targetYearId':targetYearId,
      },tenant?.schoolId);
      return;
    }
    final student=db.collection('students').doc(studentId);
    final historyRef=db.collection('student_enrollment_history').doc('${operationId}_$studentId');
    if((await historyRef.get(server)).exists)return;
    final initial=(await student.get(server)).data();
    if(initial==null||initial['classId']!=fromClass||initial['active']==false||initial['status']=='draft')throw StateError('Student placement changed. Reload the list.');
    final oldAcademic=map(map(initial['details'])['academic']);
    // Match only an explicitly recorded academic year. Never infer a former
    // enrollment from the current calendar or a child's present grade.
    final oldYear=syllabusYearKey(oldAcademic['academicYear']);
    final syllabus=SyllabusRepository(db:db,auth:auth);
    final yearDocs=oldYear.isEmpty?<QueryDocumentSnapshot<SyllabusData>>[]:
      (await syllabus.list(syllabus.years)).where((d)=>syllabusYearKey(d.data()['title'])==oldYear).toList();
    final syllabusPlans=yearDocs.length==1?await syllabus.list(syllabus.plans(fromClass,yearDocs.single.id).where('published',isEqualTo:true)):<QueryDocumentSnapshot<SyllabusData>>[];
    final started=day(initial['enrollmentStartedAt']);
    final end=day(Timestamp.now());
    final sources=await Future.wait([
      _all(db.collectionGroup('marks').where('studentId',isEqualTo:studentId)),
      _all(db.collection('finance_fee_bills').where('studentId',isEqualTo:studentId)),
      _all(db.collection('finance_ledger').where('studentId',isEqualTo:studentId)),
      _all(db.collection('examinations').where('classId',isEqualTo:fromClass)),
    ]);
    final paths=<String,List<String>>{'attendance':[],'exams':[],'papers':[],'fees':[],'receipts':[]};
    for(final mark in sources[0]){
      final data=mark.data(),parts=mark.reference.path.split('/');
      if(parts.length!=4||data['classId']!=fromClass)continue;
      if(parts[0]=='attendance_days'&&inPeriod((data['date']??'').toString(),started,end))paths['attendance']!.add(mark.reference.path);
      if(parts[0]=='examinations'){
        final paper=(await mark.reference.parent.parent!.get(server)).data();
        if(paper!=null&&inPeriod((paper['examDate']??'').toString(),started,end))paths['exams']!.add(mark.reference.path);
      }
    }
    for(final paper in sources[3]){
      final data=paper.data();
      if(map(data['rosterSnapshot']).containsKey(studentId)&&inPeriod((data['examDate']??'').toString(),started,end))paths['papers']!.add(paper.reference.path);
    }
    final billIds=<String>{};
    for(final bill in sources[1]){
      if(bill.data()['classId']!=fromClass)continue;
      final created=day(bill.data()['createdAt']);
      if(!inPeriod(created,started,end))continue;
      billIds.add(bill.id);paths['fees']!.add(bill.reference.path);
    }
    for(final receipt in sources[2]){
      if(receipt.data()['sourceType']=='fee'&&billIds.contains(receipt.data()['sourceId']))paths['receipts']!.add(receipt.reference.path);
    }
    final work=<QueryDocumentSnapshot<Map<String,dynamic>>>[];
    // Keep former-class material for owner review. For legacy enrollments,
    // only work on a recorded attendance day is verified for parent access.
    final verifiedDays=<String>{for(final mark in sources[0])if(mark.reference.path.startsWith('attendance_days/')&&mark.data()['classId']==fromClass&&['present','late','absent','leave'].contains(mark.data()['status']))(mark.data()['date']??'').toString()};
    for(final item in classwork){
      final created=day(item.data()['createdAt']);
      if(item.data()['classId']==fromClass&&inPeriod(created,started,end))work.add(item);
    }
    // Firestore has a 500-write transaction limit and a 1 MiB document limit.
    // Refuse oversized enrollments before modifying any class placement.
    if(work.length>220||work.length*2+syllabusPlans.length+10>490||paths.values.expand((v)=>v).fold<int>(0,(n,v)=>n+v.length*4+40)>600000)throw StateError('This enrollment is too large for one safe promotion. Contact the administrator.');
    final fromRef=db.collection('classes').doc(fromClass),toRef=db.collection('classes').doc(toClass);
    await db.runTransaction((tx)async{
      final existing=await tx.get(historyRef);
      if(existing.exists)return;
      final current=(await tx.get(student)).data();
      final from=(await tx.get(fromRef)).data(),to=(await tx.get(toRef)).data();
      if(current==null||current['classId']!=fromClass||current['active']==false||current['status']=='draft'||current['updatedAt']!=initial['updatedAt'])throw StateError('Student changed during review. Reload and retry.');
      if(from==null||to==null||to['active']!=true)throw StateError('Destination class is no longer active.');
      final currentSyllabuses=<SyllabusRecord>[];
      for(final plan in syllabusPlans){
        final snapshot=await tx.get(plan.reference);
        if(snapshot.data()?['published']==true)currentSyllabuses.add(snapshot);
      }
      final details=map(current['details']);
      final academic={...map(details['academic']),'classId':toClass,'academicYear':academicYear,'term':term};
      final next={...current,'classId':toClass,'details':{...details,'academic':academic}};
      tx.set(historyRef,{
        'studentId':studentId,'admissionNo':current['admissionNo']??studentId,
        'fullName':current['fullName']??'','guardianName':current['guardianName']??'','rollNo':current['rollNo']??'',
        'fromClassId':fromClass,'fromClassName':label(from,fromClass),
        'toClassId':toClass,'toClassName':label(to,toClass),
        'previousAcademic':oldAcademic,'academicYear':academicYear,'term':term,
        'startedAt':current['enrollmentStartedAt'],'closedAt':FieldValue.serverTimestamp(),
        'promotedBy':auth.currentUser!.uid,'records':paths,
        'classworkCount':work.length,'legacyStartUnknown':started.isEmpty,
        'syllabusCount':currentSyllabuses.length,'syllabusYearId':yearDocs.length==1?yearDocs.single.id:'',
        'syllabusMatch':yearDocs.length==1?'matched':yearDocs.isEmpty?'not recorded / no matching year':'ambiguous year',
      });
      tx.update(student,{'classId':toClass,'details':next['details'],
        'enrollmentStartedAt':FieldValue.serverTimestamp(),'lastEnrollmentHistoryId':historyRef.id,'updatedAt':FieldValue.serverTimestamp()});
      for(final klass in [fromClass,toClass]){
        tx.set(db.collection('class_rosters').doc(klass).collection('students').doc(studentId),
          {'studentId':studentId,'classId':klass,'fullName':current['fullName']??'','guardianName':current['guardianName']??'','rollNo':current['rollNo']??'',
            'active':klass==toClass,'updatedAt':FieldValue.serverTimestamp()},SetOptions(merge:true));
      }
      writeParentChildViews((ref,value)=>tx.set(ref,value,ref.parent.id=='parent_children'?SetOptions(merge:true):null),
        db,studentId,next,history:[fromClass],className:label(to,toClass));
      tx.set(db.collection('inventory_student_directory').doc(studentId),{
        'studentId':studentId,'fullName':current['fullName']??'','guardianName':current['guardianName']??'','rollNo':current['rollNo']??'',
        'classId':toClass,'active':true,'updatedAt':FieldValue.serverTimestamp(),
      });
      for(final plan in currentSyllabuses){
        final d=plan.data()!;
        tx.set(db.collection('parent_syllabus_history').doc(studentId).collection('items').doc(historyRef.id+'_'+plan.id),{
          'historyId':historyRef.id,'classId':fromClass,'className':label(from,fromClass),
          'yearId':yearDocs.single.id,'yearTitle':yearDocs.single.data()['title'],
          'subject':d['subject'],'subjectId':plan.id,'book':d['book']??'','topics':d['topics'],
          'capturedAt':FieldValue.serverTimestamp(),
        });
      }
      for(final item in work){
        final safe=parentPick(item.data(),['title','subject','instructions','syllabusCoverage','dueDate','kind','classId','active']);
        final created=day(item.data()['createdAt']);
        final verified=created.isNotEmpty&&(started.isEmpty?verifiedDays.contains(created):inPeriod(created,started,end));
        tx.set(historyRef.collection('enrollment_work').doc(item.id),{...safe,'membershipVerified':verified,'createdDate':created});
        if(verified)tx.set(db.collection('parent_classwork_history').doc(studentId).collection('items').doc(item.id),safe);
      }
    });
  }
  Future<List<QueryDocumentSnapshot<Map<String,dynamic>>>> loadClasswork(String id){_owner();if(tenant!=null)throw StateError('Tenant promotion writes are not enabled.');return _all(db.collection('classwork').where('classId',isEqualTo:id));}
  Future<List<Map<String,dynamic>>> records(Map<String,dynamic> enrollment,String type)async{
    if(tenant!=null)_owner();
    if(type=='syllabus'){
      final docs=await _all(_collection('parent_syllabus_history').doc(enrollment['studentId'] as String).collection('items').where('historyId',isEqualTo:enrollment['id']));
      return docs.map((d)=>{'id':d.id,...d.data()}).toList();
    }
    if(type=='classwork'){
      final docs=await _all(_collection('student_enrollment_history').doc(enrollment['id'] as String).collection('enrollment_work'));
      return docs.map((d)=>{'id':d.id,...d.data()}).toList();
    }
    final raw=map(enrollment['records'])[type];
    final paths=(raw is List?raw:const []).whereType<String>().toList();
    final result=<Map<String,dynamic>>[];
    for(var i=0;i<paths.length;i+=12){
      final chunk=await Future.wait(paths.skip(i).take(12).map((path)async{
        if(tenant!=null)throw StateError('Linked attendance, examination and finance records require their tenant modules. Original records remain unchanged.');
        final doc=await db.doc(path).get(server);
        final data=doc.data();
        if(data==null)return <String,dynamic>{'id':doc.id,'unavailable':true};
        if(type=='exams'){
          final paper=(await doc.reference.parent.parent!.get(server)).data();
          return <String,dynamic>{'id':doc.id,...?paper,...data};
        }
        return <String,dynamic>{'id':doc.id,...data};
      }));
      result.addAll(chunk);
    }
    return result;
  }
}
