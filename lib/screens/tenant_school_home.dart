import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import 'owner_analytics.dart';
import 'owner_dashboard.dart';
import 'inventory_page.dart';
import 'inventory_sections_page.dart';
import '../data/tenant_inventory_client.dart';
import '../data/school_repository.dart';
import 'finance_page.dart';
import 'role_portal_pages.dart';
import '../data/tenant_finance_member.dart';
import 'classes_page.dart';
import 'staff_page.dart';
import 'users_page.dart';
import 'students_page.dart';
import 'student_documents_page.dart';
import 'authorization_settings_page.dart';
import 'tenant_branding_page.dart';
import 'attendance_page.dart';
import 'teacher_attendance_page.dart';
import 'teacher_offline_fallback.dart';
import '../data/tenant_teacher_attendance.dart';
import 'staff_attendance_page.dart';
import 'teacher_leave_page.dart';
import 'syllabus_page.dart';
import 'examinations_page.dart';
import 'tenant_parent_homework_page.dart';
import 'teacher_dashboard.dart';
import 'teacher_examinations_page.dart';
import 'tenant_parent_results_page.dart';
import '../data/tenant_exam_member.dart';
import 'grade_policy_page.dart';
import '../data/tenant_teacher_classwork.dart';
import '../data/staff_repository.dart';
import '../data/school_user_service.dart';
import '../data/analytics_period.dart';

class TenantSchoolHome extends StatefulWidget {
  const TenantSchoolHome({super.key, required this.user, this.schoolId, this.role = 'owner'});
  final User user;
  final String? schoolId;
  final String role;
  @override
  State<TenantSchoolHome> createState() => _TenantSchoolHomeState();
}

