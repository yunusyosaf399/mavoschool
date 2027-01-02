import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:typed_data';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import 'package:flutter/material.dart';
import '../data/syllabus_repository.dart';
import '../data/school_repository.dart';
import '../data/class_subject_repository.dart';
import '../data/staff_repository.dart';
import '../data/school_errors.dart';
import 'school_tab_motion.dart';
import 'syllabus_analytics.dart';
import 'syllabus_term_calendar.dart';
import 'assessment_integrity_page.dart';
import '../data/academic_print_documents.dart';
import 'school_print_wizard.dart';
import 'syllabus_capacity_page.dart';
import 'academic_timetable_page.dart';
import 'daily_lesson_planning_page.dart';
import '../data/tenant_teacher_syllabus.dart';
import 'package:file_picker/file_picker.dart';
import '../data/syllabus_excel_import.dart';
import 'learning_resources_page.dart';
import 'academic_comparison_page.dart';
import 'topic_performance_page.dart';
import 'academic_notices_page.dart';
import 'ai_syllabus_page.dart';

String _s(dynamic v)=>syllabusText(v);
Widget _field(TextEditingController c,String label,{int lines=1})=>Padding(
  padding:const EdgeInsets.only(bottom:10),child:TextField(controller:c,maxLines:lines,
  decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())));
Widget _notice(String text)=>Card(child:Padding(padding:const EdgeInsets.all(14),child:Text(text)));
const _kinds={'term':'Examination','test':'Test','assignment':'Assignment','homework':'Homework'};

