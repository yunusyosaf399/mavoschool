import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/school_tenant_scope.dart';
import 'owner_analytics.dart';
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
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My school'), actions: [
      IconButton(onPressed: () => FirebaseAuth.instance.signOut(), icon: const Icon(Icons.logout)),
    ]),
    body: StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        final doc = snap.data;
        if (snap.hasError) return const Center(child: Text('School access unavailable. Contact support.'));
        if (doc == null || doc.metadata.isFromCache || doc.metadata.hasPendingWrites) {
          return const Center(child: Text('Waiting for server verification'));
        }
        final data = doc.data();
        if (data == null || (widget.schoolId == null && data['applicantUid'] != widget.user.uid)) {
          return const Center(child: Text('No linked school. Contact support.'));
        }
        final active = data['status'] == 'active';
        if(active && widget.role=='owner' && widget.schoolId!=null && const bool.fromEnvironment('TENANT_DIRECTORY_UI')) {
          return _OwnerDirectoryPilot(key:ValueKey('${widget.user.uid}:${school.id}'),schoolId:school.id,schoolName:(data['name']??'My school').toString());
        }
        if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.staffAttendanceEnabled&&SchoolTenantScope.teacherLeaveEnabled&&!(SchoolTenantScope.classworkEnabled&&SchoolTenantScope.classworkMemberEnabled)&&!(SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled)&&!(SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled&&SchoolTenantScope.salaryEnabled)){
          return TeacherLeavePage(key:ValueKey('${widget.user.uid}:${school.id}'),tenantSchoolId:school.id,accountUid:widget.user.uid,embedded:true);
        }
        return ListView(padding: const EdgeInsets.all(24), children: [
          Text((data['name'] ?? '').toString(), style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          Text('Status: ${data['status']}'),
          Text('Account role: ${widget.role}'),
          const SizedBox(height: 12),
          Text(active ? 'Your school is activated. Operational modules are being migrated to the isolated school database.' : 'Operational access is unavailable until your school is active. Contact platform support.'),
          const SizedBox(height: 16),
          if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.staffAttendanceEnabled&&SchoolTenantScope.teacherLeaveEnabled)ListTile(leading:const Icon(Icons.calendar_today),title:const Text('Leave requests'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherLeavePage(tenantSchoolId:school.id,accountUid:widget.user.uid)))),
          if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.classworkEnabled&&SchoolTenantScope.classworkMemberEnabled)for(final item in const [('assignment','Assignments'),('homework','Homework'),('activity','Other activities')])ListTile(leading:const Icon(Icons.assignment_outlined),title:Text(item.$2),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherClassworkPage(staffId:'',kind:item.$1,member:TenantTeacherClasswork(schoolId:school.id,accountUid:widget.user.uid))))),
          if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled)for(final test in [false,true])ListTile(leading:const Icon(Icons.fact_check_outlined),title:Text(test?'Class tests':'Examinations & marks'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherExaminationsPage(staffId:'',testsOnly:test,member:TenantExamMember(schoolId:school.id,accountUid:widget.user.uid,role:'teacher'))))),
          if(active&&widget.role=='teacher'&&widget.schoolId!=null&&SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled&&SchoolTenantScope.dmcEnabled)ListTile(leading:const Icon(Icons.rule_outlined),title:const Text('Grade Policy'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherGradePolicyPage(staffId:'',member:TenantExamMember(schoolId:school.id,accountUid:widget.user.uid,role:'teacher'))))),
          if(active&&widget.role=='parent'&&widget.schoolId!=null&&SchoolTenantScope.examsEnabled&&SchoolTenantScope.examMemberEnabled)ListTile(leading:const Icon(Icons.fact_check_outlined),title:const Text('Examination results'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantParentResultsPage(member:TenantExamMember(schoolId:school.id,accountUid:widget.user.uid,role:'parent'))))),
          if(active&&widget.role=='parent'&&widget.schoolId!=null&&SchoolTenantScope.classworkEnabled&&SchoolTenantScope.classworkMemberEnabled)ListTile(leading:const Icon(Icons.assignment_outlined),title:const Text('Homework & assignments'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantParentHomeworkPage(schoolId:school.id,accountUid:widget.user.uid)))),
          if(active&&widget.schoolId!=null&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled&&widget.role=='parent')ListTile(leading:const Icon(Icons.receipt_long_outlined),title:const Text('Fees and dues'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantParentFeesPage(member:TenantFinanceMember(schoolId:school.id,accountUid:widget.user.uid,role:'parent'))))),
          if(active&&widget.schoolId!=null&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled&&SchoolTenantScope.salaryEnabled&&widget.role=='teacher')ListTile(leading:const Icon(Icons.payments_outlined),title:const Text('My salary'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TeacherPersonalPage(section:'salary',financeMember:TenantFinanceMember(schoolId:school.id,accountUid:widget.user.uid,role:'teacher'))))),
          for (final name in ['Classes','Students','Staff','Attendance',if(!(active&&widget.schoolId!=null&&widget.role=='parent'&&SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeMemberEnabled))'Fees','Examinations','Documents'])
            ListTile(leading: const Icon(Icons.lock_outline),title: Text(name),subtitle: const Text('Tenant migration pending')),
        ]);
      },
    ),
  );
}