class _TenantSchoolHomeState extends State<TenantSchoolHome> {
  late final school = FirebaseFirestore.instance.collection('schools').doc(widget.schoolId ?? widget.user.uid);
  late final stream = school.snapshots(includeMetadataChanges: true);
  final _teacherNavigator=GlobalKey<NavigatorState>();
  @override
  Widget build(BuildContext context) => widget.role=='teacher'&&widget.schoolId!=null&&const bool.fromEnvironment('TENANT_TEACHER_DASHBOARD_UI')? _TeacherSchoolGate(user:widget.user,schoolId:school.id,schoolStream:stream):Scaffold(
    appBar: AppBar(title: const Text('My school'), actions: [
      IconButton(onPressed: () => FirebaseAuth.instance.signOut(), icon: const Icon(Icons.logout)),
    ]),
    body: StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        final doc = snap.data;
        if (snap.hasError) return const Center(child: Text('School access unavailable. Contact support.'));
        if (doc == null || doc.metadata.isFromCache || doc.metadata.hasPendingWrites) {
          return widget.role=='teacher'&&widget.schoolId!=null?TeacherOfflineFallback(key:ValueKey('offline-school-${widget.user.uid}:${school.id}'),user:widget.user,schoolId:school.id,waiting:const Center(child:Text('Waiting for server verification'))):const Center(child: Text('Waiting for server verification'));
        }
        final data = doc.data();
        if (data == null || (widget.schoolId == null && data['applicantUid'] != widget.user.uid)) {
          return const Center(child: Text('No linked school. Contact support.'));
        }
        final active = data['status'] == 'active';
        if(active && widget.role=='owner' && widget.schoolId!=null && const bool.fromEnvironment('TENANT_DIRECTORY_UI')) {
          return _OwnerDirectoryPilot(key:ValueKey('${widget.user.uid}:${school.id}'),schoolId:school.id,schoolName:(data['name']??'My school').toString());
        }
        if(active&&widget.schoolId!=null&&const bool.fromEnvironment('TENANT_INVENTORY_UI')&&['canteen_seller','inventory_manager'].contains(widget.role)) {
          return _InventoryMemberGate(key:ValueKey('${widget.user.uid}:${school.id}:${widget.role}'),schoolId:school.id,user:widget.user,role:widget.role);
        }
        final teacherAttendance=active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.attendanceEnabled&&TenantTeacherAttendance.enabled;
        if(!teacherAttendance&&active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.staffAttendanceEnabled&&SchoolTenantScope.teacherLeaveEnabled&&!(SchoolTenantScope.classworkEnabled&&SchoolTenantScope.classworkMemberEnabled)&&!(SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled)&&!(SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled&&SchoolTenantScope.salaryEnabled)){
          return TeacherLeavePage(key:ValueKey('${widget.user.uid}:${school.id}'),tenantSchoolId:school.id,accountUid:widget.user.uid,embedded:true);
        }
        Widget menu(BuildContext context)=>ListView(padding: const EdgeInsets.all(24), children: [
          Text((data['name'] ?? '').toString(), style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          Text('Status: ${data['status']}'),
          Text('Account role: ${widget.role}'),
          const SizedBox(height: 12),
          Text(active ? 'Your school is activated. Operational modules are being migrated to the isolated school database.' : 'Operational access is unavailable until your school is active. Contact platform support.'),
          const SizedBox(height: 16),
          if(teacherAttendance)ListTile(leading:const Icon(Icons.fact_check_outlined),title:const Text('My class attendance'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherAttendancePage(staffId:'',member:TenantTeacherAttendance(schoolId:school.id,accountUid:widget.user.uid))))),
          if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.staffAttendanceEnabled&&SchoolTenantScope.teacherLeaveEnabled)ListTile(leading:const Icon(Icons.calendar_today),title:const Text('Leave requests'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherLeavePage(tenantSchoolId:school.id,accountUid:widget.user.uid)))),
          if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.classworkEnabled&&SchoolTenantScope.classworkMemberEnabled)for(final item in const [('assignment','Assignments'),('homework','Homework'),('activity','Other activities')])ListTile(leading:const Icon(Icons.assignment_outlined),title:Text(item.$2),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherClassworkPage(staffId:'',kind:item.$1,member:TenantTeacherClasswork(schoolId:school.id,accountUid:widget.user.uid))))),
          if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled)for(final test in [false,true])ListTile(leading:const Icon(Icons.fact_check_outlined),title:Text(test?'Class tests':'Examinations & marks'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherExaminationsPage(staffId:'',testsOnly:test,member:TenantExamMember(schoolId:school.id,accountUid:widget.user.uid,role:'teacher'))))),
          if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled&&SchoolTenantScope.dmcEnabled)ListTile(leading:const Icon(Icons.rule_outlined),title:const Text('Grade Policy'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherGradePolicyPage(staffId:'',member:TenantExamMember(schoolId:school.id,accountUid:widget.user.uid,role:'teacher'))))),
          if(active&&widget.role=='parent'&&widget.schoolId!=null&&SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled)ListTile(leading:const Icon(Icons.fact_check_outlined),title:const Text('Examination results'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantParentResultsPage(member:TenantExamMember(schoolId:school.id,accountUid:widget.user.uid,role:'parent'))))),
          if(active&&widget.role=='parent'&&widget.schoolId!=null&&SchoolTenantScope.classworkEnabled&&SchoolTenantScope.classworkMemberEnabled)ListTile(leading:const Icon(Icons.assignment_outlined),title:const Text('Homework & assignments'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantParentHomeworkPage(schoolId:school.id,accountUid:widget.user.uid)))),
          if(active&&widget.schoolId!=null&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled&&widget.role=='parent')ListTile(leading:const Icon(Icons.receipt_long_outlined),title:const Text('Fees and dues'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantParentFeesPage(member:TenantFinanceMember(schoolId:school.id,accountUid:widget.user.uid,role:'parent'))))),
          if(active&&widget.schoolId!=null&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled&&SchoolTenantScope.salaryEnabled&&widget.role=='teacher')ListTile(leading:const Icon(Icons.payments_outlined),title:const Text('My salary'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherPersonalPage(section:'salary',financeMember:TenantFinanceMember(schoolId:school.id,accountUid:widget.user.uid,role:'teacher'))))),
          for (final name in ['Classes','Students','Staff',if(!teacherAttendance)'Attendance',if(!(active&&widget.schoolId!=null&&widget.role=='parent'&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled))'Fees','Examinations','Documents'])
            ListTile(leading: const Icon(Icons.lock_outline),title: Text(name),subtitle: const Text('Tenant migration pending')),
        ]);
        if(teacherAttendance)return NavigatorPopHandler<void>(onPopWithResult:(_)=>_teacherNavigator.currentState?.maybePop(),child:Navigator(key:_teacherNavigator,onGenerateRoute:(_)=>MaterialPageRoute<void>(builder:menu)));
        return menu(context);
      },
    ),
  );
}