class SyllabusPage extends StatefulWidget{
  const SyllabusPage({super.key,required this.role,this.staffId='',this.studentId='',this.tenant,this.member});
  final TenantTeacherSyllabus? member;
  final SchoolTenantScope? tenant;
  final String role,staffId,studentId;
  @override State<SyllabusPage> createState()=>_SyllabusPageState();
}
class _SyllabusPageState extends State<SyllabusPage>{
  late final _repo=SyllabusRepository(tenant:widget.tenant);
  bool get admin=>['owner','principal'].contains(widget.role);
  bool get teacher=>widget.role=='teacher';
  List<SyllabusRecord> years=[],plans=[];
  final progressBySubject=<String,Set<String>>{};
  final partialBySubject=<String,Map<String,int>>{};
  List<SchoolClass> classes=[];
  List<ClassSubject> subjects=[];
  List<TeacherAssignment> assignments=[];
  String? y,c,error;
  bool busy=false;
  SyllabusData? _memberYear;
  List<SyllabusData> _memberItems=[];
  SyllabusData? get year=>widget.member!=null?_memberYear:years.where((d)=>d.id==y).firstOrNull?.data();
  bool get editable=>admin&&year!=null&&year!['status']!='archived';
  Map<String,String> get options=>widget.member!=null?{for(final a in _memberItems)_s(a['classId']):_s(a['className'])}:admin?{for(final a in classes)a.id:a.label}:teacher?
    {for(final a in assignments)a.classId:a.className.isEmpty?a.classId:a.className}:
    {if(c!=null)c!:'Current class'};
  @override void initState(){super.initState();_load();}
  Future<void> _run(Future<void> Function() work)async{
    if(busy)return;setState((){busy=true;error=null;});
    try{await work();}catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _load()=>_run(()async{
    final member=widget.member;
    if(member!=null){
      _memberYear=null;_memberItems=[];y=null;
      if(widget.role!='teacher'||widget.staffId!=member.staffId)throw StateError('No verified teaching assignment.');
      final loaded=await member.list();
      if(!mounted)return;
      _memberYear=TenantTeacherSyllabus.map(loaded['year']);y=_s(_memberYear!['id']);
      _memberItems=TenantTeacherSyllabus.rows(loaded['items'],limit:150);
      if(!options.containsKey(c))c=options.keys.firstOrNull;
      return;
    }
    years=(await _repo.list(_repo.years)).toList();
    years.sort((a,b)=>_s(b.data()?['start']).compareTo(_s(a.data()?['start'])));
    if(admin){classes=await _repo.classes();}
    else if(teacher){assignments=await _repo.assignments(widget.staffId);}
    else{
      final placement=await _repo.parentPlacement(widget.studentId);c=placement.$1;
      final matched=years.where((d)=>syllabusYearKey(d.data()?['title'])==placement.$2).toList();
      if(matched.length==1){years=matched;y=matched.single.id;}
      else{years=years.where((d)=>d.data()?['status']=='active').toList();y=null;}
    }
    if(!years.any((d)=>d.id==y))y=years.where((d)=>d.data()?['status']=='active').firstOrNull?.id??years.firstOrNull?.id;
    if(!options.containsKey(c))c=options.keys.firstOrNull;
    await _plans();
  });
  Future<void> _plans()async{
    if(widget.member!=null)return;
    plans=[];subjects=[];progressBySubject.clear();partialBySubject.clear();
    if(c==null||y==null)return;
    final ref=_repo.plans(c!,y!);
    if(admin){
      subjects=await _repo.subjects(c!);plans=(await _repo.list(ref)).toList();
      await Future.wait(plans.where((d)=>d.data()?['published']==true).map((d)async{
        final p=(await _repo.get(d.reference.collection('progress').doc('current'))).data();
        progressBySubject[d.id]=(p?['completed'] as List? ?? []).whereType<String>().toSet();
        partialBySubject[d.id]=syllabusPartial(p?['partial']);
      }));
    }else if(teacher){
      for(final id in assignments.where((a)=>a.classId==c).map((a)=>a.subjectId).toSet()){
        try{final d=await _repo.get(ref.doc(id));if(d.exists)plans.add(d);}
        on FirebaseException catch(e){if(e.code!='permission-denied')rethrow;}
      }
    }else{plans=(await _repo.list(ref.where('published',isEqualTo:true))).toList();}
    plans.sort((a,b)=>_s(a.data()?['subject']).compareTo(_s(b.data()?['subject'])));
  }
  Future<void> _year([SyllabusRecord? d])async{
    final value=await showDialog<SyllabusData>(context:context,builder:(_)=>_YearDialog(initial:d?.data(),tenant:widget.tenant!=null));
    if(value==null||!mounted)return;
    await _run(()async{
      y=await _repo.saveAcademicYear(d?.id,value,expectedUpdatedAt:d?.data()?['updatedAt']);years=await _repo.list(_repo.years);await _plans();
    });
  }
  Future<void> _copyYear()async{
    String? source;bool all=true;
    final choice=await showDialog<(String,bool)>(context:context,builder:(ctx)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
      title:const Text('Copy academic year'),content:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(initialValue:source,isExpanded:true,decoration:const InputDecoration(labelText:'Source year'),
          items:[for(final d in years.where((d)=>d.id!=y))DropdownMenuItem(value:d.id,child:Text(_s(d.data()?['title']),overflow:TextOverflow.ellipsis))],onChanged:(v)=>update(()=>source=v)),
        SwitchListTile(title:const Text('All classes'),value:all,onChanged:c==null?null:(v)=>update(()=>all=v)),
        const Text('Copies curriculum as drafts only. Existing plans are skipped. Dates, terms, lessons, assessments and progress are not copied.'),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:source==null?null:()=>Navigator.pop(ctx,(source!,all)),child:const Text('Copy'))])));
    if(choice==null||!mounted)return;
    await _run(()async{
      final result=await _repo.copyYear(choice.$1,y!,classIds:choice.$2?null:{c!});
      await _plans();
      if(mounted)await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Year copy results'),
        content:SingleChildScrollView(child:Text('Copied: '+result.$1.toString()+'\nSkipped: '+result.$2.toString()+'\nFailed: '+result.$3.length.toString()+'\n'+result.$3.join('\n'))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
    });
  }
  Future<void> _deleteYearSyllabus()async{
    final selected=y, selectedYear=year;
    if(widget.role!='owner'||selected==null||selectedYear==null||busy)return;
    final title=_s(selectedYear['title']);
    final status=_s(selectedYear['status']);
    var typed='';
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(
      builder:(context,update)=>AlertDialog(
        title:const Text('Permanently delete year syllabus?'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,
          crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('Academic year: '+title+' ('+status+')',style:const TextStyle(fontWeight:FontWeight.bold)),
          const SizedBox(height:12),
          const Text('ALL classes and subjects in this year will be cleared, including published and draft topics, lessons, progress, revisions, learning resources and syllabus-specific assessments.'),
          const SizedBox(height:8),
          const Text('The academic year, term dates, timetable, students, classes, subjects, official examinations, grades and fees are not deleted. Existing assessment references may still point to old topics. This cannot be undone.'),
          const SizedBox(height:8),
          const Text('Keep the app online. Syllabus edits are locked during deletion. If interrupted, repeat this action to resume before creating new plans. Back up important records first.'),
          const SizedBox(height:12),
          TextField(autocorrect:false,enableSuggestions:false,
            decoration:const InputDecoration(labelText:'Type DELETE to confirm',border:OutlineInputBorder()),
            onChanged:(v)=>update(()=>typed=v.trim())),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(style:FilledButton.styleFrom(backgroundColor:Theme.of(context).colorScheme.error,
            foregroundColor:Theme.of(context).colorScheme.onError),
            onPressed:typed=='DELETE'?()=>Navigator.pop(ctx,true):null,
            child:const Text('Delete all syllabus')),
        ])));
    if(confirmed!=true||!mounted)return;
    await _run(()async{
      final count=await _repo.deleteYearSyllabus(selected);
      if(!mounted)return;
      await _plans();
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:Text('Syllabus cleared for '+title+'. Deleted '+count.toString()+' subject plans.')));
    });
  }
  Future<void> _create(ClassSubject subject)async{
    final base=<String,dynamic>{'classId':c,'yearId':y,'subjectId':subject.id,'subject':subject.name,'className':options[c]};
    final saved=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>_PlanEditor(repo:_repo,
      ref:_repo.plans(c!,y!).doc(subject.id),base:base,year:year!,years:years)));
    if(saved==true&&mounted)await _run(_plans);
  }
  Future<void> _open(SyllabusRecord d)async{
    await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>_PlanPage(
      repo:_repo,record:d,year:year!,years:years,admin:admin,teacher:teacher,role:widget.role,staffId:widget.staffId,studentId:widget.studentId)));
    if(mounted)await _run(_plans);
  }
  Widget _planningToolbar(BuildContext context)=>LayoutBuilder(builder:(context,constraints){
    final width=constraints.maxWidth,theme=Theme.of(context),color=theme.colorScheme;
    final buttonStyle=ButtonStyle(minimumSize:const WidgetStatePropertyAll(Size(0,40)),
      padding:const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:10,vertical:8)),
      textStyle:WidgetStatePropertyAll(theme.textTheme.labelMedium?.copyWith(fontWeight:FontWeight.w600)),
      iconSize:const WidgetStatePropertyAll(17),
      shape:WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:BorderRadius.circular(9))));
    InputDecoration decoration(String label)=>InputDecoration(labelText:label,isDense:true,
      contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:11),
      border:OutlineInputBorder(borderRadius:BorderRadius.circular(9)));
    final yearField=DropdownButtonFormField<String>(
      key:ValueKey('academic-year-'+(y??'')),initialValue:y,isExpanded:true,
      style:theme.textTheme.bodySmall,decoration:decoration('Academic year'),
      items:[if(widget.member!=null&&year!=null)DropdownMenuItem(value:y,child:Text(_s(year!['title'])+' · active',overflow:TextOverflow.ellipsis)),for(final d in years)DropdownMenuItem(value:d.id,child:Text(_s(d.data()?['title'])+' · '+_s(d.data()?['status']),overflow:TextOverflow.ellipsis))],
      onChanged:busy||widget.member!=null?null:(v)=>_run(()async{y=v;await _plans();}));
    final classField=DropdownButtonFormField<String>(
      key:ValueKey('academic-class-'+(c??'')),initialValue:c,isExpanded:true,
      style:theme.textTheme.bodySmall,decoration:decoration('Class & section'),
      items:[for(final e in options.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],
      onChanged:busy||widget.role=='parent'?null:(v)=>_run(()async{c=v;await _plans();}));
    final menu=<({String label,IconData icon,VoidCallback action})>[
      if(admin)(label:'New academic year',icon:Icons.add,action:()=>_year()),
      if(admin&&editable)(label:'Edit year / terms',icon:Icons.edit_calendar_outlined,action:()=>_year(years.firstWhere((d)=>d.id==y))),
      if(admin&&years.length>1)(label:'Compare years',icon:Icons.compare_arrows,action:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>AcademicComparisonPage(tenant:widget.tenant)))),
      if(editable&&years.length>1)(label:'Copy year',icon:Icons.copy,action:_copyYear),
      if(widget.tenant==null&&widget.role=='owner'&&y!=null)(label:'Delete year syllabus',icon:Icons.delete_forever_outlined,action:_deleteYearSyllabus),
      if(widget.tenant==null&&admin&&widget.role=='owner')(label:'Assessment integrity',icon:Icons.fact_check_outlined,action:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const AssessmentIntegrityPage()))),
      if(admin&&y!=null)(label:'School-wide analytics',icon:Icons.insights,action:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Academic analytics')),body:ListView(padding:const EdgeInsets.all(16),children:[SyllabusAnalyticsCard(yearId:y,tenant:widget.tenant)]))))),
      if(widget.tenant==null&&widget.member==null)(label:'Academic notices',icon:Icons.notifications_outlined,action:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const AcademicNoticesPage()))),
      if(widget.role=='parent')(label:'Previous enrollment syllabuses',icon:Icons.history,action:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_ParentSyllabusHistory(repo:_repo,studentId:widget.studentId)))),
    ];
    Widget actions()=>Wrap(spacing:6,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
      if(widget.member==null&&(widget.tenant==null||SchoolTenantScope.timetableEnabled)&&year!=null)FilledButton.tonalIcon(style:buttonStyle,onPressed:busy?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>AcademicTimetablePage(yearId:y!,year:year!,role:widget.role,staffId:widget.staffId,classId:c??'',tenant:widget.tenant))),icon:const Icon(Icons.view_week_outlined),label:const Text('Timetable')),
      if(widget.member==null&&year!=null)OutlinedButton.icon(style:buttonStyle,onPressed:busy?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SyllabusTermCalendar(yearId:y!,year:year!,role:widget.role,tenant:widget.tenant))),icon:const Icon(Icons.calendar_month),label:const Text('Term dates & exams')),
      if(admin&&years.isEmpty)FilledButton.icon(style:buttonStyle,onPressed:busy?null:()=>_year(),icon:const Icon(Icons.add),label:const Text('New year')),
      if(menu.isNotEmpty)PopupMenuButton<int>(tooltip:'More planning actions',enabled:!busy,onSelected:(i)=>menu[i].action(),
        itemBuilder:(_)=>[for(var i=0;i<menu.length;i++)PopupMenuItem(value:i,child:Row(children:[Icon(menu[i].icon,size:19),const SizedBox(width:12),Expanded(child:Text(menu[i].label))]))],
        child:Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:10),decoration:BoxDecoration(border:Border.all(color:color.outline),borderRadius:BorderRadius.circular(9)),
          child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.more_horiz,color:color.primary,size:19),const SizedBox(width:5),Text('More',style:theme.textTheme.labelMedium?.copyWith(color:color.primary))]))),
    ]);
    Widget filters()=>width>=320?Row(children:[
      Expanded(child:yearField),
      if(options.isNotEmpty)...[const SizedBox(width:8),Expanded(child:classField)],
    ]):Column(children:[yearField,if(options.isNotEmpty)...[const SizedBox(height:8),classField]]);
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[
        Expanded(child:Text('Academic planning',style:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700))),
        if(year!=null)Text(_s(year!['status']).toUpperCase(),style:theme.textTheme.labelSmall?.copyWith(color:color.primary)),
      ]),
      const SizedBox(height:12),filters(),
      if(year!=null)...[
        const SizedBox(height:8),
        Text(_s(year!['start'])+' – '+_s(year!['end'])+'  ·  '+(year!['terms'] as List? ?? []).join(' / '),
          style:theme.textTheme.bodySmall?.copyWith(color:color.onSurfaceVariant)),
      ],
      const SizedBox(height:10),actions(),
    ]);
  });

  String _subjectSearch='';
  String _subjectStatus='all';
  Widget _subjectCard(SyllabusRecord d){
    final data=d.data()!;
    return _subjectCardData(data,progressBySubject.containsKey(d.id)?syllabusCompletion(syllabusRows(data['topics']),progressBySubject[d.id]!,partial:partialBySubject[d.id]??const {}):null,()=>_open(d));
  }
  Future<void> _openMember(SyllabusData item)async{
    final member=widget.member,selected=year;
    if(member==null||selected==null)return;
    await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_PlanPage(year:selected,years:const [],admin:false,teacher:true,role:'teacher',staffId:widget.staffId,studentId:'',member:member,assignmentId:_s(item['assignmentId']),memberSummary:item)));
    if(mounted)await _load();
  }
  Widget _subjectCardData(SyllabusData data,double? completion,VoidCallback onOpen){
    final theme=Theme.of(context),color=theme.colorScheme;
    final published=data['published']==true;
    return Card(margin:EdgeInsets.zero,elevation:0,child:InkWell(borderRadius:BorderRadius.circular(12),onTap:busy?null:onOpen,
      child:Padding(padding:const EdgeInsets.all(12),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[
          Icon(Icons.menu_book_outlined,size:20,color:color.primary),const SizedBox(width:8),
          Expanded(child:Text(_s(data['subject']),style:theme.textTheme.titleSmall?.copyWith(fontWeight:FontWeight.w700))),
          const Icon(Icons.chevron_right,size:19),
        ]),
        const SizedBox(height:7),
        Row(children:[
          Expanded(child:Text((data['topicCount']??syllabusRows(data['topics']).length).toString()+' topics',style:theme.textTheme.bodySmall)),
          Text(published?'Published':'Draft',style:theme.textTheme.labelSmall?.copyWith(color:published?color.primary:color.onSurfaceVariant)),
        ]),
        if(completion!=null)...[
          const SizedBox(height:8),LinearProgressIndicator(value:completion),
          const SizedBox(height:4),Text((completion*100).round().toString()+'% taught',style:theme.textTheme.labelSmall),
        ],
      ]))));
  }
  Widget _missingCard(ClassSubject subject){
    final theme=Theme.of(context);
    return Card(margin:EdgeInsets.zero,elevation:0,child:ListTile(dense:true,
      leading:Icon(Icons.menu_book_outlined,color:theme.colorScheme.onSurfaceVariant,size:20),
      title:Text(subject.name,style:theme.textTheme.titleSmall),subtitle:const Text('No syllabus created',style:TextStyle(fontSize:11)),
      trailing:IconButton(tooltip:'Create syllabus',onPressed:busy?null:()=>_create(subject),icon:const Icon(Icons.add_circle_outline,size:21)),
      onTap:busy?null:()=>_create(subject)));
  }
  Widget _subjectLayout(List<Widget> cards)=>LayoutBuilder(builder:(context,constraints){
    final columns=constraints.maxWidth>=1100?3:constraints.maxWidth>=580?2:1;
    final width=(constraints.maxWidth-10*(columns-1))/columns;
    return Wrap(spacing:10,runSpacing:10,children:[for(final card in cards)SizedBox(width:width,child:card)]);
  });

  @override Widget build(BuildContext context){
    final theme=Theme.of(context),compact=MediaQuery.sizeOf(context).width<600;
    final published=plans.where((d)=>d.data()?['published']==true).length;
    bool matches(String name)=>name.toLowerCase().contains(_subjectSearch.trim().toLowerCase());
    final visible=plans.where((d)=>matches(_s(d.data()?['subject']))&&(_subjectStatus=='all'||_subjectStatus=='published'&&d.data()?['published']==true||_subjectStatus=='draft'&&d.data()?['published']!=true)).toList();
    final memberVisible=_memberItems.where((a)=>a['classId']==c&&matches(_s(a['subject']))).toList();
    final missing=editable&&classes.any((a)=>a.id==c&&a.active)?subjects.where((a)=>a.active&&!plans.any((d)=>d.id==a.id)&&matches(a.name)).toList():<ClassSubject>[];
    return Scaffold(appBar:AppBar(title:Text('Syllabus & Planning',style:TextStyle(fontSize:compact?18:22)),actions:[
      IconButton(tooltip:'Refresh syllabus',onPressed:busy?null:_load,icon:const Icon(Icons.refresh)),
    ]),body:SafeArea(child:Column(children:[
      if(busy)const LinearProgressIndicator(),
      Expanded(child:ListView(padding:EdgeInsets.all(compact?10:20),children:[
        Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1450),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Card(margin:EdgeInsets.zero,elevation:0,child:Padding(padding:const EdgeInsets.all(12),child:_planningToolbar(context))),
          if(error!=null)_notice(error!),
          if(!busy&&year==null&&years.isEmpty)_notice(admin?'Create an academic year first.':'No academic year available.'),
          if(!busy&&options.isEmpty)_notice('No class assigned to this account.'),
          const SizedBox(height:16),
          Row(children:[Expanded(child:Text('Subject syllabuses',style:theme.textTheme.titleLarge?.copyWith(fontSize:compact?18:21,fontWeight:FontWeight.w600))),
            if(admin)Text(plans.length.toString()+' plans · '+published.toString()+' published',style:theme.textTheme.labelSmall)]),
          const SizedBox(height:10),
          LayoutBuilder(builder:(context,constraints){
            final search=TextField(style:theme.textTheme.bodySmall,onChanged:(v)=>setState(()=>_subjectSearch=v),decoration:InputDecoration(
              prefixIcon:const Icon(Icons.search,size:19),hintText:'Search subjects',isDense:true,
              border:OutlineInputBorder(borderRadius:BorderRadius.circular(9)),contentPadding:const EdgeInsets.symmetric(vertical:10)));
            final filter=DropdownButtonFormField<String>(key:ValueKey(_subjectStatus),initialValue:_subjectStatus,isExpanded:true,style:theme.textTheme.bodySmall,
              decoration:InputDecoration(isDense:true,labelText:'Status',contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:10),border:OutlineInputBorder(borderRadius:BorderRadius.circular(9))),
              items:const [DropdownMenuItem(value:'all',child:Text('All plans')),DropdownMenuItem(value:'published',child:Text('Published')),DropdownMenuItem(value:'draft',child:Text('Draft')),DropdownMenuItem(value:'missing',child:Text('Missing'))],
              onChanged:(v)=>setState(()=>_subjectStatus=v??'all'));
            if(!admin)return search;
            if(constraints.maxWidth<320)return Column(children:[search,const SizedBox(height:8),filter]);
            return Row(children:[Expanded(flex:2,child:search),const SizedBox(width:8),Expanded(child:filter)]);
          }),
          const SizedBox(height:10),
          if(!busy&&visible.isEmpty&&memberVisible.isEmpty&&_subjectStatus!='missing')Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text('No syllabus plans match this selection.',style:theme.textTheme.bodySmall)),
          if(_subjectStatus!='missing')_subjectLayout([for(final d in visible)_subjectCard(d),for(final a in memberVisible)_subjectCardData({...a,'published':true},(a['completion'] as num).toDouble(),()=>_openMember(a))]),
          if((_subjectStatus=='all'||_subjectStatus=='missing')&&missing.isNotEmpty)...[
            const SizedBox(height:16),
            Text('Create subject plans · '+missing.length.toString(),style:theme.textTheme.titleMedium),
            const SizedBox(height:8),_subjectLayout([for(final subject in missing)_missingCard(subject)]),
          ],
          if(editable&&subjects.isEmpty)_notice('Add subjects in Classes & sections first.'),
          if(!busy&&_subjectStatus=='missing'&&missing.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No missing subjects match this selection.')),
        ]))),
      ])),
    ])));
  }
}

