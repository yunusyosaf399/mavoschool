import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../data/school_user_service.dart';
import '../data/school_errors.dart';
import '../data/school_admin_client.dart';

const schoolAutomationCategories=<String,String>{
 'feeDue':'New fee bills, recorded payments and daily office collections','feeOverdue':'Outstanding fees: parent reminders and office balance summary',
 'absence':'Attendance alerts and incomplete class registers','examPublished':'New, rescheduled and upcoming examination schedules',
 'examReminder':'Upcoming examinations and pending marks','resultReleased':'Released results and papers awaiting review',
 'syllabusDeadline':'Teaching deadlines and daily teacher timetable','syllabusRevision':'Approved syllabus revisions',
 'classwork':'Homework and assignments: parent notices and teacher deadlines','salaryGenerated':'Salary bills and outstanding salary liabilities',
 'salaryPaid':'Salary payments and daily office payment totals','lowStock':'Low inventory by shop department','contractExpiry':'Expired and expiring staff contracts',
};

class SchoolAutomationSettingsPage extends StatefulWidget{
 const SchoolAutomationSettingsPage({super.key});
 @override State<SchoolAutomationSettingsPage> createState()=>_SchoolAutomationSettingsPageState();
}
class _SchoolAutomationSettingsPageState extends State<SchoolAutomationSettingsPage>{
 final db=FirebaseFirestore.instance;
 late final ref=db.collection('school_automation').doc('settings');
 bool busy=true,ready=false,enabled=false,push=false;
 int minute=390,feeDay=5,overdueDay=10,repeatDays=7,examLead=1,deadlineLead=7,contractLead=30;
 final categories={for(final k in schoolAutomationCategories.keys)k:false};
 Map<String,dynamic>? runtime;String? error;
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{
  setState(()=>busy=true);
  try{
   final data=(await ref.get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:15))).data()??{};
   final status=(await db.collection('school_automation').doc('runtime').get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:15))).data();
   if(!mounted)return;
   setState((){
    enabled=data['enabled']==true;push=data['push']==true;
    minute=data['minute'] as int? ?? 390;feeDay=data['feeDay'] as int? ?? 5;overdueDay=data['overdueDay'] as int? ?? 10;
    repeatDays=data['repeatDays'] as int? ?? 7;examLead=data['examLead'] as int? ?? 1;deadlineLead=data['deadlineLead'] as int? ?? 7;contractLead=data['contractLead'] as int? ?? 30;
    for(final k in categories.keys)categories[k]=(data['categories'] as Map?)?[k]==true;
    runtime=status;ready=true;error=null;
   });
  }catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> _save()async{
  if(busy||!ready)return;
  if(overdueDay<feeDay){setState(()=>error='The overdue day must not precede the monthly reminder day.');return;}
  setState(()=>busy=true);
  try{
   await ref.set({'enabled':enabled,'push':push,'minute':minute,'feeDay':feeDay,'overdueDay':overdueDay,
    'repeatDays':repeatDays,'examLead':examLead,'deadlineLead':deadlineLead,'contractLead':contractLead,
    'categories':categories,'updatedAt':FieldValue.serverTimestamp()}).timeout(const Duration(seconds:15));
   if(mounted){setState(()=>error=null);ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Automation settings saved.')));}
  }catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Widget _number(String name,int value,int min,int max,ValueChanged<int> change)=>ListTile(title:Text(name),trailing:DropdownButton<int>(value:value,
  items:[for(var i=min;i<=max;i++)DropdownMenuItem(value:i,child:Text(i.toString()))],onChanged:busy||!ready?null:(v){if(v!=null)setState(()=>change(v));}));
 @override Widget build(BuildContext context){
  if(FirebaseAuth.instance.currentUser?.uid!=schoolOwnerUid)return const Scaffold(body:Center(child:Text('Owner access required.')));
  return Scaffold(appBar:AppBar(title:const Text('Automation & notifications'),actions:[IconButton(tooltip:'Reload settings',onPressed:busy?null:_load,icon:const Icon(Icons.refresh))]),
   body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:800),child:ListView(padding:const EdgeInsets.all(16),children:[
    if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
    Card(child:Column(children:[
     ListTile(title:const Text('Worker status'),subtitle:Text(runtime==null?'No Worker check yet. Deploy the Cloudflare Worker first.':
      'Cycle: '+(runtime!['cycle']??'').toString()+' · '+(runtime!['complete']==true?'Complete':'In progress')+
      '\nAccounts processed: '+(runtime!['processed']??0).toString()+' · Failed accounts: '+(runtime!['errors']??0).toString()+' · Push failures: '+(runtime!['pushFailures']??0).toString())),
     SwitchListTile(title:const Text('Enable school automation'),subtitle:const Text('Daily background scan; no school computer needs to remain on.'),value:enabled,onChanged:busy||!ready?null:(v)=>setState(()=>enabled=v)),
     SwitchListTile(title:const Text('Android push notifications'),subtitle:const Text('Detailed private tray alerts; important notices request a heads-up popup.'),value:push,onChanged:busy||!ready?null:(v)=>setState(()=>push=v)),
     ListTile(title:const Text('Daily scan start (Pakistan time)'),subtitle:Text((minute~/60).toString().padLeft(2,'0')+':'+(minute%60).toString().padLeft(2,'0')),onTap:busy||!ready?null:()async{
      final t=await showTimePicker(context:context,initialTime:TimeOfDay(hour:minute~/60,minute:minute%60));if(t!=null&&mounted)setState(()=>minute=t.hour*60+t.minute);
     }),
    ])),
    const Text('Accounts are processed gradually. Administrator checks run in separate stages to limit database load. Notices are not instantaneous. A new scan starts after the previous scan finishes.'),
    const Text('When automation is enabled, authorized reviewers also receive daily pending leave and correction request summaries. Immediate leave alerts use the separate request queue.'),
    Text('Notification categories',style:Theme.of(context).textTheme.titleLarge),
    for(final e in schoolAutomationCategories.entries)SwitchListTile(title:Text(e.value),value:categories[e.key]!,onChanged:busy||!ready?null:(v)=>setState(()=>categories[e.key]=v)),
    _number('Monthly fee reminder day',feeDay,1,28,(v)=>feeDay=v),
    _number('Current month overdue reminder day',overdueDay,1,28,(v)=>overdueDay=v),
    _number('Recurring reminder interval (days)',repeatDays,1,28,(v)=>repeatDays=v),
    _number('Exam reminder lead (days)',examLead,0,7,(v)=>examLead=v),
    _number('Syllabus deadline lead (days)',deadlineLead,0,30,(v)=>deadlineLead=v),
    _number('Contract expiry lead (days)',contractLead,1,90,(v)=>contractLead=v),
    const Text('Fee dates are reminder policy only. No fees, salary bills, attendance, marks or other school records are changed.'),
    FilledButton.icon(onPressed:busy||!ready?null:_save,icon:const Icon(Icons.save_outlined),label:const Text('Save settings')),
   ]))));
 }
}