// Only mount the original teacher shell while school and profile are
// server verified. A changed permission set replaces its nested navigator.
class _TeacherSchoolGate extends StatefulWidget {
  const _TeacherSchoolGate({required this.user,required this.schoolId,required this.schoolStream});
  final User user;
  final String schoolId;
  final Stream<DocumentSnapshot<Map<String,dynamic>>> schoolStream;
  @override State<_TeacherSchoolGate> createState()=>_TeacherSchoolGateState();
}
class _TeacherSchoolGateState extends State<_TeacherSchoolGate>{
  late final _profile=FirebaseFirestore.instance.collection('schools').doc(widget.schoolId).collection('users').doc(widget.user.uid).snapshots(includeMetadataChanges:true);
  Widget _status(String message)=>Scaffold(appBar:AppBar(title:const Text('My school'),actions:[IconButton(onPressed:()=>FirebaseAuth.instance.signOut(),icon:const Icon(Icons.logout))]),body:Center(child:Padding(padding:const EdgeInsets.all(24),child:Text(message,textAlign:TextAlign.center))));
  Widget _waiting()=>TeacherOfflineFallback(key:ValueKey('offline-teacher-dashboard-${widget.user.uid}:${widget.schoolId}'),user:widget.user,schoolId:widget.schoolId,waiting:_status('Waiting for server verification'));
  @override Widget build(BuildContext context)=>StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
    stream:widget.schoolStream,builder:(context,snapshot){
      final school=snapshot.data;
      if(snapshot.hasError)return _status('School access unavailable.');
      if(school==null||school.metadata.isFromCache||school.metadata.hasPendingWrites)return _waiting();
      if(school.data()?['status']!='active')return _status('School is not active. Contact platform support.');
      return StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(stream:_profile,builder:(context,snapshot){
        final doc=snapshot.data;
        if(snapshot.hasError)return _status('Teacher access unavailable.');
        if(doc==null||doc.metadata.isFromCache||doc.metadata.hasPendingWrites)return _waiting();
        final p=doc.data(),current=FirebaseAuth.instance.currentUser;
        final staff=p?['staffId'],email=p?['email'];
        if(p==null||p['role']!='teacher'||p['active']!=true||p['removed']==true||
           staff is! String||!RegExp(r'^EMP-\d{4}-\d{4}
class _OwnerDirectoryPilot extends StatefulWidget {
  const _OwnerDirectoryPilot({super.key,required this.schoolId,required this.schoolName});
  final String schoolId,schoolName;
  @override
  State<_OwnerDirectoryPilot> createState()=>_OwnerDirectoryPilotState();
}
class _OwnerDirectoryPilotState extends State<_OwnerDirectoryPilot> {
  late Future<SchoolTenantScope> scope=SchoolTenantScope.verifyOwner(schoolId:widget.schoolId);
  TenantInventoryClient? _inventory;
  @override
  Widget build(BuildContext context)=>FutureBuilder<SchoolTenantScope>(future:scope,builder:(context,snapshot){
    if(snapshot.hasError)return Center(child:TextButton(onPressed:()=>setState(()=>scope=SchoolTenantScope.verifyOwner(schoolId:widget.schoolId)),child:const Text('Verify school access again')));
    final tenant=snapshot.data;
    if(tenant==null)return const Center(child:CircularProgressIndicator());
    final inventory=const bool.fromEnvironment('TENANT_INVENTORY_UI')?(_inventory??=TenantInventoryClient(schoolId:tenant.schoolId,accountUid:tenant.uid)):null;
    final modules=<int>{0,1,5,8,11,
      if(inventory!=null)...[9,10],
      if(SchoolTenantScope.attendanceEnabled)2,
      if(SchoolTenantScope.financeEnabled)3,
      if(SchoolTenantScope.examsEnabled||SchoolTenantScope.classworkEnabled)4,
      if(SchoolTenantScope.academicEnabled)13,
    };
    return OwnerDashboard(
      key:ValueKey('${tenant.uid}:${tenant.schoolId}'),
      displayName:widget.schoolName,
      tenantSchoolName:widget.schoolName,
      tenantModuleIndices:modules,
      summaryLoader:SchoolRepository(tenant:tenant).loadSummary,
      financePreview:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(SchoolTenantScope.performanceEnabled&&(SchoolTenantScope.examsEnabled||SchoolTenantScope.attendanceEnabled)||SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeReportsEnabled)
          OwnerAnalytics(slideshow:false,tenant:tenant),
        ListTile(leading:const Icon(Icons.branding_watermark_outlined),title:const Text('School branding'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantBrandingPage(tenant:tenant)))),
        ListTile(leading:const Icon(Icons.draw_outlined),title:const Text('Authorized signatures & seals'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>AuthorizationSettingsPage(tenant:tenant)))),
        if(SchoolTenantScope.staffAttendanceEnabled)ListTile(leading:const Icon(Icons.badge_outlined),title:const Text('Staff attendance'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StaffAttendancePage(tenant:tenant)))),
      ]),
      tenantModuleBuilder:(index,tab,filter,action,financeAction){
        if(!modules.contains(index))return const Center(child:Text('Module unavailable'));
        return switch(index){
          0=>StudentsPage(role:'owner',tenant:tenant,openAdmission:action,openPromotion:filter=='promotion'||filter=='yearClosing',openYearClosing:filter=='yearClosing',initialStatus:filter.startsWith('status:')?filter.substring(7):'current'),
          1=>ClassesPage(tenant:tenant,openCreate:action),
          2=>AttendancePage(role:'owner',tenant:tenant,initialTab:tab),
          3=>FinancePage(role:'owner',tenant:tenant,initialTab:tab,initialAction:financeAction),
          4=>ExaminationsPage(role:'owner',tenant:tenant,initialFilter:!SchoolTenantScope.examsEnabled?'assignment':filter,openCreate:action),
          5=>StaffPage(tenant:tenant,initialTab:tab,openAddStaff:action),
          8=>UsersPage(role:'owner',tenant:tenant,openCreate:action),
          9||10=>InventoryPage(role:'owner',department:index==9?'canteen':'stationery',initialTab:tab,openAddProduct:action,tenant:inventory!),
          11=>StudentDocumentsPage(role:'owner',tenant:tenant,initialTab:tab,initialGenerator:filter),
          13=>SyllabusPage(role:'owner',tenant:tenant),
          _=>const Center(child:Text('Module unavailable')),
        };
      },
    );
  });
}

// Revoking the account permission removes the nested shop navigation stack.
// Every inventory API operation separately verifies the same server-side grant.
class _InventoryMemberGate extends StatefulWidget {
  const _InventoryMemberGate({super.key,required this.schoolId,required this.user,required this.role});
  final String schoolId,role;
  final User user;
  @override
  State<_InventoryMemberGate> createState()=>_InventoryMemberGateState();
}
class _InventoryMemberGateState extends State<_InventoryMemberGate> {
  late final _profile=FirebaseFirestore.instance.collection('schools').doc(widget.schoolId).collection('users').doc(widget.user.uid).snapshots(includeMetadataChanges:true);
  late final _client=TenantInventoryClient(schoolId:widget.schoolId,accountUid:widget.user.uid,role:widget.role);
  final _navigator=GlobalKey<NavigatorState>();
  @override
  Widget build(BuildContext context)=>StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
    stream:_profile,builder:(context,snapshot){
      final doc=snapshot.data;
      if(snapshot.hasError)return const Center(child:Text('Inventory access unavailable. Contact your school owner.'));
      if(doc==null||doc.metadata.isFromCache||doc.metadata.hasPendingWrites)return const Center(child:Text('Verifying inventory access…'));
      final data=doc.data();
      final permissions=data?['permissions'];
      if(data==null||data['role']!=widget.role||data['active']!=true||data['removed']==true||permissions is! Map||permissions['inventory_access']!=true||
          FirebaseAuth.instance.currentUser?.uid!=widget.user.uid||FirebaseAuth.instance.currentUser?.emailVerified!=true||
          (data['email'] as String?)?.toLowerCase()!=widget.user.email?.toLowerCase()){
        return const Center(child:Text('Inventory access is not granted. Contact your school owner.'));
      }
      return NavigatorPopHandler<void>(
        onPopWithResult:(_)=>_navigator.currentState?.maybePop(),
        child:Navigator(key:_navigator,onGenerateRoute:(_)=>MaterialPageRoute<void>(builder:(_)=>InventorySectionsPage(role:widget.role,tenant:_client))),
      );
    });
}
).hasMatch(staff)||
           current==null||current.uid!=widget.user.uid||!current.emailVerified||current.email==null||
           email is! String||email.trim().toLowerCase()!=current.email!.trim().toLowerCase()){
          return _status('Teacher access is not granted. Contact your school owner.');
        }
        final permissions=accountPermissions(p['permissions']);
        final available=<String>{
          if(SchoolTenantScope.attendanceEnabled&&TenantTeacherAttendance.enabled)'attendance',
          if(SchoolTenantScope.staffAttendanceEnabled&&SchoolTenantScope.teacherLeaveEnabled)'leave',
          if(SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled)...['exams','tests',if(SchoolTenantScope.dmcEnabled)'policy'],
          if(SchoolTenantScope.classworkEnabled&&SchoolTenantScope.classworkMemberEnabled)...['assignment','homework','activity'],
          if(SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled&&SchoolTenantScope.salaryEnabled)'salary',
        };
        final modules=tenantTeacherModulesFor(permissions,available).map((m)=>m.id).toSet();
        final fingerprint=(modules.toList()..sort()).join(',');
        return _TenantTeacherDashboard(key:ValueKey('${widget.user.uid}:${widget.schoolId}:$staff:$fingerprint'),
          user:widget.user,schoolId:widget.schoolId,schoolName:(school.data()?['name']??'My school').toString(),
          staffId:staff,displayName:(p['displayName']??p['fullName']??current.displayName??email).toString(),
          permissions:permissions,modules:modules);
      });
    });
}