class _YearDialog extends StatefulWidget{
  const _YearDialog({this.initial,this.tenant=false});final SyllabusData? initial;final bool tenant;
  @override State<_YearDialog> createState()=>_YearDialogState();
}
class _YearDialogState extends State<_YearDialog>{
  late final title=TextEditingController(text:_s(widget.initial?['title']));
  late final start=TextEditingController(text:_s(widget.initial?['start']));
  late final end=TextEditingController(text:_s(widget.initial?['end']));
  late final terms=TextEditingController(text:(widget.initial?['terms'] as List? ?? []).join('\n'));
  late String status=_s(widget.initial?['status']).isEmpty?'planning':_s(widget.initial?['status']);
  String? error;
  @override void dispose(){for(final c in [title,start,end,terms]){c.dispose();}super.dispose();}
  Future<void> _date(TextEditingController c)async{
    final d=await showDatePicker(context:context,initialDate:DateTime.tryParse(c.text)??DateTime.now(),firstDate:DateTime(2000),lastDate:DateTime(2100));
    if(d!=null&&mounted)setState(()=>c.text=syllabusDate(d));
  }
  Future<void> _save()async{
    final a=DateTime.tryParse(start.text),b=DateTime.tryParse(end.text);
    final list=terms.text.split('\n').map((v)=>v.trim()).where((v)=>v.isNotEmpty).toSet().toList();
    if(title.text.trim().isEmpty||title.text.length>80||a==null||b==null||!b.isAfter(a)||list.length>20||list.any((v)=>v.length>80)){
      setState(()=>error='Enter a title, valid dates and up to 20 terms.');return;
    }
    if(status=='archived'){
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Archive academic year?'),content:const Text('This permanently locks the year, curriculum and progress.'),actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Archive'))]));
      if(ok!=true||!mounted)return;
    }
    if(mounted)Navigator.pop(context,{'title':title.text.trim(),'start':syllabusDate(a),'end':syllabusDate(b),'terms':list,'status':status});
  }
  @override Widget build(BuildContext context)=>AlertDialog(scrollable:true,title:const Text('Academic year'),content:SizedBox(width:420,child:Column(mainAxisSize:MainAxisSize.min,children:[
    _field(title,'Year name (e.g. 2026–2027)'),
    for(final pair in [(start,'Start date'),(end,'End date')])Padding(padding:const EdgeInsets.only(bottom:10),child:TextField(controller:pair.$1,readOnly:true,onTap:()=>_date(pair.$1),decoration:InputDecoration(labelText:pair.$2,suffixIcon:const Icon(Icons.calendar_today)))),
    _field(terms,'Terms (one per line)',lines:4),
    DropdownButtonFormField<String>(initialValue:status,decoration:const InputDecoration(labelText:'Status'),items:[for(final v in (widget.tenant?['planning','active']:['planning','active','archived']))DropdownMenuItem(value:v,child:Text(v))],onChanged:(v)=>setState(()=>status=v!)),
    if(error!=null)Text(error!),
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:_save,child:const Text('Save year'))]);
}
class _PlanEditor extends StatefulWidget{
  const _PlanEditor({required this.repo,required this.ref,required this.base,required this.year,required this.years});
  final SyllabusRepository repo;final DocumentReference<SyllabusData> ref;
  final SyllabusData base,year;final List<SyllabusRecord> years;
  @override State<_PlanEditor> createState()=>_PlanEditorState();
}
class _PlanEditorState extends State<_PlanEditor>{
  late final book=TextEditingController(text:_s(widget.base['book']));
  late List<SyllabusData> topics=syllabusRows(widget.base['topics']);
  bool busy=false;String? error;
  @override void dispose(){book.dispose();super.dispose();}
  Future<void> _topic([int? i])async{
    final value=await showDialog<SyllabusData>(context:context,builder:(_)=>_TopicDialog(initial:i==null?null:topics[i],year:widget.year));
    if(value!=null&&mounted)setState((){
      if(i==null){topics.add({...value,'id':widget.repo.newId()});}
      else{topics[i]={...value,'id':topics[i]['id']};}
    });
  }
  Future<void> _copy()async{
    final y=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('Copy from previous year'),children:[
      for(final d in widget.years.where((d)=>d.id!=widget.base['yearId']))SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,d.id),child:Text(_s(d.data()?['title']))),
    ]));
    if(y==null||!mounted)return;setState(()=>busy=true);
    try{
      final d=(await widget.repo.get(widget.repo.plans(_s(widget.base['classId']),y).doc(_s(widget.base['subjectId'])))).data();
      if(d==null)throw StateError('No previous syllabus for this subject.');
      if(mounted)setState((){book.text=_s(d['book']);topics=syllabusCopyTopics(d['topics']);error=null;});
    }catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _generateAi()async{
    if(busy||topics.length>=100)return;
    final result=await Navigator.push<List<SyllabusData>>(context,MaterialPageRoute(builder:(_)=>AiSyllabusPage(
      base:widget.base,year:widget.year,existing:topics.map((t)=>Map<String,dynamic>.from(t)).toList())));
    if(result==null||!mounted)return;
    if(topics.length+result.length>100){setState(()=>error='The syllabus would exceed 100 topics.');return;}
    setState(()=>topics.addAll(result.map((t)=>{...t,'id':widget.repo.newId()})));
  }
  Future<void> _importExcel()async{
    if(busy)return;
    setState(()=>busy=true);
    try{
      final selected=await FilePicker.platform.pickFiles(type:FileType.custom,allowedExtensions:['xlsx'],withData:true);
      if(selected==null||!mounted)return;
      final bytes=selected.files.single.bytes;
      if(bytes==null)throw StateError('Cannot read the workbook.');
      final rows=parseSyllabusWorkbook(bytes,widget.year);
      if(topics.length+rows.length>100)throw StateError('Import would exceed 100 topics. Remove existing draft topics first.');
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,title:Text('Append '+rows.length.toString()+' topics?'),content:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Review the imported topics. Nothing is published or saved until you save this draft.'),
        for(final row in rows)ListTile(title:Text(_s(row['chapter'])+' — '+_s(row['topic'])),subtitle:Text(_s(row['periods'])+' periods · '+_s(row['term'])+' '+_s(row['due']))),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Append topics'))]));
      if(ok==true&&mounted)setState(()=>topics.addAll(rows.map((r)=>{...r,'id':widget.repo.newId()})));
    }catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _template()async{
    try{await FilePicker.platform.saveFile(dialogTitle:'Save syllabus template',fileName:'syllabus-template.xlsx',bytes:syllabusImportTemplate());}
    catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
  }
  Future<void> _save(bool publish)async{
    if(topics.isEmpty||topics.length>100||book.text.length>200){setState(()=>error='Add 1–100 topics and a textbook name up to 200 characters.');return;}
    if(publish){
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Publish syllabus?'),content:const Text('Teachers and parents can view it. Future changes require an approved revision. Previous assessment coverage remains unchanged.'),actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Publish'))]));
      if(ok!=true||!mounted)return;
    }
    setState((){busy=true;error=null;});
    try{
      await widget.repo.save(widget.ref,{for(final k in ['classId','yearId','subjectId','subject','className'])k:widget.base[k],
        'book':book.text.trim(),'topics':topics,'published':publish},expectedUpdatedAt:widget.base['updatedAt']);
      if(mounted)Navigator.pop(context,true);
    }catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(_s(widget.base['subject'])+' syllabus')),body:SafeArea(child:ListView(padding:const EdgeInsets.all(16),children:[
    if(busy)const LinearProgressIndicator(),
    Text(_s(widget.base['className'])+' · '+_s(widget.year['title'])),
    const SizedBox(height:10),_field(book,'Textbook / reference'),
    Card(margin:EdgeInsets.zero,elevation:0,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('Build curriculum',style:Theme.of(context).textTheme.titleSmall),
      const SizedBox(height:8),
      Wrap(spacing:6,runSpacing:4,children:[
        FilledButton.tonalIcon(onPressed:widget.repo.tenant!=null||busy||topics.length>=100?null:_generateAi,icon:const Icon(Icons.auto_awesome,size:17),label:const Text('Generate with AI')),
        OutlinedButton.icon(onPressed:busy?null:_importExcel,icon:const Icon(Icons.upload_file,size:17),label:const Text('Import Excel')),
        PopupMenuButton<String>(tooltip:'More curriculum actions',enabled:!busy,onSelected:(v){if(v=='template')_template();if(v=='copy')_copy();},
          itemBuilder:(_)=>[const PopupMenuItem(value:'template',child:Text('Download Excel template')),if(topics.isEmpty&&widget.years.length>1)const PopupMenuItem(value:'copy',child:Text('Copy previous year'))]),
      ]),
    ]))),
    const SizedBox(height:10),
    Text('Chapters & topics ('+topics.length.toString()+')',style:Theme.of(context).textTheme.titleMedium),
    for(var i=0;i<topics.length;i++)Card(child:ListTile(title:Text(_s(topics[i]['chapter'])+' — '+_s(topics[i]['topic'])),subtitle:Text(_s(topics[i]['periods'])+' periods · '+_s(topics[i]['due'])),onTap:busy?null:()=>_topic(i),trailing:IconButton(onPressed:busy?null:()=>setState(()=>topics.removeAt(i)),icon:const Icon(Icons.delete_outline)))),
    OutlinedButton.icon(onPressed:busy||topics.length>=100?null:()=>_topic(),icon:const Icon(Icons.add),label:const Text('Add chapter / topic')),
    if(error!=null)_notice(error!),
    Wrap(spacing:8,runSpacing:8,children:[
      OutlinedButton(onPressed:busy?null:()=>_save(false),child:const Text('Save draft')),
      FilledButton(onPressed:busy?null:()=>_save(true),child:const Text('Publish syllabus')),
    ]),
  ])));
}
class _TopicDialog extends StatefulWidget{
  const _TopicDialog({this.initial,required this.year});
  final SyllabusData? initial;final SyllabusData year;
  @override State<_TopicDialog> createState()=>_TopicDialogState();
}
class _TopicDialogState extends State<_TopicDialog>{
  late final fields={for(final k in ['chapter','topic','pages','objective','periods','due'])k:TextEditingController(text:_s(widget.initial?[k]??(k=='periods'?1:'')))};
  late String term=_s(widget.initial?['term']);
  String? error;
  @override void dispose(){for(final c in fields.values)c.dispose();super.dispose();}
  void _save(){
    final n=int.tryParse(fields['periods']!.text),d=fields['due']!.text.trim();
    if(fields['chapter']!.text.trim().isEmpty||fields['topic']!.text.trim().isEmpty||fields.values.any((c)=>c.text.length>500)||n==null||n<1||n>300||
      (d.isNotEmpty&&(DateTime.tryParse(d)==null||d.compareTo(_s(widget.year['start']))<0||d.compareTo(_s(widget.year['end']))>0))){
      setState(()=>error='Enter chapter, topic, 1–300 periods and a planned date within the year (YYYY-MM-DD).');return;
    }
    Navigator.pop(context,{for(final e in fields.entries)e.key:e.value.text.trim(),'periods':n,'term':term});
  }
  @override Widget build(BuildContext context)=>AlertDialog(scrollable:true,title:const Text('Chapter / topic'),content:SizedBox(width:420,child:Column(mainAxisSize:MainAxisSize.min,children:[
    for(final e in const {'chapter':'Chapter / unit','topic':'Topic','pages':'Textbook pages','objective':'Learning objectives','periods':'Teaching periods','due':'Planned completion (YYYY-MM-DD)'}.entries)_field(fields[e.key]!,e.value,lines:e.key=='objective'?2:1),
    DropdownButtonFormField<String>(initialValue:(widget.year['terms'] as List? ?? []).contains(term)?term:'',decoration:const InputDecoration(labelText:'Term'),items:[const DropdownMenuItem(value:'',child:Text('Not assigned')),for(final t in (widget.year['terms'] as List? ?? []).whereType<String>().toSet())DropdownMenuItem(value:t,child:Text(t))],onChanged:(v)=>setState(()=>term=v??'')),
    if(error!=null)Text(error!),
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:_save,child:const Text('Save topic'))]);
}
class _PlanPage extends StatefulWidget{
  const _PlanPage({this.repo,this.record,required this.year,required this.years,required this.admin,required this.teacher,required this.role,required this.staffId,required this.studentId,this.member,this.assignmentId='',this.memberSummary=const {}});
  final SyllabusRepository? repo;final SyllabusRecord? record;
  final TenantTeacherSyllabus? member;
  final String assignmentId;
  final SyllabusData memberSummary;
  final SyllabusData year;final List<SyllabusRecord> years;final bool admin,teacher;
  final String role,staffId,studentId;
  @override State<_PlanPage> createState()=>_PlanPageState();
}
class _PlanPageState extends State<_PlanPage>{
  SyllabusData? _detail;
  bool get scoped=>widget.member!=null;
  SyllabusData get plan=>scoped?(_detail==null?{...widget.memberSummary,'published':true}:TenantTeacherSyllabus.map(_detail!['plan'])):widget.record!.data()!;
  String get _memberYear=>_s(widget.year['id']);
  String? _memberProgressVersion;
  List<SyllabusData> _memberRows(String key)=>_detail==null?[]:TenantTeacherSyllabus.rows(_detail![key]);
  Future<void> _reloadMember()async{
    final member=widget.member!;
    final result=await member.detail(_memberYear,widget.assignmentId);
    if(!mounted)return;
    final p=TenantTeacherSyllabus.map(result['progress']);
    _detail=result;done=(p['completed'] as List).cast<String>().toSet();partial=syllabusPartial(p['partial']);
    note.text=_s(p['note']);_memberProgressVersion=p['updatedAt'] as String?;ready=true;
  }
  List<SyllabusData> get topics=>syllabusRows(plan['topics']);
  bool get published=>plan['published']==true;
  bool get open=>widget.year['status']!='archived'&&(!scoped||ready);
  bool get progressAccess=>widget.admin||widget.teacher;
  final note=TextEditingController();Set<String> done={};
  Map<String,int> partial={};Timestamp? progressVersion;
  List<SyllabusRecord> progressHistory=[];
  List<SyllabusRecord> assessments=[],lessons=[],revisions=[];
  List<SyllabusData> linked=[];List<String> assessmentWarnings=[];
  bool busy=false,ready=false;String? error;
  @override void initState(){super.initState();if(published)_load();}
  @override void dispose(){note.dispose();super.dispose();}
  Future<void> _run(Future<void> Function() f)async{
    if(busy)return;setState((){busy=true;error=null;});
    try{await f();}catch(e){if(mounted)setState(()=>error=schoolErrorMessage(e));}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _load()=>_run(()async{
    if(scoped){ready=false;_detail=null;await _reloadMember();return;}
    if(progressAccess){
      final d=(await widget.repo!.get(widget.record!.reference.collection('progress').doc('current'))).data();
      if(!mounted)return;
      done=(d?['completed'] as List? ?? []).whereType<String>().toSet();note.text=_s(d?['note']);
      progressVersion=d?['updatedAt'] as Timestamp?;partial=syllabusPartial(d?['partial']);ready=true;
      progressHistory=(await widget.repo!.list(widget.record!.reference.collection('progress_history').orderBy('createdAt',descending:true).limit(50))).toList();
      lessons=(await widget.repo!.list(widget.record!.reference.collection('lessons'))).toList();
      lessons.sort((a,b)=>_s(b.data()?['date']).compareTo(_s(a.data()?['date'])));
      revisions=(await widget.repo!.list(widget.record!.reference.collection('revisions'))).toList();
    }
    assessments=(await widget.repo!.list(widget.record!.reference.collection('assessments'))).toList();
    assessments.sort((a,b)=>_s(a.data()?['date']).compareTo(_s(b.data()?['date'])));
    final result=await widget.repo!.linkedAssessments(plan,widget.year,role:widget.role,staffId:widget.staffId,studentId:widget.studentId);
    linked=result.$1;assessmentWarnings=result.$2;
  });
  Future<void> _edit()async{
    final saved=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>_PlanEditor(repo:widget.repo!,ref:widget.record!.reference,base:plan,year:widget.year,years:widget.years)));
    if(saved==true&&mounted)Navigator.pop(context,true);
  }
  Widget _topic(SyllabusData t)=>Card(child:ListTile(title:Text(_s(t['chapter'])+' — '+_s(t['topic'])),subtitle:Text([
    _s(t['term']),if(_s(t['due']).isNotEmpty)'Due '+_s(t['due']),_s(t['periods'])+' periods',
    if(_s(t['pages']).isNotEmpty)'Pages '+_s(t['pages']),_s(t['objective'])
  ].where((v)=>v.isNotEmpty).join(' · '))));
  Future<void> _lesson()async{
    final date=TextEditingController(text:syllabusDate(DateTime.now()));
    final periods=TextEditingController(text:'1'),notes=TextEditingController();
    String? topicId;String? problem;
    final value=await showDialog<SyllabusData>(context:context,builder:(ctx)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
      scrollable:true,title:const Text('Record teaching lesson'),content:Column(mainAxisSize:MainAxisSize.min,children:[
        _field(date,'Lesson date (YYYY-MM-DD)'),_field(periods,'Periods taught'),_field(notes,'Lesson notes',lines:3),
        DropdownButtonFormField<String>(initialValue:topicId,isExpanded:true,decoration:const InputDecoration(labelText:'Topic'),
          items:[for(final t in topics)DropdownMenuItem(value:_s(t['id']),child:Text(_s(t['topic']),overflow:TextOverflow.ellipsis))],onChanged:(v)=>update(()=>topicId=v)),
        if(problem!=null)Text(problem!),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:(){
          final d=date.text.trim(),n=int.tryParse(periods.text);
          if(topicId==null||DateTime.tryParse(d)==null||d.compareTo(_s(widget.year['start']))<0||d.compareTo(_s(widget.year['end']))>0||d.compareTo(syllabusDate(DateTime.now()))>0||n==null||n<1||n>20||notes.text.length>2000){
            update(()=>problem='Choose a topic, date in this academic year up to today, 1–20 periods and notes up to 2000 characters.');return;
          }
          final t=topics.firstWhere((t)=>t['id']==topicId);
          Navigator.pop(ctx,{'date':d,'periods':n,'topicId':topicId,'topic':_s(t['chapter'])+' — '+_s(t['topic']),'notes':notes.text.trim()});
        },child:const Text('Save lesson'))])));
    date.dispose();periods.dispose();notes.dispose();
    if(value!=null&&mounted)await _run(()async{
      if(scoped){await widget.member!.write('academicLogLesson',_memberYear,widget.assignmentId,value:value);await _reloadMember();return;}
      await widget.repo!.logLesson(widget.record!.reference,value);
      lessons=(await widget.repo!.list(widget.record!.reference.collection('lessons'))).toList();
      lessons.sort((a,b)=>_s(b.data()?['date']).compareTo(_s(a.data()?['date'])));
    });
  }
  Future<void> _revise()async{
    // Propose changes to existing topics without changing their stable IDs.
    // An approved change updates the curriculum; prior coverage stays intact.
    final reason=TextEditingController();
    String? id;
    final selected=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
      title:const Text('Propose syllabus revision'),content:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(initialValue:id,isExpanded:true,decoration:const InputDecoration(labelText:'Topic to revise'),
          items:[for(final t in topics)DropdownMenuItem(value:_s(t['id']),child:Text(_s(t['topic']),overflow:TextOverflow.ellipsis))],onChanged:(v)=>update(()=>id=v)),
        TextField(controller:reason,maxLines:3,maxLength:2000,decoration:const InputDecoration(labelText:'Reason for change')),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:(){if(id!=null&&reason.text.trim().isNotEmpty)Navigator.pop(ctx,id);},child:const Text('Edit topic'))])));
    final why=reason.text.trim();reason.dispose();
    if(selected==null||!mounted)return;
    final old=topics.firstWhere((t)=>t['id']==selected);
    final changed=await showDialog<SyllabusData>(context:context,builder:(_)=>_TopicDialog(initial:old,year:widget.year));
    if(changed==null||!mounted)return;
    final next=topics.map((t)=>t['id']==selected?{...changed,'id':selected}:t).toList();
    await _run(()async{
      if(scoped){await widget.member!.write('academicProposeRevision',_memberYear,widget.assignmentId,value:{'after':next,'reason':why},expectedUpdatedAt:plan['updatedAt'] as String?);await _reloadMember();return;}
      await widget.repo!.proposeRevision(widget.record!.reference,plan,next,why);
      revisions=(await widget.repo!.list(widget.record!.reference.collection('revisions'))).toList();
    });
  }
  Future<void> _decide(SyllabusRecord proposal,bool approve)async{
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(approve?'Approve revision?':'Reject revision?'),
      content:const Text('The decision will be permanent. Existing examination coverage will not change.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));
    if(confirmed!=true||!mounted)return;
    await _run(()async{
      await widget.repo!.decideRevision(widget.record!.reference,proposal.id,approve);
      if(mounted)Navigator.pop(context,true);
    });
  }
  Widget _lessonRegister(){
    final display=scoped?_memberRows('lessons'):lessons.map((d)=>d.data()!).toList();
    final grouped=<String,List<SyllabusData>>{};
    for(final lesson in display){
      final date=DateTime.tryParse(_s(lesson['date']));
      final week=date==null?'Unknown':syllabusDate(date.subtract(Duration(days:date.weekday-1)));
      grouped.putIfAbsent(week,()=>[]).add(lesson);
    }
    final weeks=grouped.keys.toList()..sort((a,b)=>b.compareTo(a));
    return ListView(padding:const EdgeInsets.all(16),children:[
      if(published)OutlinedButton.icon(onPressed:busy||scoped&&!ready?null:()async{
        await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>DailyLessonPlanningPage(repo:widget.repo,plan:widget.record,year:widget.year,admin:widget.admin,member:widget.member,assignmentId:widget.assignmentId,memberPlan:plan)));
        if(mounted)await _load();
      },icon:const Icon(Icons.event_note),label:const Text('Daily lesson planning')),
      if(published&&open)FilledButton.icon(onPressed:busy?null:_lesson,icon:const Icon(Icons.add),label:const Text('Record lesson')),
      if(display.isEmpty)_notice('No lessons recorded.'),
      for(final week in weeks)Card(child:ExpansionTile(initiallyExpanded:true,title:Text('Week of '+week),
        subtitle:Text(grouped[week]!.fold<int>(0,(n,d)=>n+(d['periods'] as int? ?? 0)).toString()+' periods taught'),
        children:[for(final d in grouped[week]!)ListTile(title:Text(_s(d['topic'])),
          subtitle:Text(_s(d['date'])+' · '+_s(d['periods'])+' periods\n'+_s(d['notes']))) ])),
    ]);
  }
  Widget _revisionRegister()=>ListView(padding:const EdgeInsets.all(16),children:[
    if(published&&open)FilledButton.icon(onPressed:busy?null:_revise,icon:const Icon(Icons.edit_note),label:const Text('Propose topic revision')),
    if(scoped&&_memberRows('revisions').isEmpty||!scoped&&revisions.isEmpty)_notice('No revisions proposed.'),
    if(scoped)for(final d in _memberRows('revisions'))Card(child:ListTile(title:Text(_s(d['reason'])),subtitle:Text(_s(d['status'])))),
    for(final d in revisions)Card(child:ExpansionTile(title:Text(_s(d.data()?['reason'])),subtitle:Text(_s(d.data()?['status'])),children:[
      const ListTile(title:Text('Previous curriculum')),
      for(final t in syllabusRows(d.data()?['before']))_topic(t),
      const ListTile(title:Text('Proposed curriculum')),
      for(final t in syllabusRows(d.data()?['after']))_topic(t),
      if(widget.admin&&open&&d.data()?['status']=='pending')Wrap(spacing:8,children:[
        OutlinedButton(onPressed:busy?null:()=>_decide(d,false),child:const Text('Reject')),
        FilledButton(onPressed:busy?null:()=>_decide(d,true),child:const Text('Approve')),
      ]),
    ])),
  ]);
  Future<void> _printSyllabus()async{
    await _run(()async{
      final tenant=widget.repo!.tenant;
      RegisteredPrintIdentity? branding;Uint8List? logo;
      if(tenant!=null){final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(verified.uid!=tenant.uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
      final bytes=await AcademicPrintDocuments.syllabus(plan,widget.year,branding:branding,registeredLogo:logo);
      if(mounted)await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Syllabus - '+_s(plan['subject']))));
    });
  }
  Widget _teachingPlan(BuildContext context){
    final groups=<String,List<SyllabusData>>{};
    for(final t in topics){
      final due=_s(t['due']);
      final month=due.length>=7?due.substring(0,7):'Unscheduled';
      groups.putIfAbsent(month,()=>[]).add(t);
    }
    final months=groups.keys.toList()..sort();
    final today=syllabusDate(DateTime.now());
    return ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Monthly teaching plan',style:TextStyle(fontWeight:FontWeight.bold)),
      if(!scoped&&(widget.repo!.tenant==null||SchoolTenantScope.timetableEnabled)&&progressAccess)OutlinedButton.icon(onPressed:busy?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SyllabusCapacityPage(repo:widget.repo!,plan:plan,year:widget.year,done:done,partial:partial,linked:linked,admin:widget.admin,staffId:widget.staffId))),icon:const Icon(Icons.calculate_outlined),label:const Text('Teaching capacity')),
      const SizedBox(height:8),
      for(final month in months)Card(child:ExpansionTile(
        initiallyExpanded:true,
        title:Text(month),
        subtitle:Text(groups[month]!.fold<int>(0,(n,t)=>n+(t['periods'] as int? ?? 1)).toString()+' planned periods'),
        children:[for(final t in groups[month]!)ListTile(
          title:Text(_s(t['chapter'])+' — '+_s(t['topic'])),
          subtitle:Text([_s(t['term']),_s(t['due']),_s(t['periods'])+' periods'].where((v)=>v.isNotEmpty).join(' · ')),
          trailing:progressAccess&&ready?Text(done.contains(t['id'])?'Completed':
            _s(t['due']).isNotEmpty&&_s(t['due']).compareTo(today)<0?'Overdue':'Planned'):null,
        )],
      )),
    ]);
  }
  @override Widget build(BuildContext context)=>DefaultTabController(length:progressAccess?6:3,animationDuration:schoolTabDuration,child:Scaffold(
    appBar:AppBar(title:Text(_s(plan['subject'])),bottom:TabBar(isScrollable:true,tabs:[const Tab(text:'Curriculum'),const Tab(text:'Teaching plan'),const Tab(text:'Assessments'),if(progressAccess)...[const Tab(text:'Teaching progress'),const Tab(text:'Lessons'),const Tab(text:'Revisions')]]),actions:[
      if(!scoped)IconButton(tooltip:'Print syllabus',onPressed:busy?null:_printSyllabus,icon:const Icon(Icons.print_outlined)),
      if(widget.admin&&!published&&open)IconButton(tooltip:'Edit draft',onPressed:busy?null:_edit,icon:const Icon(Icons.edit)),
    ]),
    body:SafeArea(child:Column(children:[
      if(busy)const LinearProgressIndicator(),
      if(error!=null)Padding(padding:const EdgeInsets.all(8),child:Row(children:[Expanded(child:Text(error!)),TextButton(onPressed:busy?null:_load,child:const Text('Retry'))])),
      Expanded(child:TabBarView(physics:const SchoolTabPhysics(),children:[
        ListView(padding:const EdgeInsets.all(16),children:[
          Text(_s(plan['className'])+' · '+_s(widget.year['title'])+' · '+(published?'Published':'Draft')),
          if(_s(plan['book']).isNotEmpty)Text('Textbook: '+_s(plan['book'])),
          if(!scoped&&(widget.repo!.tenant==null||SchoolTenantScope.performanceEnabled)&&published&&progressAccess)OutlinedButton.icon(onPressed:busy?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>TopicPerformancePage(repo:widget.repo!,plan:widget.record!,year:widget.year))),icon:const Icon(Icons.analytics_outlined),label:const Text('Topic performance')),
          if(!scoped&&widget.repo!.tenant==null&&published)OutlinedButton.icon(onPressed:busy?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>LearningResourcesPage(repo:widget.repo!,plan:widget.record!,canEdit:widget.admin&&open))),icon:const Icon(Icons.folder_open),label:const Text('Learning resources')),
          if(plan['lastRevisionId']!=null)Text('Curriculum revised: '+(plan['updatedAt'] is Timestamp?syllabusDate((plan['updatedAt'] as Timestamp).toDate()):'Updated')),
          for(final t in topics)_topic(t),
        ]),
        _teachingPlan(context),
        ListView(padding:const EdgeInsets.all(16),children:[
          if(!published)_notice('Publish the curriculum before selecting its coverage in Examinations.'),
          Text(scoped?'Linked assessment history is not yet available in school syllabus access.':'Create assessments in Examinations or the teacher classwork section. Their original records appear here automatically.'),
          if(published)TextButton.icon(onPressed:busy?null:_load,icon:const Icon(Icons.refresh),label:const Text('Refresh assessments')),
          for(final warning in assessmentWarnings)_notice(warning),
          if(!scoped&&linked.isEmpty&&published&&!busy)_notice('No matching published assessments found.'),
          for(final a in linked)Card(child:ExpansionTile(title:Text(_s(a['title'])),subtitle:Text((_kinds[a['kind']]??'Assessment')+' · '+_s(a['date'])+' · '+_s(a['status'])),children:[ListTile(title:Text(_s(a['coverage']).isEmpty?'No syllabus coverage attached':_s(a['coverage'])),subtitle:Text('Original ID: '+_s(a['id'])))])),
          if(assessments.isNotEmpty)const Text('Historical coverage plans (read only)'),
          for(final a in assessments)Card(child:ExpansionTile(title:Text(_s(a.data()?['title'])),subtitle:Text((_kinds[a.data()?['kind']]??'Assessment')+' · '+_s(a.data()?['date'])),children:[for(final t in syllabusRows(a.data()?['topics']))_topic(t)])),

        ]),
        if(progressAccess)ListView(padding:const EdgeInsets.all(16),children:[
          if(!published)_notice('Publish the syllabus before recording progress.')
          else if(!ready)_notice('Progress has not loaded yet.')
          else ...[
            Text((syllabusCompletion(topics,done,partial:partial)*100).round().toString()+'% complete · weighted by teaching periods'),
            const SizedBox(height:8),LinearProgressIndicator(value:syllabusCompletion(topics,done,partial:partial)),
            for(final t in topics)Card(child:Column(children:[
              CheckboxListTile(value:done.contains(t['id']),title:Text(_s(t['chapter'])+' — '+_s(t['topic'])),
                subtitle:Text(_s(t['periods'])+' periods'),onChanged:!open||busy?null:(v)=>setState((){
                  final id=_s(t['id']);if(v==true){done.add(id);}else{done.remove(id);}partial.remove(id);
                })),
              if(!done.contains(t['id']))Row(children:[
                Expanded(child:Slider(value:(partial[_s(t['id'])]??0).toDouble(),min:0,max:100,divisions:20,
                  label:(partial[_s(t['id'])]??0).toString()+'%',
                  onChanged:!open||busy?null:(v)=>setState((){final id=_s(t['id']);if(v==100){done.add(id);partial.remove(id);}else{partial[id]=v.round();}}))),
                Padding(padding:const EdgeInsets.only(right:12),child:Text((partial[_s(t['id'])]??0).toString()+'%')),
              ]),
            ])),
            TextField(controller:note,enabled:open&&!busy,maxLength:2000,maxLines:3,decoration:const InputDecoration(labelText:'Teaching notes / proposed changes')),
            FilledButton(onPressed:!open||busy?null:()=>_run(()async{
              if(scoped){await widget.member!.write('academicSaveProgress',_memberYear,widget.assignmentId,value:{'completed':done.toList(),'partial':partial,'note':note.text.trim()},expectedUpdatedAt:_memberProgressVersion);await _reloadMember();return;}
              progressVersion=await widget.repo!.saveProgress(widget.record!.reference,{'completed':done.toList(),'partial':partial,'note':note.text.trim()},progressVersion);
              progressHistory=(await widget.repo!.list(widget.record!.reference.collection('progress_history').orderBy('createdAt',descending:true).limit(50))).toList();
              if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Teaching progress saved.')));
            }),child:const Text('Save progress')),
            TextButton.icon(onPressed:busy?null:_load,icon:const Icon(Icons.refresh),label:const Text('Reload progress (discard unsaved changes)')),
            ExpansionTile(title:const Text('Recent progress history'),children:[if(scoped)for(final d in _memberRows('progressHistory'))ListTile(title:Text(_s(d['createdAt'])),subtitle:Text('Updated by '+_s(d['createdBy'])+' · '+_s(d['completedCount'])+' completed topics')),for(final d in progressHistory)ListTile(title:Text(syllabusDate((d.data()?['createdAt'] as Timestamp).toDate())),subtitle:Text('Updated by '+_s(d.data()?['createdBy'])+' · '+((d.data()?['after'] as Map?)?['completed'] as List? ?? []).length.toString()+' completed topics'))]),
          ],
        ]),
        if(progressAccess)_lessonRegister(),
        if(progressAccess)_revisionRegister(),
      ])),
    ]))));
}
class _ParentSyllabusHistory extends StatefulWidget{
  const _ParentSyllabusHistory({required this.repo,required this.studentId});
  final SyllabusRepository repo;final String studentId;
  @override State<_ParentSyllabusHistory> createState()=>_ParentSyllabusHistoryState();
}
class _ParentSyllabusHistoryState extends State<_ParentSyllabusHistory>{
  late final future=widget.repo!.list(widget.repo!.db.collection('parent_syllabus_history').doc(widget.studentId).collection('items'));
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Previous enrollment syllabuses')),
    body:FutureBuilder(future:future,builder:(context,snapshot){
      if(snapshot.hasError)return Center(child:Text(schoolErrorMessage(snapshot.error!)));
      if(!snapshot.hasData)return const Center(child:CircularProgressIndicator());
      final docs=snapshot.data!;
      if(docs.isEmpty)return const Center(child:Text('No syllabus snapshots from previous promotions.'));
      return ListView(padding:const EdgeInsets.all(16),children:[
        for(final doc in docs)Card(child:ExpansionTile(title:Text(_s(doc.data()['subject'])),
          subtitle:Text(_s(doc.data()['className'])+' · '+_s(doc.data()['yearTitle'])),
          children:[for(final t in syllabusRows(doc.data()['topics']))ListTile(title:Text(_s(t['chapter'])+' — '+_s(t['topic'])),subtitle:Text(_s(t['objective']))) ])),
      ]);
    }));
}
