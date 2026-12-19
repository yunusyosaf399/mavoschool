import 'grade_policy_page.dart';
import 'student_avatar.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../data/school_search_directory.dart';
import '../data/school_repository.dart';
import '../data/staff_repository.dart';
import '../data/school_user_service.dart';
import '../data/search_report_repository.dart';
import '../data/school_errors.dart';
import 'search_report_page.dart';
import 'student_profile_page.dart';
import 'student_documents_page.dart';
import 'student_enrollment_history_page.dart';
import 'user_access_page.dart';
import 'syllabus_analytics.dart';

class RecordSearchAction {
  const RecordSearchAction(this.id,this.title,this.keywords,this.icon,this.page);
  final String id,title,keywords;
  final IconData icon;
  final Widget Function() page;
}
class SchoolRecordSearch {
  SchoolRecordSearch(this.role,this.permissions,this.directory);
  final String role;
  final Map<String,bool> permissions;
  final SchoolSearchDirectory directory;
  bool get owner=>role=='owner';
  bool get operator=>owner||role=='it_admin';
  bool get exams=>operator||schoolPermission(permissions,'principal_exams');
  bool get syllabus=>operator||schoolPermission(permissions,'principal_syllabus');
  String get moduleRole=>operator?'owner':role;
  Widget _report(String title,SearchReportLoader load,{bool yearly=false})=>SearchReportPage(title:title,load:load,yearly:yearly);
  List<RecordSearchAction> studentActions(StudentRecord s)=>[
    RecordSearchAction('profile','Profile','personal details guardian admission contact',Icons.person_outline,()=>StudentProfilePage(studentId:s.id,role:moduleRole,classes:directory.classes)),
    RecordSearchAction('fees','Fee details & analytics','tuition transport dues paid outstanding monthly yearly report',Icons.account_balance_wallet_outlined,()=>_report(s.fullName+' · Fees',(p)=>SearchReportRepository().bills(p,studentId:s.id,name:s.fullName),yearly:true)),
    RecordSearchAction('invoice','Print fee invoice','invoice receipt print pdf',Icons.receipt_long_outlined,()=>StudentDocumentsPage(role:moduleRole,studentId:s.id,initialAction:'invoice')),
    RecordSearchAction('documents','Documents & verification','files photo verification documents',Icons.folder_outlined,()=>StudentDocumentsPage(role:moduleRole,studentId:s.id)),
    RecordSearchAction('certificate','Print enrollment verification','certificate verification print pdf',Icons.verified_outlined,()=>StudentDocumentsPage(role:moduleRole,studentId:s.id,initialAction:'certificate')),
    RecordSearchAction('id','Print ID card','identity badge print pdf',Icons.badge_outlined,()=>StudentDocumentsPage(role:moduleRole,studentId:s.id,initialAction:'id')),
    RecordSearchAction('attendance','Attendance report','present absent leave monthly yearly progress report',Icons.fact_check_outlined,()=>_report(s.fullName+' · Attendance',(p)=>SearchReportRepository().attendance(p,s.id,s.fullName,owner:operator))),
    if(exams)RecordSearchAction('official-dmc','DMC / result card','official detailed marks certificate grade policy serial print',Icons.school_outlined,()=>Scaffold(appBar:AppBar(title:const Text('DMC / result card')),body:DmcPanel(role:moduleRole,studentId:s.id))),
    if(exams)RecordSearchAction('result','Released marks report','marks results examination test performance monthly yearly report print',Icons.school_outlined,()=>_report(s.fullName+' · Results',(p)=>SearchReportRepository().studentResults(p,s.id,s.fullName,owner:operator),yearly:true)),
    if(operator)RecordSearchAction('history','Enrollment history','promotion previous classes yearly history',Icons.history,()=>StudentEnrollmentHistoryPage(studentId:s.id,name:s.fullName)),
  ];
  List<RecordSearchAction> staffActions(StaffMember s)=>[
    RecordSearchAction('profile','Staff profile','teacher employee personal contact qualifications contract',Icons.person_outline,()=>StaffSearchDetailsPage(staffId:s.id,section:'profile')),
    RecordSearchAction('classes','Classes & subjects','teacher assignment class workload teaching report',Icons.class_outlined,()=>StaffSearchDetailsPage(staffId:s.id,section:'classes')),
    RecordSearchAction('salary','Salary details & report','payroll paid unpaid salary monthly yearly report',Icons.payments_outlined,()=>_report(s.fullName+' · Salary',(p)=>SearchReportRepository().bills(p,staffId:s.id,name:s.fullName),yearly:true)),
    if(exams)RecordSearchAction('assessment','Assessments & teaching report','exams tests assignments homework results submitted monthly yearly report',Icons.assignment_outlined,()=>_report(s.fullName+' · Assessments',(p)=>SearchReportRepository().assessments(p,staffId:s.id,name:s.fullName),yearly:true)),
    if(owner&&s.isTeacher)RecordSearchAction('access','User access & permissions','teacher account login suspend permissions',Icons.manage_accounts_outlined,()=>StaffSearchDetailsPage(staffId:s.id,section:'access')),
  ];
  List<RecordSearchAction> schoolActions()=>[
    RecordSearchAction('school-fees','All students fee report','school student monthly yearly fees report tuition outstanding analytics',Icons.groups_outlined,()=>_report('All students fee report',(p)=>SearchReportRepository().bills(p))),
    RecordSearchAction('school-attendance','All students attendance report','school student monthly yearly attendance report present absent progress',Icons.fact_check_outlined,()=>_report('All students attendance',(p)=>SearchReportRepository().schoolAttendance(p))),
    RecordSearchAction('school-cash','School income, debit & credit','school yearly monthly total income debit credit cash net finance ledger report expenditure',Icons.bar_chart,()=>_report('School income & expenditure',(p)=>SearchReportRepository().cash(p),yearly:true)),
    if(exams)RecordSearchAction('school-exams','School examinations report','school exams assessments tests assignments homework monthly yearly report',Icons.assignment_outlined,()=>_report('School examinations',(p)=>SearchReportRepository().assessments(p),yearly:true)),
    if(exams)RecordSearchAction('school-results','School results report','school released results marks examination progress monthly yearly report',Icons.school_outlined,()=>_report('School results',(p)=>SearchReportRepository().schoolResults(p),yearly:true)),
    if(syllabus)RecordSearchAction('school-progress','School academic progress','syllabus curriculum progress school yearly report teaching analytics',Icons.insights,()=>Scaffold(appBar:AppBar(title:const Text('School academic progress')),body:const SingleChildScrollView(padding:EdgeInsets.all(12),child:SyllabusAnalyticsCard()))),
  ];
}

