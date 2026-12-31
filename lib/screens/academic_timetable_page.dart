import 'package:flutter/material.dart';
import 'dart:typed_data';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import '../data/syllabus_repository.dart';
import '../data/staff_repository.dart';
import '../data/academic_timetable_repository.dart';
import '../data/school_errors.dart';
import '../data/timetable_generator.dart';
import 'timetable_generation_page.dart';
import '../data/academic_print_documents.dart';
import 'school_print_wizard.dart';
import 'timetable_grid_view.dart';
import 'teacher_substitution_page.dart';
import '../data/tenant_teacher_timetable.dart';
import 'tenant_timetable_session.dart';

const _days=['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
class AcademicTimetablePage extends StatefulWidget{
  const AcademicTimetablePage({super.key,required this.yearId,required this.year,required this.role,this.staffId='',this.classId='',this.teacherName='',this.tenant,this.member});
  final TenantTeacherTimetable? member;
  final SchoolTenantScope? tenant;
  final String yearId,role,staffId,classId,teacherName;final SyllabusData year;
  @override State<AcademicTimetablePage> createState()=>_AcademicTimetablePageState();
}
class _AcademicTimetablePageState extends State<AcademicTimetablePage>{
  late final repo=SyllabusRepository(tenant:widget.tenant);
  late final timetable=AcademicTimetableRepository(repo);
  bool get admin=>widget.member==null&&(widget.role=='owner'||widget.role=='principal');
  bool get editable=>admin&&widget.year['status']!='archived';
  bool busy=false;String? error;
  List<SyllabusRecord> rows=[];
  TeacherTimetableData? _memberData;
  SyllabusData get _year=>_memberData?.year??widget.year;
  String get _yearId=>_memberData?.yearId??widget.yearId;
  List<SyllabusData> get _displayRows=>widget.member!=null?(_memberData?.items??[]):_gridRows(rows);
  Widget _guard(Widget child){final member=widget.member;return member==null?child:TenantTimetableSession(member:member,child:child);}
  TimetableSchedule? schedule;
  List<TimetableSchedule> archived=[];
  bool get daily=>schedule?.daily==true;
  bool get canCreate=>editable&&(schedule==null||schedule?.id=='legacy'&&rows.isEmpty);
  List<TeacherAssignment> assignments=[];
  Map<String,StaffMember> staff={};
  String _classFilter='',_teacherFilter='';
  bool _grid=true;
  Map<String,String> _names(List<SyllabusData> records)=>{for(final d in records)syllabusText(d['staffId']):_teacherLabel(syllabusText(d['staffId']))};
  List<SyllabusData> _gridRows(List<SyllabusRecord> records)=>[for(final d in records){...d.data()!,'_recordId':d.id}];
  String _pdfTeacherName(String id)=>widget.role=='teacher'&&id==widget.staffId&&widget.teacherName.isNotEmpty?widget.teacherName:_teacherName(id);
  String _teacherName(String id){final member=staff[id];return member==null||member.fullName.trim().isEmpty?id:member.fullName;}
  String _teacherLabel(String id){if(widget.role=='teacher'&&id==widget.staffId&&widget.teacherName.isNotEmpty)return widget.teacherName+' · '+id;final member=staff[id];return member==null||member.fullName.trim().isEmpty?id:member.fullName+' · '+member.staffNo;}
  @override void initState(){super.initState();_run(_load);}
  Future<void> _load()async{
    final member=widget.member;
    if(member!=null){
      _memberData=null;schedule=null;
      if(widget.role!='teacher'||widget.staffId!=member.staffId)throw StateError('No verified teaching assignment.');
      final loaded=await member.load();
      if(!mounted)return;
      _memberData=loaded;schedule=loaded.schedule;
      return;
    }
    if(widget.role=='teacher'&&widget.staffId.isEmpty||widget.role=='parent'&&widget.classId.isEmpty)throw StateError('No verified teaching or child class assignment.');
    rows=[];schedule=await timetable.active(widget.yearId);
    rows=await timetable.load(widget.yearId,staffId:widget.role=='teacher'?widget.staffId:null,classId:widget.role=='parent'?widget.classId:null);
    if((await timetable.active(widget.yearId))?.id!=schedule?.id){rows=[];throw StateError('Timetable changed. Refresh.');}
    if(admin){
      archived=await timetable.archives(widget.yearId);
      final docs=await repo.list(repo.collection('staff'));
      staff={for(final d in docs)d.id:StaffMember.fromSnapshot(d)};
      if(editable){
        assignments=(await repo.list(repo.collection('teacher_assignments'))).map(TeacherAssignment.fromSnapshot)
          .where((a)=>a.active&&a.subjectId.isNotEmpty&&staff[a.staffId]?.active==true&&staff[a.staffId]?.isTeacher==true).toList()
          ..sort((a,b){final c=a.className.compareTo(b.className);return c!=0?c:a.subject.compareTo(b.subject);});
      }
    }
    if(!rows.any((d)=>d.data()?['classId']==_classFilter))_classFilter='';
    if(!rows.any((d)=>d.data()?['staffId']==_teacherFilter))_teacherFilter='';
  }
  Future<void> _run(Future<void> Function() f)async{
    if(busy)return;setState((){busy=true;error=null;});
    try{await f();}catch(e){if(mounted)setState((){error=schoolErrorMessage(e);if(widget.member!=null){_memberData=null;schedule=null;}});}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> _createSchedule()async{
    String mode='daily';final days=<int>{1,2,3,4,5,6};
    bool half=true;int friday=720;
    final choice=await showDialog<(String,Set<int>,int)>(context:context,builder:(ctx)=>StatefulBuilder(
      builder:(context,update)=>AlertDialog(scrollable:true,title:const Text('Choose timetable type'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          RadioGroup<String>(groupValue:mode,onChanged:(v){if(v!=null)update(()=>mode=v);},child:const Column(children:[
            RadioListTile(value:'daily',title:Text('Daily timetable'),subtitle:Text('One set of periods repeats on every selected school day.')),
            RadioListTile(value:'weekly',title:Text('Weekly timetable'),subtitle:Text('Different periods for each weekday.')),
          ])),
          if(mode=='daily')...[
            const Text('Working days'),
            Wrap(spacing:4,children:[for(var d=1;d<=7;d++)FilterChip(label:Text(_days[d-1].substring(0,3)),selected:days.contains(d),onSelected:(v)=>update((){if(v){days.add(d);}else{days.remove(d);}}))]),
            if(days.contains(5))...[
              SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Friday half day'),value:half,onChanged:(v)=>update(()=>half=v)),
              if(half)OutlinedButton(onPressed:()async{
                final time=await showTimePicker(context:context,initialTime:TimeOfDay(hour:friday~/60,minute:friday%60));
                if(time!=null)update(()=>friday=time.hour*60+time.minute);
              },child:Text('Friday ends '+timetableClock(friday))),
            ],
          ],
          const Text('Only one timetable can be active in an academic year. Archive it before changing type.'),
        ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
          FilledButton(onPressed:mode=='daily'&&(days.isEmpty||days.contains(5)&&half&&friday==0)?null:()=>Navigator.pop(ctx,(mode,Set<int>.of(days),mode=='daily'&&days.contains(5)&&half?friday:0)),child:const Text('Create timetable'))])));
    if(choice==null||!mounted)return;
    await _run(()async{
      await timetable.create(widget.yearId,mode:choice.$1,days:choice.$2,fridayEnd:choice.$3);
      await _load();
    });
  }
  Future<void> _archiveSchedule({bool delete=false,TimetableSchedule? target})async{
    if(delete&&widget.tenant!=null)return;
    final current=target??schedule;
    if(current==null)return;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(delete?'Delete timetable?':'Archive timetable?'),
      content:Text(delete?'This permanently removes the selected timetable periods. If deletion is interrupted, the timetable remains archived and can be retried. Student records, lessons and exam marks are not deleted.':'The timetable will stop appearing to teachers and parents. Its periods remain saved in history. You can then create a new daily or weekly timetable.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(delete?'Delete':'Archive'))]));
    if(ok!=true||!mounted)return;
    await _run(()async{
      if(current.status=='active')await timetable.archive(widget.yearId,current);
      try{
        if(delete)await timetable.deleteArchived(widget.yearId,current);
      }finally{
        await _load();
      }
    });
  }
  Future<void> _generate()async{
    await _run(()async{
      final selected=schedule;if(selected==null)throw StateError('Create a timetable first.');
      final revision=await timetable.revision(widget.yearId,schedule:selected);
      await _load();
      final classes=(await repo.classes()).where((c)=>c.active).toList();
      final demands=<TimetableDemand>[];
      for(final c in classes){
        final subjects=(await repo.subjects(c.id)).where((s)=>s.active);
        for(final subject in subjects){
          demands.add(TimetableDemand(classId:c.id,className:c.label,subjectId:subject.id,subject:subject.name,
            weeklyPeriods:selected.daily?(subject.weeklyPeriods==0?0:(subject.weeklyPeriods/selected.days.length).ceil()):subject.weeklyPeriods,assignments:assignments.where((a)=>a.classId==c.id&&a.subjectId==subject.id).toList()));
        }
      }
      if(await timetable.revision(widget.yearId,schedule:selected)!=revision)throw StateError('Timetable changed. Refresh and retry.');
      if(!mounted)return;
      if(demands.isEmpty)throw StateError('Create active class subjects and teacher assignments first.');
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>TimetableGenerationPage(
        repository:timetable,yearId:widget.yearId,revision:revision,schedule:selected,
        existing:rows.map((d)=>d.data()!).toList(),demands:demands,
        teacherNames:{for(final a in staff.values)a.id:_teacherLabel(a.id)},
      )));
      await _load();
    });
  }
  List<SyllabusData> get _visible=>_displayRows.where((d)=>(_classFilter.isEmpty||d['classId']==_classFilter)&&(_teacherFilter.isEmpty||d['staffId']==_teacherFilter)).toList();
  Future<void> _print({bool all=false,TimetableSchedule? archive})async{
    await _run(()async{
      // Preserve the user's exact filters even if a class/teacher no longer
      // has periods after refreshing; never broaden a requested export.
      final classFilter=all?'':_classFilter,teacherFilter=all?'':_teacherFilter;
      await _load();
      final config=archive??schedule;
      if(config==null)throw StateError('No active timetable.');
      final source=archive==null?_displayRows:_gridRows(await timetable.load(widget.yearId,archive:archive));
      final selected=source.where((d)=>(classFilter.isEmpty||d['classId']==classFilter)&&(teacherFilter.isEmpty||d['staffId']==teacherFilter)).toList();
      if(selected.isEmpty)throw StateError('No published periods match the current timetable filters.');
      final staffNames=<String,String>{for(final doc in selected)syllabusText(doc['staffId']):_pdfTeacherName(syllabusText(doc['staffId']))};
      final teacherReport=widget.role=='teacher'||teacherFilter.isNotEmpty;
      final scope=widget.role=='teacher'?_teacherLabel(widget.staffId):teacherFilter.isNotEmpty?_teacherLabel(teacherFilter):'';
      RegisteredPrintIdentity? branding;Uint8List? logo;
      final tenant=widget.tenant,member=widget.member,original=_memberData;
      if(member!=null){if(original==null)throw StateError('Personal timetable unavailable.');branding=original.branding;}
      if(tenant!=null&&member==null){final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(verified.uid!=tenant.uid)throw StateError('School session changed.');branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity());final storage=AdmissionStorage(tenant:verified);try{logo=await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}}
      final bytes=await AcademicPrintDocuments.timetable(selected,_year,teacherNames:staffNames,scope:scope,groupByClass:!teacherReport,schedule:config,branding:branding,registeredLogo:logo);
      if(member!=null&&original!=null)await member.verify(original);
      if(!mounted)return;
      await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_guard(SchoolPrintWizard(bytes:bytes,name:config.label+' - '+syllabusText(_year['title']),beforeExport:member!=null&&original!=null?()=>member.verify(original):null))));
    });
  }
  Future<void> _edit([SyllabusRecord? record])async{
    final old=record?.data();
    String? id=old?['assignmentId'] as String?;
    if(!assignments.any((a)=>a.id==id))id=null;
    final selected=schedule;if(selected==null)return;
    int day=selected.daily?1:old?['weekday'] as int? ?? 1;
    int start=old?['startMinute'] as int? ?? 480,end=old?['endMinute'] as int? ?? 520;
    final value=await showDialog<SyllabusData>(context:context,builder:(ctx)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
      scrollable:true,title:const Text('Teaching period'),content:SizedBox(width:480,child:Column(mainAxisSize:MainAxisSize.min,children:[
        DropdownButtonFormField<String>(initialValue:id,isExpanded:true,itemHeight:null,menuMaxHeight:420,
          style:Theme.of(context).textTheme.bodySmall?.copyWith(fontSize:13),
          decoration:const InputDecoration(labelText:'Class / subject / teacher',isDense:true),
          selectedItemBuilder:(context)=>[for(final a in assignments)Align(alignment:Alignment.centerLeft,child:Text(a.className+' · '+a.subject+' · '+_teacherName(a.staffId),maxLines:2,overflow:TextOverflow.ellipsis))],
          items:[for(final a in assignments)DropdownMenuItem(value:a.id,child:Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(a.className+' · '+a.subject,style:const TextStyle(fontSize:13,fontWeight:FontWeight.w600),maxLines:2,overflow:TextOverflow.ellipsis),
            Text(_teacherLabel(a.staffId),style:Theme.of(context).textTheme.bodySmall?.copyWith(fontSize:11),maxLines:2,overflow:TextOverflow.ellipsis),
          ])))],onChanged:(v)=>update(()=>id=v)),
        if(selected.daily)Text('Repeats on '+selected.recurrence),
        if(!selected.daily)DropdownButtonFormField<int>(initialValue:day,items:[for(var i=1;i<=7;i++)DropdownMenuItem(value:i,child:Text(_days[i-1]))],onChanged:(v)=>update(()=>day=v??1)),
        ListTile(title:Text('Start: '+timetableClock(start)),onTap:()async{final t=await showTimePicker(context:context,initialTime:TimeOfDay(hour:start~/60,minute:start%60));if(t!=null)update(()=>start=t.hour*60+t.minute);}),
        ListTile(title:Text('End: '+timetableClock(end)),onTap:()async{final t=await showTimePicker(context:context,initialTime:TimeOfDay(hour:(end~/60)%24,minute:end%60));if(t!=null)update(()=>end=t.hour*60+t.minute);}),
        if(end<=start)const Text('End time must be after start time.'),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:id==null||end<=start?null:(){
        final a=assignments.firstWhere((a)=>a.id==id);
        Navigator.pop(ctx,<String,dynamic>{'assignmentId':a.id,'staffId':a.staffId,'classId':a.classId,'className':a.className,'subjectId':a.subjectId,'subject':a.subject,'weekday':day,'startMinute':start,'endMinute':end});
      },child:const Text('Save'))])));
    if(value!=null&&mounted)await _run(()async{await timetable.save(widget.yearId,value,original:record,schedule:selected);await _load();});
  }
  Future<void> _delete(SyllabusRecord doc)async{
    final selected=schedule;if(selected==null)return;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Remove period?'),content:const Text('Only the selected timetable changes. Lesson records and examination marks remain unchanged.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Remove'))]));
    if(ok==true&&mounted)await _run(()async{await timetable.remove(widget.yearId,doc,schedule:selected);await _load();});
  }

  Future<void> _fullScreen()async{
    await _run(()async{
      final classFilter=_classFilter,teacherFilter=_teacherFilter;
      await _load();
      final config=schedule;
      final selected=_displayRows.where((d)=>(classFilter.isEmpty||d['classId']==classFilter)&&(teacherFilter.isEmpty||d['staffId']==teacherFilter)).toList();
      if(config==null||selected.isEmpty)throw StateError('No published timetable matches these filters.');
      if(!mounted)return;
      await Navigator.push<void>(context,MaterialPageRoute(fullscreenDialog:true,builder:(_)=>_guard(FullScreenTimetablePage(
        periods:selected,schedule:config,teacherNames:_names(selected),year:syllabusText(_year['title'])))));
      await _load();
    });
  }

  Future<void> _periodActions(SyllabusData row)async{
    if(busy||!editable)return;
    final doc=rows.where((d)=>d.id==row['_recordId']).firstOrNull;
    if(doc==null)return;
    final choice=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(syllabusText(row['subject'])),
      content:Text(syllabusText(row['className'])+'\n'+timetableClock(row['startMinute'] as int)+' – '+timetableClock(row['endMinute'] as int)+'\n'+_teacherLabel(syllabusText(row['staffId']))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),
        TextButton(onPressed:()=>Navigator.pop(ctx,'delete'),child:const Text('Remove')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,'edit'),child:const Text('Edit period'))]));
    if(!mounted)return;
    if(choice=='edit')await _edit(doc);
    if(choice=='delete')await _delete(doc);
  }

  Widget _filters(BuildContext context,Map<String,String> classes,Set<String> teachers){
    final theme=Theme.of(context);
    InputDecoration decoration(String label)=>InputDecoration(labelText:label,isDense:true,
      contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:10),border:OutlineInputBorder(borderRadius:BorderRadius.circular(9)));
    return LayoutBuilder(builder:(context,constraints){
      final classField=DropdownButtonFormField<String>(key:ValueKey('class-'+_classFilter),initialValue:_classFilter,isExpanded:true,
        decoration:decoration('Class'),style:theme.textTheme.bodySmall,
        items:[const DropdownMenuItem(value:'',child:Text('All classes')),for(final e in classes.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],
        onChanged:busy?null:(v)=>setState(()=>_classFilter=v??''));
      final teacherField=DropdownButtonFormField<String>(key:ValueKey('staff-'+_teacherFilter),initialValue:_teacherFilter,isExpanded:true,
        decoration:decoration('Teacher'),style:theme.textTheme.bodySmall,
        items:[const DropdownMenuItem(value:'',child:Text('All teachers')),for(final id in teachers)DropdownMenuItem(value:id,child:Text(_teacherLabel(id),overflow:TextOverflow.ellipsis))],
        onChanged:busy?null:(v)=>setState(()=>_teacherFilter=v??''));
      if(constraints.maxWidth<320)return Column(children:[classField,const SizedBox(height:10),teacherField]);
      return Row(children:[Expanded(child:classField),const SizedBox(width:8),Expanded(child:teacherField)]);
    });
  }

  @override Widget build(BuildContext context){
    final compact=MediaQuery.sizeOf(context).width<600;
    final theme=Theme.of(context),color=theme.colorScheme;
    final visible=_visible;
    final classNames={for(final d in _displayRows)syllabusText(d['classId']):syllabusText(d['className'])};
    final teacherIds={for(final d in _displayRows)syllabusText(d['staffId'])};
    final config=schedule;
    final hasRows=config!=null&&_displayRows.isNotEmpty;
    final buttonStyle=ButtonStyle(minimumSize:const WidgetStatePropertyAll(Size(0,40)),
      padding:const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:12,vertical:8)),
      textStyle:WidgetStatePropertyAll(theme.textTheme.labelMedium?.copyWith(fontWeight:FontWeight.w600)),
      shape:WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:BorderRadius.circular(9))),
      iconSize:const WidgetStatePropertyAll(17));
    return Scaffold(appBar:AppBar(title:Text(config?.label??'Timetable',style:TextStyle(fontSize:compact?18:22)),actions:[
      IconButton(tooltip:'Refresh',onPressed:busy?null:()=>_run(_load),icon:const Icon(Icons.refresh)),
      if(admin&&config!=null&&!canCreate&&editable)PopupMenuButton<String>(tooltip:'Manage timetable',enabled:!busy,onSelected:(v){
        if(v=='archive')_archiveSchedule();
        if(v=='delete')_archiveSchedule(delete:true);
      },itemBuilder:(_)=>[
        const PopupMenuItem(value:'archive',child:ListTile(dense:true,leading:Icon(Icons.archive_outlined),title:Text('Archive timetable'))),
        if(widget.tenant==null)const PopupMenuItem(value:'delete',child:ListTile(dense:true,leading:Icon(Icons.delete_outline),title:Text('Delete timetable'))),
      ]),
    ]),body:SafeArea(child:Column(children:[
      if(busy)const LinearProgressIndicator(),
      Expanded(child:ListView(padding:EdgeInsets.all(compact?10:18),children:[
        Card(margin:EdgeInsets.zero,elevation:0,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            Expanded(child:Text(syllabusText(_year['title']),style:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700))),
            if(config!=null&&!canCreate)Container(padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),decoration:BoxDecoration(color:color.secondaryContainer,borderRadius:BorderRadius.circular(6)),
              child:Text(config.status=='active'?'Active':'Archived',style:theme.textTheme.labelSmall?.copyWith(color:color.onSecondaryContainer))),
          ]),
          if(config!=null)Padding(padding:const EdgeInsets.only(top:4),child:Text(config.recurrence,style:theme.textTheme.bodySmall)),
          Text(widget.role=='teacher'?'Your assigned periods · Pakistan school time':widget.role=='parent'?'Your child’s class · Pakistan school time':'Pakistan school time · '+rows.length.toString()+' scheduled periods',style:theme.textTheme.bodySmall?.copyWith(color:color.onSurfaceVariant)),
          if(canCreate||editable&&config!=null||hasRows||widget.member!=null&&_memberData!=null)...[
            const SizedBox(height:10),
            Wrap(spacing:6,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
              if(canCreate)FilledButton.icon(style:buttonStyle,onPressed:busy?null:_createSchedule,icon:const Icon(Icons.add),label:const Text('Create timetable')),
              if(editable&&config!=null&&!canCreate)...[
                FilledButton.icon(style:buttonStyle,onPressed:busy?null:_generate,icon:const Icon(Icons.auto_awesome),label:const Text('Generate')),
                OutlinedButton.icon(style:buttonStyle,onPressed:busy||assignments.isEmpty?null:()=>_edit(),icon:const Icon(Icons.add),label:const Text('Add period')),
              ],
              if(widget.role=='owner'&&editable&&hasRows)OutlinedButton.icon(style:buttonStyle,onPressed:busy?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>TeacherSubstitutionPage(yearId:widget.yearId,year:widget.year,tenant:widget.tenant))),icon:const Icon(Icons.swap_horiz),label:const Text('Substitutions')),
              if(widget.role=='teacher')OutlinedButton.icon(style:buttonStyle,onPressed:busy?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_guard(MySubstitutionsPage(yearId:_yearId,staffId:widget.staffId,member:widget.member)))),icon:const Icon(Icons.swap_horiz),label:const Text('My substitutions')),
              if(hasRows)...[
                OutlinedButton.icon(style:buttonStyle,onPressed:busy||visible.isEmpty?null:_fullScreen,icon:const Icon(Icons.fullscreen),label:const Text('Full screen')),
                if(admin)PopupMenuButton<String>(enabled:!busy,tooltip:'Print or save PDF',
                  onSelected:(v)=>_print(all:v=='all'),itemBuilder:(_)=>[
                    const PopupMenuItem(value:'all',child:Text('Print all active classes')),
                    PopupMenuItem(value:'filtered',enabled:visible.isNotEmpty,child:const Text('Print filtered / Save PDF')),
                  ],child:Container(padding:const EdgeInsets.symmetric(horizontal:12,vertical:10),decoration:BoxDecoration(border:Border.all(color:color.outline),borderRadius:BorderRadius.circular(9)),
                    child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.print_outlined,size:17,color:color.primary),const SizedBox(width:6),Text('Print',style:theme.textTheme.labelMedium?.copyWith(color:color.primary)),const Icon(Icons.arrow_drop_down,size:17)])))
                else OutlinedButton.icon(style:buttonStyle,onPressed:busy?null:()=>_print(),icon:const Icon(Icons.print_outlined),label:const Text('Print / PDF')),
              ],
            ]),
          ],
        ]))),
        if(error!=null)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text(error!,style:TextStyle(color:color.error))),
        if(admin&&hasRows)...[
          const SizedBox(height:12),_filters(context,classNames,teacherIds),
        ],
        if(_displayRows.isEmpty&&!busy&&error==null)Padding(padding:const EdgeInsets.all(20),child:Text(config==null?'No active timetable.':'No published periods. Generate a timetable or add periods manually.')),
        if(config!=null&&_displayRows.isNotEmpty)...[
          const SizedBox(height:10),
          Row(children:[
            Expanded(child:Text('Schedule',style:theme.textTheme.titleMedium)),
            SegmentedButton<bool>(segments:const [
              ButtonSegment(value:true,icon:Icon(Icons.grid_on,size:17),label:Text('Grid')),
              ButtonSegment(value:false,icon:Icon(Icons.view_list_outlined,size:17),label:Text('List')),
            ],selected:{_grid},showSelectedIcon:false,onSelectionChanged:(v)=>setState(()=>_grid=v.single),
              style:ButtonStyle(visualDensity:VisualDensity.compact,textStyle:WidgetStatePropertyAll(theme.textTheme.labelSmall))),
          ]),
          const SizedBox(height:6),
          if(visible.isEmpty&&!busy)const Padding(padding:EdgeInsets.all(20),child:Text('No periods match the selected filters.')),
          if(visible.isNotEmpty&&_grid)Card(margin:EdgeInsets.zero,elevation:0,clipBehavior:Clip.antiAlias,child:SizedBox(
            height:(MediaQuery.sizeOf(context).height*.65).clamp(340.0,720.0).toDouble(),
            child:TimetableGridView(periods:visible,schedule:config,teacherNames:_names(visible),onPeriod:editable&&!busy?_periodActions:null))),
          if(!_grid)for(var day=1;day<=7;day++)if(visible.any((d)=>d['weekday']==day))
            Card(margin:const EdgeInsets.only(bottom:8),child:ExpansionTile(initiallyExpanded:true,title:Text(daily?'Daily repeating periods':_days[day-1],style:theme.textTheme.titleSmall),children:[
              for(final doc in visible.where((d)=>d['weekday']==day))ListTile(dense:true,
                title:Text(syllabusText(doc['subject'])+' · '+syllabusText(doc['className']),style:theme.textTheme.bodyMedium),
                subtitle:Text(timetableClock(doc['startMinute'] as int)+' – '+timetableClock(doc['endMinute'] as int)+' · '+_teacherLabel(syllabusText(doc['staffId']))+(daily&&config.days.contains(5)&&!config.actualDays(doc).contains(5)?' · Not on Friday':''),style:theme.textTheme.bodySmall),
                onTap:editable&&!busy?()=>_edit(rows.firstWhere((r)=>r.id==doc['_recordId'])):null,trailing:editable?IconButton(tooltip:'Remove period',onPressed:busy?null:()=>_delete(rows.firstWhere((r)=>r.id==doc['_recordId'])),icon:const Icon(Icons.delete_outline,size:19)):null),
            ])),
        ],
        if(admin&&archived.isNotEmpty)...[
          const SizedBox(height:14),
          Card(margin:EdgeInsets.zero,child:ExpansionTile(title:Text('Archived timetables ('+archived.length.toString()+')',style:theme.textTheme.titleSmall),children:[
            for(final item in archived)ListTile(dense:true,title:Text(item.label+' · '+(item.id=='legacy'?'Original':item.id.substring(0,6))),
              subtitle:Text(item.recurrence),trailing:Wrap(spacing:0,children:[
                IconButton(tooltip:'Print archive',onPressed:busy?null:()=>_print(all:true,archive:item),icon:const Icon(Icons.picture_as_pdf_outlined)),
                if(editable&&widget.tenant==null)IconButton(tooltip:'Delete archive',onPressed:busy?null:()=>_archiveSchedule(delete:true,target:item),icon:const Icon(Icons.delete_outline)),
              ])),
          ])),
        ],
      ])),
    ])));
  }
}
