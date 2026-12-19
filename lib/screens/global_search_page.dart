import '../data/school_repository.dart';
import 'student_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/school_search_directory.dart';
import '../data/school_errors.dart';
import 'record_search_pages.dart';

/// Entry to the school search command center.
class GlobalSearchEntry extends StatelessWidget {
  const GlobalSearchEntry({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, color: colors.primary, size: 23),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Global search',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Students, reports, invoices, files & photos',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 7),

              Icon(Icons.chevron_right, size: 19, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class SchoolNavigationTarget {
  const SchoolNavigationTarget(this.id,this.title,this.section,this.kind,this.open,{this.keywords='',this.shortcut='',this.page,this.detail='',this.icon,this.student});
  final String id,title,section,kind,keywords,shortcut;
  final VoidCallback open;
  final Widget Function()? page;
  final String detail;
  final IconData? icon;
  final StudentRecord? student;
}

class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({super.key,this.modules=const {},this.targets=const [],this.recordRole,this.permissions=const {},this.statusMessage,this.onQueryChanged});
  final String? statusMessage;
  final ValueChanged<String>? onQueryChanged;
  final Map<String,VoidCallback> modules;
  final List<SchoolNavigationTarget> targets;
  final String? recordRole;
  final Map<String,bool> permissions;
  @override
  State<GlobalSearchPage> createState()=>_GlobalSearchPageState();
}
class _GlobalSearchPageState extends State<GlobalSearchPage>{
  final _input=TextEditingController();
  final _focus=FocusNode();
  final _resultsScroll=ScrollController();
  String _kind='All',_section='All';
  int _selected=0;
  bool _opening=false;