/* Limited opt-in entry to audited original screens. The old full dashboard
 * still contains unscoped modules and is not mounted here. Destroying this
 * subtree when the membership/status gate changes also removes its routes. */
class _OwnerDirectoryPilot extends StatefulWidget {
  const _OwnerDirectoryPilot({super.key,required this.schoolId,required this.schoolName});
  final String schoolId,schoolName;
  @override
  State<_OwnerDirectoryPilot> createState()=>_OwnerDirectoryPilotState();
}
class _OwnerDirectoryPilotState extends State<_OwnerDirectoryPilot> {
  late Future<SchoolTenantScope> scope=SchoolTenantScope.verifyOwner(schoolId:widget.schoolId);
  final navigator=GlobalKey<NavigatorState>();
  @override
  Widget build(BuildContext context)=>FutureBuilder<SchoolTenantScope>(future:scope,builder:(context,snapshot){
    if(snapshot.hasError)return Center(child:TextButton(onPressed:()=>setState(()=>scope=SchoolTenantScope.verifyOwner(schoolId:widget.schoolId)),child:const Text('Verify school access again')));
    final tenant=snapshot.data;
    if(tenant==null)return const Center(child:CircularProgressIndicator());
    return NavigatorPopHandler<void>(
      onPopWithResult:(_){navigator.currentState?.maybePop();},
      child:Navigator(key:navigator,onGenerateRoute:(_)=>MaterialPageRoute<void>(builder:(context)=>ListView(padding:const EdgeInsets.all(24),children:[
        Text(widget.schoolName,style:Theme.of(context).textTheme.headlineSmall),
        const Text('Directory preview • Original school screens'),
        ListTile(leading:const Icon(Icons.class_outlined),title:const Text('Classes & subjects'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>ClassesPage(tenant:tenant)))),
        ListTile(leading:const Icon(Icons.people_outline),title:const Text('Staff'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StaffPage(tenant:tenant)))),
        ListTile(leading:const Icon(Icons.manage_accounts_outlined),title:const Text('Users & accounts'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>UsersPage(role:'owner',tenant:tenant)))),
        ListTile(leading:const Icon(Icons.groups_outlined),title:const Text('Students'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StudentsPage(role:'owner',tenant:tenant)))),
        ListTile(leading:const Icon(Icons.folder_outlined),title:const Text('Documents'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StudentDocumentsPage(role:'owner',tenant:tenant)))),
        ListTile(leading:const Icon(Icons.branding_watermark_outlined),title:const Text('School branding'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>TenantBrandingPage(tenant:tenant)))),
        ListTile(leading:const Icon(Icons.draw_outlined),title:const Text('Authorized signatures & seals'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>AuthorizationSettingsPage(tenant:tenant)))),
        if(SchoolTenantScope.attendanceEnabled)ListTile(leading:const Icon(Icons.fact_check_outlined),title:const Text('Attendance'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>AttendancePage(role:'owner',tenant:tenant)))),
        if(SchoolTenantScope.staffAttendanceEnabled)ListTile(leading:const Icon(Icons.badge_outlined),title:const Text('Staff attendance'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StaffAttendancePage(tenant:tenant)))),
        if(SchoolTenantScope.academicEnabled)ListTile(leading:const Icon(Icons.menu_book_outlined),title:const Text('Syllabus & academic planning'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>SyllabusPage(role:'owner',tenant:tenant)))),
        if(SchoolTenantScope.classworkEnabled)ListTile(leading:const Icon(Icons.assignment_outlined),title:const Text('Classwork & homework'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>ExaminationsPage(role:'owner',initialFilter:'assignment',tenant:tenant)))),
        if(SchoolTenantScope.performanceEnabled&&(SchoolTenantScope.examsEnabled||SchoolTenantScope.attendanceEnabled)||SchoolTenantScope.financeEnabled&&SchoolTenantScope.financeReportsEnabled)ListTile(leading:const Icon(Icons.analytics_outlined),title:const Text('School analytics'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>Scaffold(appBar:AppBar(title:const Text('School analytics')),body:SingleChildScrollView(padding:const EdgeInsets.all(12),child:OwnerAnalytics(slideshow:false,tenant:tenant)))))),
        if(SchoolTenantScope.examsEnabled)ListTile(leading:const Icon(Icons.event_note_outlined),title:const Text('Examinations'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>ExaminationsPage(role:'owner',tenant:tenant)))),
        if(SchoolTenantScope.financeEnabled)ListTile(leading:const Icon(Icons.payments_outlined),title:const Text('Fees & Finance'),onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>FinancePage(role:'owner',tenant:tenant)))),
        for(final name in [if(!SchoolTenantScope.classworkEnabled)'Classwork & homework',if(!SchoolTenantScope.academicEnabled)'Academic planning',if(!SchoolTenantScope.attendanceEnabled)'Attendance',if(!SchoolTenantScope.staffAttendanceEnabled)'Staff attendance',if(!SchoolTenantScope.financeEnabled)'Fees',if(!SchoolTenantScope.examsEnabled)'Examinations'])ListTile(leading:const Icon(Icons.lock_outline),title:Text(name),subtitle:const Text('Tenant integration pending')),
      ]))));
  });
}