// Details come from authorized school records. Student names and individual marks are excluded from teacher reminders.
String schoolNoticeGroup(String category){
  if(category.startsWith('adminFee'))return 'Fees';
  if(category.startsWith('adminSalary'))return 'Salary';
  if(category=='adminAttendance')return 'Attendance';
  if(['adminMarksPending','adminResultsReview','adminExamSchedule'].contains(category))return 'Exams';
  if(category=='adminLeavePending')return 'Leave';
  if(category=='adminChangesPending')return 'Approvals';
  if(category.startsWith('lowStock'))return 'Inventory';
  if(category=='contractExpiry')return 'Staff';
  if(category.startsWith('leave'))return 'Leave';
  if(category.startsWith('fee'))return 'Fees';
  if(category.startsWith('exam')||category=='resultReleased'||category=='marksReminder')return 'Exams';
  if(category=='absence'||category.startsWith('attendance'))return 'Attendance';
  if(category=='classwork'||category.startsWith('homework')||category.startsWith('assignment')||category.startsWith('teacherHomework')||category.startsWith('teacherAssignment'))return 'Classwork';
  if(category=='teacherTimetable')return 'Timetable';
  if(category.startsWith('syllabus'))return 'Syllabus';
  if(category.startsWith('salary'))return 'Salary';
  return 'Other';
}
String? schoolNoticeSection(String category,{String role='parent'}){
  final admin=role=='owner'||role=='principal';
  if(category.startsWith('adminFee'))return admin?'financeCollections':null;
  if(category.startsWith('adminSalary'))return admin?'financeSalary':null;
  if(category=='adminAttendance')return admin?'attendance':null;
  if(['adminMarksPending','adminResultsReview','adminExamSchedule'].contains(category))return admin||role=='examiner'?'exams':null;
  if(category=='leaveStaffRequest')return admin?'staffLeave':null;
  if(category=='leaveStaffDecision')return role=='parent'?null:role=='teacher'?'leave':'myStaffLeave';
  if(category=='adminLeavePending')return admin?'leave':null;
  if(category=='adminChangesPending')return admin?'changes':null;
  if(category=='contractExpiry')return admin?'staff':null;
  if(category=='lowStockCanteen')return ['owner','inventory_manager','canteen_seller'].contains(role)?'canteen':null;
  if(category=='lowStockStationery')return ['owner','inventory_manager'].contains(role)?'stationery':null;
  if(role=='teacher'){
    if(category=='marksReminder'||category.startsWith('exam'))return 'exams';
    if(category.startsWith('salary'))return 'salary';
    if(category=='teacherTimetable')return 'timetable';
    if(category.startsWith('teacherHomework'))return 'homework';
    if(category.startsWith('teacherAssignment'))return 'assignment';
  }
  if(category.startsWith('leave'))return 'leave';
  if(category.startsWith('fee'))return 'fees';
  if(category.startsWith('exam')||category=='resultReleased')return 'exams';
  if(category=='absence'||category.startsWith('attendance'))return 'attendance';
  if(category.startsWith('homework'))return 'homework';
  if(category.startsWith('assignment'))return 'assignments';
  if(category.startsWith('syllabus'))return 'syllabus';
  return null;
}
IconData schoolNoticeIcon(String category)=>switch(schoolNoticeGroup(category)){
  'Fees'=>Icons.receipt_long_outlined,'Exams'=>Icons.school_outlined,
  'Attendance'=>Icons.fact_check_outlined,'Classwork'=>Icons.assignment_outlined,
  'Syllabus'=>Icons.menu_book_outlined,'Salary'=>Icons.payments_outlined,'Leave'=>Icons.event_available_outlined,'Timetable'=>Icons.view_week_outlined,
  'Inventory'=>Icons.inventory_2_outlined,'Staff'=>Icons.badge_outlined,'Approvals'=>Icons.fact_check_outlined,
  _=>Icons.notifications_outlined,
};
class SchoolNoticeBell extends StatefulWidget{
 const SchoolNoticeBell({super.key,required this.onPressed});
 final VoidCallback onPressed;
 @override State<SchoolNoticeBell> createState()=>_SchoolNoticeBellState();
}
class _SchoolNoticeBellState extends State<SchoolNoticeBell>{
 late final uid=FirebaseAuth.instance.currentUser?.uid;
 late final Stream<QuerySnapshot<Map<String,dynamic>>>? _stream=uid==null?null:FirebaseFirestore.instance.collection('automation_inboxes').doc(uid!).collection('notices').where('read',isEqualTo:false).limit(100).snapshots();
 @override Widget build(BuildContext context)=>StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(stream:_stream,builder:(context,snapshot){
  final count=FirebaseAuth.instance.currentUser?.uid==uid&&!snapshot.hasError?(snapshot.data?.docs.length??0):0;
  return IconButton(tooltip:'School notifications',onPressed:widget.onPressed,icon:Badge(
    label:Text(count>=100?'99+':count.toString()),isLabelVisible:count>0,child:const Icon(Icons.notifications_outlined)));
 });
}
class SchoolAutomationNoticesPage extends StatefulWidget{
 const SchoolAutomationNoticesPage({super.key,this.onOpenSection,this.availableSections=const <String>{},this.role='parent'});
 final String role;
 final ValueChanged<String>? onOpenSection;
 final Set<String> availableSections;
 @override State<SchoolAutomationNoticesPage> createState()=>_SchoolAutomationNoticesPageState();
}
class _SchoolAutomationNoticesPageState extends State<SchoolAutomationNoticesPage>{
 final uid=FirebaseAuth.instance.currentUser?.uid;
 late final Query<Map<String,dynamic>>? _query=uid==null?null:FirebaseFirestore.instance.collection('automation_inboxes').doc(uid!).collection('notices').orderBy('createdAt',descending:true).limit(100);
 late final _stream=_query?.snapshots(includeMetadataChanges:true);
 bool busy=false,unreadOnly=false;
 String group='All';
 String? error;
 bool get same=>mounted&&uid!=null&&FirebaseAuth.instance.currentUser?.uid==uid;
 Future<void> _refresh()async{
  if(!same||busy||_query==null)return;
  setState((){busy=true;error=null;});
  try{await _query.get(const GetOptions(source:Source.server)).timeout(const Duration(seconds:15));}
  catch(e){if(same)setState(()=>error=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> _read(List<QueryDocumentSnapshot<Map<String,dynamic>>> rows)async{
  if(!same||busy)return;
  setState((){busy=true;error=null;});
  try{
   for(var i=0;i<rows.length;i+=10){
    if(!same)return;
    final batch=FirebaseFirestore.instance.batch();
    for(final row in rows.skip(i).take(10)){
     batch.update(row.reference,{'read':true,'readAt':FieldValue.serverTimestamp()});
    }
    await batch.commit().timeout(const Duration(seconds:15));
   }
  }catch(e){if(same)setState(()=>error=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>busy=false);}
 }
 String _date(dynamic value){
  if(value is! Timestamp)return 'Date unavailable';
  final date=value.toDate().toUtc().add(const Duration(hours:5));
  return date.toIso8601String().substring(0,16).replaceFirst('T',' ')+' PKT';
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('School notifications'),actions:[
  IconButton(tooltip:'Refresh notices',onPressed:busy?null:_refresh,icon:const Icon(Icons.refresh))]),
  body:!same?const Center(child:Text('Sign in to view notices.')):StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
   stream:_stream,builder:(context,snapshot){
    if(!same)return const Center(child:Text('Account changed.'));
    if(snapshot.error is FirebaseException&&(snapshot.error as FirebaseException).code=='permission-denied')return const _ProtectedNoticeInbox();
    final docs=snapshot.hasError?<QueryDocumentSnapshot<Map<String,dynamic>>>[]:snapshot.data?.docs??[];
    final unread=docs.where((row)=>row.data()['read']!=true).toList();
    final groups=['All',...{for(final row in docs)schoolNoticeGroup((row.data()['category']??'').toString())}];
    final selected=groups.contains(group)?group:'All';
    final rows=docs.where((row)=>(!unreadOnly||row.data()['read']!=true)&&(selected=='All'||schoolNoticeGroup((row.data()['category']??'').toString())==selected)).toList();
    return RefreshIndicator(onRefresh:_refresh,child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
     Row(children:[Expanded(child:Text('Latest 100 notices · '+unread.length.toString()+' unread',style:Theme.of(context).textTheme.titleMedium)),
      TextButton(onPressed:busy||unread.isEmpty?null:()=>_read(unread),child:const Text('Mark all read'))]),
     const Text('Notifications are generated from school records. Open the relevant school section to see current details.'),
     if(snapshot.data?.metadata.isFromCache==true)const Text('Cached notices · refresh to check the server.'),
     const SizedBox(height:8),
     Wrap(spacing:8,runSpacing:4,children:[
      for(final choice in groups)ChoiceChip(label:Text(choice),selected:selected==choice,onSelected:(_)=>setState(()=>group=choice)),
      FilterChip(label:const Text('Unread only'),selected:unreadOnly,onSelected:(v)=>setState(()=>unreadOnly=v)),
     ]),
     if(busy||snapshot.connectionState==ConnectionState.waiting)const LinearProgressIndicator(),
     if(snapshot.hasError)Text(schoolErrorMessage(snapshot.error!)),
     if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
     if(!snapshot.hasError&&snapshot.connectionState!=ConnectionState.waiting&&rows.isEmpty)const Padding(
       padding:EdgeInsets.all(24),child:Center(child:Text('No matching school notifications.'))),
     for(final row in rows)Builder(builder:(context){
      final data=row.data(),category=(data['category']??'').toString(),read=data['read']==true,section=schoolNoticeSection(category,role:widget.role);
      final open=section!=null&&widget.availableSections.contains(section)?widget.onOpenSection:null;
      return Card(child:ListTile(
       leading:Icon(schoolNoticeIcon(category),color:read?Theme.of(context).colorScheme.onSurfaceVariant:Theme.of(context).colorScheme.primary),
       title:Text((data['title']??'School notice').toString(),style:TextStyle(fontWeight:read?FontWeight.normal:FontWeight.w700)),
       subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text((data['detail']??'').toString()),
        Text(_date(data['createdAt']),style:Theme.of(context).textTheme.bodySmall),
        if(data['priority']=='high')const Text('Important',style:TextStyle(fontWeight:FontWeight.w600)),
        if(open!=null&&section!=null)TextButton(onPressed:()=>open(section),child:const Text('Open relevant section')),
       ]),
       trailing:read?const Icon(Icons.check):IconButton(tooltip:'Mark read',onPressed:busy?null:()=>_read([row]),icon:const Icon(Icons.mark_email_read_outlined)),
      ));
     }),
    ]));
   }));
}