class _TenantTeacherDashboard extends StatefulWidget {
  const _TenantTeacherDashboard({super.key,required this.user,required this.schoolId,required this.schoolName,
    required this.staffId,required this.displayName,required this.permissions,required this.modules});
  final User user;
  final String schoolId,schoolName,staffId,displayName;
  final Map<String,bool> permissions;
  final Set<String> modules;
  @override State<_TenantTeacherDashboard> createState()=>_TenantTeacherDashboardState();
}
class _TenantTeacherDashboardState extends State<_TenantTeacherDashboard>{
  late final _exam=TenantExamMember(schoolId:widget.schoolId,accountUid:widget.user.uid,role:'teacher');
  late final _work=TenantTeacherClasswork(schoolId:widget.schoolId,accountUid:widget.user.uid);
  late final _finance=TenantFinanceMember(schoolId:widget.schoolId,accountUid:widget.user.uid,role:'teacher');
  late final _attendance=TenantTeacherAttendance(schoolId:widget.schoolId,accountUid:widget.user.uid);
  bool _has(String id)=>widget.modules.contains(id);
  Future<List<TeacherAssignment>> _loadAssignments()async{
    if(_has('exams')||_has('tests'))return _exam.assignments();
    if(['assignment','homework','activity'].any(_has))return _work.assignments();
    return [];
  }
  late final Stream<List<TeacherAssignment>> _assignments=Stream.multi((controller)async{
    try{controller.add(await _loadAssignments());}
    catch(error,stack){controller.addError(error,stack);}
    finally{controller.close();}
  });
  Future<Map<String,dynamic>> _overview(String section,AnalyticsPeriod period)async{
    if(section!='salary'||!_has('salary'))throw StateError('Overview unavailable.');
    final result=await _finance.salary();
    final raw=result['rows'];
    if(raw is! List)throw const FormatException('Invalid salary overview.');
    final rows=raw.map((r)=>Map<String,dynamic>.from(r as Map)).toList();
    return {...result,'rows':tenantSalaryRowsForPeriod(rows,period)};
  }
  Widget _module(String id){
    if(!_has(id))return const Center(child:Text('Module unavailable'));
    return switch(id){
      'attendance'=>TeacherAttendancePage(staffId:widget.staffId,member:_attendance),
      'leave'=>TeacherLeavePage(staffId:widget.staffId,tenantSchoolId:widget.schoolId,accountUid:widget.user.uid),
      'exams'||'tests'=>TeacherExaminationsPage(staffId:widget.staffId,testsOnly:id=='tests',member:_exam),
      'policy'=>TeacherGradePolicyPage(staffId:widget.staffId,member:_exam),
      'assignment'||'homework'||'activity'=>TeacherClassworkPage(staffId:widget.staffId,kind:id,member:_work),
      'salary'=>TeacherPersonalPage(section:'salary',financeMember:_finance),
      _=>const Center(child:Text('Module unavailable')),
    };
  }
  @override Widget build(BuildContext context)=>TeacherDashboard(
    displayName:widget.displayName,staffId:widget.staffId,permissions:widget.permissions,
    tenantSchoolName:widget.schoolName,tenantModuleIds:widget.modules,
    tenantExamMember:_has('exams')||_has('tests')?_exam:null,
    tenantClassworkMember:['assignment','homework','activity'].any(_has)?_work:null,
    assignmentStream:_assignments,analyticsLoader:_overview,moduleBuilder:_module,
  );
}