class RecordSearchHub extends StatelessWidget{
  const RecordSearchHub({super.key,required this.name,required this.subtitle,required this.actions,this.student});
  final String name,subtitle;
  final StudentRecord? student;
  final List<RecordSearchAction> actions;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(name)),body:SafeArea(child:ListView(padding:const EdgeInsets.all(12),children:[
    Card(child:ListTile(leading:student==null?const CircleAvatar(child:Icon(Icons.person_outline)):StudentAvatar(studentId:student!.id,name:student!.fullName,photoPath:student!.photoPath),title:Text(name,style:Theme.of(context).textTheme.titleLarge),subtitle:Text(subtitle))),
    const SizedBox(height:10),
    Text('Record actions',style:Theme.of(context).textTheme.titleMedium),
    LayoutBuilder(builder:(context,c){
      final columns=c.maxWidth>=900?3:c.maxWidth>=560?2:1;
      final width=(c.maxWidth-(columns-1)*8)/columns;
      return Wrap(spacing:8,runSpacing:8,children:[for(final a in actions)SizedBox(width:width,child:Card(margin:EdgeInsets.zero,child:ListTile(
        dense:true,leading:Icon(a.icon),title:Text(a.title),trailing:const Icon(Icons.chevron_right),
        onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>a.page())),
      )))]);
    }),
  ])));
}