  SchoolSearchDirectory? _directory;
  bool _loadingDirectory=false;
  String? _directoryError;
  bool get _recordsEnabled=>const ['owner','principal','it_admin'].contains(widget.recordRole);
  Future<void> _loadDirectory()async{
    if(!_recordsEnabled||_loadingDirectory)return;
    setState((){_loadingDirectory=true;_directoryError=null;});
    try{
      final data=await SchoolSearchDirectory.load();
      if(mounted)setState(()=>_directory=data);
    }catch(e){if(mounted)setState(()=>_directoryError=schoolErrorMessage(e));}
    finally{if(mounted)setState((){_loadingDirectory=false;_selected=0;});}
  }
  void _changed(){
    _reset();
    widget.onQueryChanged?.call(_input.text);
    if(_recordsEnabled&&_input.text.trim().length>=2&&_directory==null&&!_loadingDirectory&&_directoryError==null)_loadDirectory();
  }
  List<SchoolNavigationTarget> get _all{
    final result=<SchoolNavigationTarget>[
      ...widget.targets,
      for(final e in widget.modules.entries)SchoolNavigationTarget(e.key,e.key,e.key,'Screens',e.value),
    ];
    if(!_recordsEnabled)return result;
    final directory=_directory??const SchoolSearchDirectory([],[],[]);
    final catalog=SchoolRecordSearch(widget.recordRole!,widget.permissions,directory);
    void add(String id,String title,String section,String kind,Widget Function() page,{String keywords='',String detail='',IconData? icon,StudentRecord? student}){
      result.add(SchoolNavigationTarget(id,title,section,kind,(){},page:page,keywords:keywords,detail:detail,icon:icon,student:student));
    }
    for(final a in catalog.schoolActions())add(a.id,a.title,'School reports','Reports',a.page,keywords:a.keywords,icon:a.icon);
    if(_input.text.trim().length<2||_directory==null)return result;
    for(final s in directory.students){
      final label=directory.classLabel(s.classId);
      final identity=[s.fullName,s.guardianName,s.admissionNo,s.rollNo,label,'student'].join(' ');
      final detail=s.admissionNo+' · '+label+(s.active?'':' · Archived');
      final actions=catalog.studentActions(s);
      if(schoolSearchMatches(_input.text,[identity]))add('student.'+s.id,s.listName,'Students','Students',()=>RecordSearchHub(name:s.listName,subtitle:detail,actions:actions,student:s),keywords:identity,detail:detail,icon:Icons.person_outline,student:s);
      for(final a in actions){
        if(!schoolSearchMatches(_input.text,[identity,a.title,a.keywords]))continue;
        add('student.'+s.id+'.'+a.id,s.listName+' · '+a.title,'Students','Actions',a.page,keywords:identity+' '+a.keywords,detail:detail,icon:a.icon,student:s);
      }
    }
    for(final s in directory.staff){
      final identity=[s.fullName,s.staffNo,s.designation,s.roleType,'staff employee'].join(' ');
      final detail=s.staffNo+' · '+(s.designation.isEmpty?s.roleType:s.designation)+(s.active?'':' · Archived');
      final actions=catalog.staffActions(s);
      if(schoolSearchMatches(_input.text,[identity]))add('staff.'+s.id,s.fullName,'Staff','Staff',()=>RecordSearchHub(name:s.fullName,subtitle:detail,actions:actions),keywords:identity,detail:detail,icon:Icons.badge_outlined);
      for(final a in actions){
        if(!schoolSearchMatches(_input.text,[identity,a.title,a.keywords]))continue;
        add('staff.'+s.id+'.'+a.id,s.fullName+' · '+a.title,'Staff','Actions',a.page,keywords:identity+' '+a.keywords,detail:detail,icon:a.icon);
      }
    }
    return result;
  }
  List<SchoolNavigationTarget> get _results=>_filterResults(_all);
  List<SchoolNavigationTarget> _filterResults(List<SchoolNavigationTarget> all){
    final query=_input.text.trim().toLowerCase();
    final results=all.where((t)=>
      (_kind=='All'||t.kind==_kind)&&(_section=='All'||t.section==_section)&&
      schoolSearchMatches(query,[t.title,t.section,t.kind,t.keywords,t.detail])).toList();
    if(query.isNotEmpty){
      int rank(SchoolNavigationTarget t){
        final title=t.title.toLowerCase();
        if(title==query)return 0;
        if(t.kind=='Students'||t.kind=='Staff')return 1;
        if(title.startsWith(query))return 2;
        if(title.contains(query))return 3;
        return 4;
      }
      results.sort((a,b){final n=rank(a).compareTo(rank(b));return n==0?a.title.compareTo(b.title):n;});
    }
    return results;
  }
  void _reset(){setState(()=>_selected=0);if(_resultsScroll.hasClients)_resultsScroll.jumpTo(0);}
  void _move(int delta){
    final items=_results;if(items.isEmpty)return;
    setState(()=>_selected=(_selected+delta).clamp(0,items.length-1).toInt());
    if(_resultsScroll.hasClients){
      final p=_resultsScroll.position;
      final start=_selected*64.0,end=start+64;
      if(start<p.pixels)_resultsScroll.jumpTo(start.clamp(0.0,p.maxScrollExtent).toDouble());
      else if(end>p.pixels+p.viewportDimension)_resultsScroll.jumpTo((end-p.viewportDimension).clamp(0.0,p.maxScrollExtent).toDouble());
    }
  }
  void _open(SchoolNavigationTarget target){
    if(_opening)return;
    if(target.page!=null){_opening=true;Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>target.page!())).whenComplete((){_opening=false;if(mounted)_focus.requestFocus();});return;}
    _opening=true;
    if(widget.targets.isEmpty){target.open();return;}
    Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_)=>target.open());
  }
  KeyEventResult _key(FocusNode node,KeyEvent event){
    if(event is! KeyDownEvent&&event is! KeyRepeatEvent)return KeyEventResult.ignored;
    final key=event.logicalKey;
    if(key==LogicalKeyboardKey.arrowDown||key==LogicalKeyboardKey.arrowUp){_move(key==LogicalKeyboardKey.arrowDown?1:-1);return KeyEventResult.handled;}
    if(key==LogicalKeyboardKey.enter||key==LogicalKeyboardKey.numpadEnter){final items=_results;if(items.isNotEmpty)_open(items[_selected.clamp(0,items.length-1).toInt()]);return KeyEventResult.handled;}
    if(key==LogicalKeyboardKey.escape){Navigator.of(context).maybePop();return KeyEventResult.handled;}
    return KeyEventResult.ignored;
  }
  @override
  void dispose(){_input.dispose();_focus.dispose();_resultsScroll.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    final colors=Theme.of(context).colorScheme;
    final all=_all;
    final sections=['All',...{...all.map((t)=>t.section),if(_recordsEnabled)...['Students','Staff','School reports']}];
    final items=_filterResults(all);
    return Scaffold(appBar:AppBar(title:const Text('Global search')),body:SafeArea(child:Center(child:ConstrainedBox(
      constraints:const BoxConstraints(maxWidth:880),
      child:Padding(padding:const EdgeInsets.all(16),child:Column(children:[
        CallbackShortcuts(bindings:{
          const SingleActivator(LogicalKeyboardKey.arrowDown):()=>_move(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp):()=>_move(-1),
          const SingleActivator(LogicalKeyboardKey.escape):()=>Navigator.of(context).maybePop(),
        },child:Focus(onKeyEvent:_key,child:TextField(controller:_input,focusNode:_focus,autofocus:true,
          decoration:InputDecoration(prefixIcon:const Icon(Icons.search),hintText:widget.recordRole=='teacher'?'Search actions, exams and classwork':widget.recordRole=='parent'?'Search linked children and sections':'Search records, screens or actions'),
          onChanged:(_)=>_changed(),onSubmitted:(_){if(items.isNotEmpty)_open(items[_selected.clamp(0,items.length-1).toInt()]);}))),
        const SizedBox(height:10),
        Row(children:[
          Expanded(child:DropdownButtonFormField<String>(value:_section,isExpanded:true,decoration:const InputDecoration(labelText:'Section',isDense:true),
            items:[for(final s in sections)DropdownMenuItem(value:s,child:Text(s,overflow:TextOverflow.ellipsis))],
            onChanged:(v){_section=v??'All';_reset();_focus.requestFocus();})),
          const SizedBox(width:10),
          Expanded(child:DropdownButtonFormField<String>(value:_kind,isExpanded:true,decoration:const InputDecoration(labelText:'Type',isDense:true),
            items:[for(final s in ['All','Screens','Tabs','Actions',if(_recordsEnabled)...['Students','Staff','Reports']])DropdownMenuItem(value:s,child:Text(s))],
            onChanged:(v){_kind=v??'All';_reset();_focus.requestFocus();})),
        ]),
        const SizedBox(height:8),
        Align(alignment:Alignment.centerLeft,child:Text('↑ ↓ Select  •  Enter Open  •  Esc Close  •  Tab Filters',style:TextStyle(fontSize:11,color:colors.onSurfaceVariant))),
        if(widget.statusMessage!=null)Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Text(widget.statusMessage!,style:TextStyle(fontSize:11,color:colors.onSurfaceVariant))),
        if(_loadingDirectory)const LinearProgressIndicator(),
        if(_directoryError!=null)ListTile(dense:true,title:Text(_directoryError!),trailing:TextButton(onPressed:_loadDirectory,child:const Text('Retry'))),
        if(_recordsEnabled&&_directory!=null)Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:_loadingDirectory?null:_loadDirectory,icon:const Icon(Icons.refresh,size:15),label:const Text('Refresh records'))),
        const Divider(),
        Expanded(child:items.isEmpty?Center(child:Text(_loadingDirectory?'Loading school directory…':'No matching records or actions')):ListView.builder(
          controller:_resultsScroll,itemExtent:64,itemCount:items.length,itemBuilder:(context,i){
            final t=items[i];return ListTile(key:ValueKey(t.id),selected:i==_selected,selectedTileColor:colors.primaryContainer.withValues(alpha:.55),
              leading:t.student!=null?StudentAvatar(studentId:t.student!.id,name:t.student!.fullName,photoPath:t.student!.photoPath):Icon(t.icon??(t.kind=='Tabs'?Icons.tab:t.kind=='Actions'?Icons.bolt_outlined:Icons.arrow_outward)),
              title:Text(t.title,maxLines:2,overflow:TextOverflow.ellipsis),
              subtitle:Text(t.detail.isEmpty?'${t.section} · ${t.kind}':t.detail,maxLines:1,overflow:TextOverflow.ellipsis),
              trailing:t.shortcut.isEmpty?const Icon(Icons.chevron_right):Text(t.shortcut,style:const TextStyle(fontSize:11)),
              onTap:()=>_open(t));
          })),
        Text('${items.length} matching records, reports and actions',style:TextStyle(fontSize:11,color:colors.onSurfaceVariant)),
      ])),
    ))));
  }
}