// The original dashboard is mounted only after server-verified owner access.
class _OwnerDirectoryPilot extends StatefulWidget {
  const _OwnerDirectoryPilot({super.key,required this.schoolId,required this.schoolName});
  final String schoolId,schoolName;
  @override
  State<_OwnerDirectoryPilot> createState()=>_OwnerDirectoryPilotState();
}
class _OwnerDirectoryPilotState extends State<_OwnerDirectoryPilot> {
  late Future<SchoolTenantScope> scope=SchoolTenantScope.verifyOwner(schoolId:widget.schoolId);
  TenantInventoryClient? _inventory;
  @override
  Widget build(BuildContext context)=>FutureBuilder<SchoolTenantScope>(future:scope,builder:(context,snapshot){
    if(snapshot.hasError)return Center(child:TextButton(onPressed:()=>setState(()=>scope=SchoolTenantScope.verifyOwner(schoolId:widget.schoolId)),child:const Text('Verify school access again')));
    final tenant=snapshot.data;
    if(tenant==null)return const Center(child:CircularProgressIndicator());
    final inventory=const bool.fromEnvironment('TENANT_INVENTORY_UI')?(_inventory??=TenantInventoryClient(schoolId:tenant.schoolId,accountUid:tenant.uid)):null;
    final modules=<int>{0,1,5,8,11,
      if(inventory!=null)...[9,10],
      if(SchoolTenantScope.attendanceEnabled)2,
      if(SchoolTenantScope.financeEnabled)3,
      if(SchoolTenantScope.examsEnabled||SchoolTenantScope.classworkEnabled)4,
      if(SchoolTenantScope.academicEnabled)13,
    };
    return OwnerDashboard(
      key:ValueKey('${tenant.uid}:${tenant.schoolId}'),
      displayName:widget.schoolName,
      tenantSchoolName:widget.schoolName,
      tenantModuleIndices:modules,
      summaryLoader:SchoolRepository(tenant:tenant).loadSummary,
      financePreview:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(SchoolTenantScope.performanceEnabled&&(SchoolTenantScope.examsEnabled||SchoolTenantScope.attendanceEnabled)||SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeReportsEnabled)
          OwnerAnalytics(slideshow:false,tenant:tenant),
        ListTile(leading:const Icon(Icons.branding_watermark_outlined),title:const Text('School branding'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantBrandingPage(tenant:tenant)))),
        ListTile(leading:const Icon(Icons.draw_outlined),title:const Text('Authorized signatures & seals'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>AuthorizationSettingsPage(tenant:tenant)))),
        if(SchoolTenantScope.staffAttendanceEnabled)ListTile(leading:const Icon(Icons.badge_outlined),title:const Text('Staff attendance'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StaffAttendancePage(tenant:tenant)))),
      ]),
      tenantModuleBuilder:(index,tab,filter,action,financeAction){
        if(!modules.contains(index))return const Center(child:Text('Module unavailable'));
        return switch(index){
          0=>StudentsPage(role:'owner',tenant:tenant,openAdmission:action,openPromotion:filter=='promotion'||filter=='yearClosing',openYearClosing:filter=='yearClosing',initialStatus:filter.startsWith('status:')?filter.substring(7):'current'),
          1=>ClassesPage(tenant:tenant,openCreate:action),
          2=>AttendancePage(role:'owner',tenant:tenant,initialTab:tab),
          3=>FinancePage(role:'owner',tenant:tenant,initialTab:tab,initialAction:financeAction),
          4=>ExaminationsPage(role:'owner',tenant:tenant,initialFilter:!SchoolTenantScope.examsEnabled?'assignment':filter,openCreate:action),
          5=>StaffPage(tenant:tenant,initialTab:tab,openAddStaff:action),
          8=>UsersPage(role:'owner',tenant:tenant,openCreate:action),
          9||10=>InventoryPage(role:'owner',department:index==9?'canteen':'stationery',initialTab:tab,openAddProduct:action,tenant:inventory!),
          11=>StudentDocumentsPage(role:'owner',tenant:tenant,initialTab:tab,initialGenerator:filter),
          13=>SyllabusPage(role:'owner',tenant:tenant),
          _=>const Center(child:Text('Module unavailable')),
        };
      },
    );
  });
}