class StaffSearchDetailsPage extends StatefulWidget {
  const StaffSearchDetailsPage({super.key,required this.staffId,required this.section});
  final String staffId,section;
  @override State<StaffSearchDetailsPage> createState()=>_StaffSearchDetailsPageState();
}
class _StaffSearchDetailsPageState extends State<StaffSearchDetailsPage>{
  late Future<(StaffMember,List<WidgetData>)> _future=_load();
  Future<(StaffMember,List<WidgetData>)> _load()async{
    final db=FirebaseFirestore.instance;
    const server=GetOptions(source:Source.server);
    final doc=await db.collection('staff').doc(widget.staffId).get(server);
    if(!doc.exists)throw StateError('Staff record no longer exists.');
    final s=StaffMember.fromSnapshot(doc);
    final rows=<WidgetData>[];
    void add(String label,String value){if(value.trim().isNotEmpty)rows.add(WidgetData(label,value));}
    if(widget.section=='profile'){
      add('Employee number',s.staffNo);add('Status',s.active?'Active':'Archived');add('Role',s.roleType);
      add('Designation',s.designation);add('Phone',s.phone);add('Email',s.email);add('WhatsApp',s.whatsapp);
      add('Alternate email',s.alternateEmail);add('Guardian',s.guardianName);add('Date of birth',s.dateOfBirth);add('Gender',s.gender);
      add('Nationality',s.nationality);add('Emergency contact',s.emergencyContactName);add('Emergency phone',s.emergencyContactPhone);
      add('Joined',s.joinDate);add('Qualification',s.highestQualification.isEmpty?s.qualification:s.highestQualification);
      add('Education details',s.educationDetails);add('Specialization',s.subjectSpecialization);add('Experience',s.experienceYears);
      add('Previous employer',s.previousEmployer);add('Present address',s.presentAddress.isEmpty?s.address:s.presentAddress);
      add('Permanent address',s.permanentAddress);add('City',s.city);add('Postal code',s.postalCode);add('Country',s.country);
      final contract=(await db.collection('staff_contracts').doc(s.id).get(server)).data();
      if(contract!=null){for(final key in ['type','startDate','endDate','details'])add('Contract · '+key,reportText(contract[key]));}
    }else if(widget.section=='classes'){
      final assignments=await db.collection('teacher_assignments').where('staffId',isEqualTo:s.id).get(server);
      for(final d in assignments.docs){
        final a=TeacherAssignment.fromSnapshot(d);
        rows.add(WidgetData(a.className.isEmpty?a.classId:a.className,a.subject+' · '+(a.active?'Active':'Archived')));
      }
    }else if(widget.section=='access'){
      final accounts=await db.collection('users').where('staffId',isEqualTo:s.id).get(server);
      for(final d in accounts.docs){
        final a=SchoolUserAccount.fromSnapshot(d);
        if(a.role!='teacher'||a.isOwner)continue;
        rows.add(WidgetData(a.name,a.email+' · '+(a.removed?'Removed':a.active?'Active':'Suspended'),account:a));
      }
    }
    return (s,rows);
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.section=='access'?'Teacher user access':widget.section=='classes'?'Assigned classes & subjects':'Staff profile'),actions:[IconButton(onPressed:()=>setState(()=>_future=_load()),icon:const Icon(Icons.refresh),tooltip:'Refresh')]),
    body:FutureBuilder<(StaffMember,List<WidgetData>)>(future:_future,builder:(context,snapshot){
      if(snapshot.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
      if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
      final data=snapshot.data!;
      return ListView(padding:const EdgeInsets.all(12),children:[
        Card(child:ListTile(title:Text(data.$1.fullName,style:Theme.of(context).textTheme.titleLarge),subtitle:Text(data.$1.staffNo))),
        if(data.$2.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('No saved records.')),
        for(final row in data.$2)Card(child:ListTile(title:Text(row.title),subtitle:Text(row.value),trailing:row.account==null?null:const Icon(Icons.chevron_right),onTap:row.account==null?null:()async{
          await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>UserAccessPage(account:row.account!)));
          if(mounted)setState(()=>_future=_load());
        })),
      ]);
    }));
}
class WidgetData{
  const WidgetData(this.title,this.value,{this.account});
  final String title,value;
  final SchoolUserAccount? account;
}