// IT production cannot read the direct inbox under the existing rules. The
// server fallback authorizes only the current active IT account's own records.
class _ProtectedNoticeInbox extends StatefulWidget{
 const _ProtectedNoticeInbox();
 @override State<_ProtectedNoticeInbox> createState()=>_ProtectedNoticeInboxState();
}
class _ProtectedNoticeInboxState extends State<_ProtectedNoticeInbox>{
 final client=SchoolAdminClient();
 final uid=FirebaseAuth.instance.currentUser?.uid;
 final rows=<Map<String,dynamic>>[];
 bool busy=false;String cursor='';String? error;
 bool get same=>mounted&&uid!=null&&FirebaseAuth.instance.currentUser?.uid==uid;
 @override void initState(){super.initState();_load();}
 Future<void> _load({bool more=false})async{
  if(busy||!same)return;
  setState((){busy=true;error=null;if(!more){rows.clear();cursor='';}});
  try{
   final data=await client.request('leaveNoticeList',{'cursor':cursor});
   if(!same)return;
   setState((){rows.addAll((data['rows'] as List? ?? []).whereType<Map>().map((r)=>Map<String,dynamic>.from(r)));cursor=data['cursor']?.toString()??'';rows.sort((a,b)=>(b['createdAt']??'').toString().compareTo((a['createdAt']??'').toString()));});
  }catch(e){if(same)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> _read(String id)async{
  if(busy||!same)return;setState(()=>busy=true);
  try{await client.request('leaveNoticeRead',{'ids':[id]});if(same)setState((){for(final row in rows){if(row['id']==id)row['read']=true;}});}
  catch(e){if(same)setState(()=>error=e.toString());}
  finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>!same?const Center(child:Text('Account changed.')):RefreshIndicator(onRefresh:_load,child:ListView(
  physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.all(16),children:[
   Row(children:[const Expanded(child:Text('School notifications · protected inbox')),IconButton(tooltip:'Refresh protected inbox',onPressed:busy?null:()=>_load(),icon:const Icon(Icons.refresh))]),
   if(busy)const LinearProgressIndicator(),if(error!=null)Text(error!),if(!busy&&error==null&&rows.isEmpty)const Text('No notifications.'),
   for(final row in rows)Card(child:ListTile(leading:Icon(schoolNoticeIcon((row['category']??'').toString())),title:Text((row['title']??'School notice').toString()),subtitle:Text((row['detail']??'').toString()),trailing:row['read']==true?const Icon(Icons.check):IconButton(tooltip:'Mark read',onPressed:busy?null:()=>_read(row['id'].toString()),icon:const Icon(Icons.mark_email_read_outlined)))),
   if(cursor.isNotEmpty)TextButton(onPressed:busy?null:()=>_load(more:true),child:const Text('Load more')),
 ]));
}