// Revoking the account permission removes the nested shop navigation stack.
// Every inventory API operation separately verifies the same server-side grant.
class _InventoryMemberGate extends StatefulWidget {
  const _InventoryMemberGate({super.key,required this.schoolId,required this.user,required this.role});
  final String schoolId,role;
  final User user;
  @override
  State<_InventoryMemberGate> createState()=>_InventoryMemberGateState();
}
class _InventoryMemberGateState extends State<_InventoryMemberGate> {
  late final _profile=FirebaseFirestore.instance.collection('schools').doc(widget.schoolId).collection('users').doc(widget.user.uid).snapshots(includeMetadataChanges:true);
  late final _client=TenantInventoryClient(schoolId:widget.schoolId,accountUid:widget.user.uid,role:widget.role);
  final _navigator=GlobalKey<NavigatorState>();
  @override
  Widget build(BuildContext context)=>StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
    stream:_profile,builder:(context,snapshot){
      final doc=snapshot.data;
      if(snapshot.hasError)return const Center(child:Text('Inventory access unavailable. Contact your school owner.'));
      if(doc==null||doc.metadata.isFromCache||doc.metadata.hasPendingWrites)return const Center(child:Text('Verifying inventory access…'));
      final data=doc.data();
      final permissions=data?['permissions'];
      if(data==null||data['role']!=widget.role||data['active']!=true||data['removed']==true||permissions is! Map||permissions['inventory_access']!=true||
          FirebaseAuth.instance.currentUser?.uid!=widget.user.uid||FirebaseAuth.instance.currentUser?.emailVerified!=true||
          (data['email'] as String?)?.toLowerCase()!=widget.user.email?.toLowerCase()){
        return const Center(child:Text('Inventory access is not granted. Contact your school owner.'));
      }
      return NavigatorPopHandler<void>(
        onPopWithResult:(_)=>_navigator.currentState?.maybePop(),
        child:Navigator(key:_navigator,onGenerateRoute:(_)=>MaterialPageRoute<void>(builder:(_)=>InventorySectionsPage(role:widget.role,tenant:_client))),
      );
    });
}
