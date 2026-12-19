import 'dart:async';

import 'package:flutter/material.dart';

import '../data/finance_models.dart' show financeMoney;
import '../data/school_downloads.dart';
import '../data/school_sync_session.dart';

/// The ordinary route owns its normal live editor. A separate local projection
/// is displayed in place while the matching server queries are unavailable.
/// Never convert a projected row into an editable Firestore model.
class SchoolCachedModule extends StatefulWidget {
  const SchoolCachedModule({super.key,required this.title,required this.categories,
    required this.liveBuilder,this.initialCategory,this.initialKind,this.embedded=false,
    this.enabled=true});
  final String title;
  final List<String> categories;
  final String? initialCategory,initialKind;
  final bool embedded,enabled;
  /// The boolean indicates that the route previously showed offline records.
  /// Suppress one-shot create/edit actions when it later becomes live.
  final Widget Function(bool restoredFromCache) liveBuilder;
  @override State<SchoolCachedModule> createState()=>_SchoolCachedModuleState();
}

class _SchoolCachedModuleState extends State<SchoolCachedModule>{
  final _downloads=SchoolDownloads.instance;
  final _sync=SchoolSyncSession.instance;
  Timer? _expiry;
  bool _showedCache=false;
  bool? _lastLive;
  bool _displayingCache=false;
  final _retained=<String>{};
  int? _retainedGeneration;
  bool _leaseScheduled=false;
  void _scheduleLeases(){
    if(_leaseScheduled||!mounted)return;
    _leaseScheduled=true;
    WidgetsBinding.instance.addPostFrameCallback((_){
      _leaseScheduled=false;
      if(!mounted)return;
      final generation=_sync.leaseGeneration;
      if(generation!=_retainedGeneration){_retained.clear();_retainedGeneration=generation;}
      final primary=widget.initialCategory??widget.categories.firstOrNull;
      final desired=widget.enabled&&TickerMode.of(context)&&primary!=null&&(_displayingCache||_retained.contains(primary))?{primary}:<String>{};
      for(final key in _retained.difference(desired)){
        _sync.releaseCategory(key);_retained.remove(key);
      }
      for(final key in desired.difference(_retained)){
        if(_sync.retainCategory(key))_retained.add(key);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
  bool get _hasLive{
    final primary=widget.initialCategory??widget.categories.firstOrNull;
    return primary==null||_sync.hasLiveCategory(primary);
  }
  @override void initState(){
    super.initState();
    _downloads.addListener(_downloadChanged);
    _sync.addListener(_syncChanged);
    _scheduleLeases();
    _expiry=Timer.periodic(const Duration(seconds:30),(_){
      if(_displayingCache&&mounted)setState((){});
    });
  }
  void _downloadChanged(){
    // Live modules already subscribe to their own operational streams.
    // Do not rebuild them for unrelated disk writes or size statistics.
    if(mounted&&widget.enabled&&_downloads.supported&&!_hasLive)setState((){});
  }
  void _syncChanged(){
    _scheduleLeases();
    if(mounted&&widget.enabled&&_downloads.supported&&_lastLive!=_hasLive)setState((){});
  }
  @override void didUpdateWidget(covariant SchoolCachedModule old){super.didUpdateWidget(old);_scheduleLeases();}
  @override void dispose(){
    if(_retainedGeneration==_sync.leaseGeneration){for(final key in _retained){_sync.releaseCategory(key);}}
    _expiry?.cancel();
    _downloads.removeListener(_downloadChanged);
    _sync.removeListener(_syncChanged);
    super.dispose();
  }
  @override Widget build(BuildContext context){
    TickerMode.of(context); // route visibility controls the cache lease
    _scheduleLeases();
    if(!widget.enabled||!_downloads.supported){
      _displayingCache=false;
      return widget.liveBuilder(_showedCache);
    }
    _lastLive=_hasLive;
    if(_lastLive==true){
      _displayingCache=false;
      return widget.liveBuilder(_showedCache);
    }
    final available=<String,DownloadedSchoolCategory>{
      for(final key in widget.categories)
        if(_downloads.category(key) case final data?) key:data,
    };
    final primary=widget.initialCategory??widget.categories.firstOrNull;
    final unavailable=primary!=null&&!_sync.hasLiveCategory(primary);
    // Keep the normal route usable where no authorized download exists.
    // Once a local view has appeared, keep it gated if its data expires or
    // is revoked: never hand old data to the operational route.
    final fallback=unavailable&&(available.isNotEmpty||_showedCache);
    _displayingCache=fallback;
    if(!fallback)return widget.liveBuilder(_showedCache);
    _showedCache=true;
    final body=CachedSchoolRecordsView(
      categories:available,initialCategory:primary,initialKind:widget.initialKind,
    );
    if(widget.embedded)return body;
    return Scaffold(appBar:AppBar(title:Text(widget.title)),
      body:SafeArea(child:body));
  }
}

/// Read-only UI shared by the module fallback and storage settings. Only
/// projected display fields are accepted; no edit, profile or payment links.
class CachedSchoolRecordsView extends StatefulWidget {
  const CachedSchoolRecordsView({super.key,required this.categories,
    this.initialCategory,this.initialKind});
  final Map<String,DownloadedSchoolCategory> categories;
  final String? initialCategory,initialKind;
  @override State<CachedSchoolRecordsView> createState()=>_CachedSchoolRecordsViewState();
}

class _CachedSchoolRecordsViewState extends State<CachedSchoolRecordsView>{
  String? _selected,_filter;
  String _search='';
  @override void initState(){
    super.initState();_selected=widget.initialCategory;_filter=widget.initialKind;
  }
  String _filterField(String category){
    if(category=='Students')return 'classId';
    if(category=='Staff')return 'roleType';
    if(category.contains('bills'))return 'month';
    if(category=='Examinations'||category=='Classwork')return 'kind';
    return '';
  }
  String _filterLabel(String field)=>switch(field){
    'classId'=>'Class','roleType'=>'Role','month'=>'Month','kind'=>'Type',_=>'Filter',
  };
  String _label(String key)=>const {'id':'Record ID','fullName':'Name','studentName':'Student',
    'staffName':'Staff','classId':'Class','className':'Class','rollNo':'Roll no.',
    'admissionNo':'Admission no.','staffNo':'Staff no.','amountMinor':'Amount',
    'paidMinor':'Paid','examDate':'Exam date','dueDate':'Due date','maxMarks':'Maximum marks',
    'resultStatus':'Result status','roleType':'Role'}[key]??
      (key.isEmpty?key:key[0].toUpperCase()+key.substring(1));
  String _value(String key,Object? value){
    if(value is num&&(key=='amountMinor'||key=='paidMinor'))return financeMoney(value.toInt());
    if(key=='active'&&value is bool)return value?'Yes':'No';
    return value?.toString()??'';
  }
  String _title(Map<String,dynamic> row){
    for(final key in ['fullName','studentName','staffName','name','title','subject','date','id']){
      final value=row[key]?.toString()??'';
      if(value.isNotEmpty)return value;
    }
    return 'Downloaded record';
  }
  @override Widget build(BuildContext context){
    final keys=widget.categories.keys.toList();
    final selected=keys.contains(_selected)?_selected:keys.firstOrNull;
    final data=selected==null?null:widget.categories[selected];
    final field=selected==null?'':_filterField(selected);
    final all=data?.rows??const <Map<String,dynamic>>[];
    final options=field.isEmpty?<String>[]:all
      .map((row)=>row[field]?.toString()??'').where((v)=>v.isNotEmpty).toSet().toList()..sort();
    final filter=options.contains(_filter)?_filter:null;
    final needle=_search.trim().toLowerCase();
    final rows=all.where((row)=>
      (filter==null||row[field]?.toString()==filter)&&
      (needle.isEmpty||row.values.any((v)=>v.toString().toLowerCase().contains(needle)))).toList();
    final theme=Theme.of(context);
    return Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:950),
      child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Padding(padding:const EdgeInsets.fromLTRB(12,10,12,4),child:Card(
          color:theme.colorScheme.secondaryContainer,
          child:Padding(padding:const EdgeInsets.all(12),child:Row(children:[
            const Icon(Icons.cloud_off_outlined),const SizedBox(width:10),
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Text('Downloaded records · Read only',key:Key('module_cached_notice'),
                style:TextStyle(fontWeight:FontWeight.w700)),
              Text(data==null?'No valid local copy is available. Connect to verify access.':
                'Last saved: ${data.savedAt.toLocal().toString().substring(0,16)}. Live records will return automatically when verified.',
                style:theme.textTheme.bodySmall),
              if(data?.truncated==true)const Text('Limited download; this is not the full register.',
                style:TextStyle(fontSize:11)),
            ])),
          ])))),
        if(keys.length>1)Padding(padding:const EdgeInsets.symmetric(horizontal:16,vertical:4),
          child:DropdownButtonFormField<String>(key:ValueKey('cached-category-$selected'),
            initialValue:selected,isExpanded:true,
            decoration:const InputDecoration(labelText:'Category',isDense:true,border:OutlineInputBorder()),
            items:keys.map((key)=>DropdownMenuItem(value:key,child:Text(key,overflow:TextOverflow.ellipsis))).toList(),
            onChanged:(value)=>setState((){_selected=value;_filter=null;}))),
        if(data!=null)Padding(padding:const EdgeInsets.fromLTRB(16,6,16,8),child:Column(children:[
          TextField(key:const Key('module_cached_search'),decoration:const InputDecoration(
            prefixIcon:Icon(Icons.search),hintText:'Search downloaded records',
            isDense:true,border:OutlineInputBorder()),onChanged:(v)=>setState(()=>_search=v)),
          if(options.isNotEmpty)...[
            const SizedBox(height:8),
            DropdownButtonFormField<String>(key:ValueKey('cached-filter-$selected-$filter'),
              initialValue:filter??'',isExpanded:true,
              decoration:InputDecoration(labelText:_filterLabel(field),isDense:true,border:const OutlineInputBorder()),
              items:[const DropdownMenuItem(value:'',child:Text('All')),
                for(final value in options)DropdownMenuItem(value:value,child:Text(value,overflow:TextOverflow.ellipsis))],
              onChanged:(value)=>setState(()=>_filter=value)),
          ],
          const SizedBox(height:6),
          Align(alignment:Alignment.centerLeft,child:Text('${rows.length} of ${all.length} downloaded records',
            style:theme.textTheme.bodySmall)),
        ])),
        Expanded(child:data==null||rows.isEmpty?Center(child:Text(
          data==null?'Connect to restore verified records.':'No matching downloaded records')):
          ListView.builder(key:const Key('module_cached_records'),padding:const EdgeInsets.fromLTRB(12,0,12,12),
            itemCount:rows.length,itemBuilder:(context,index){
              final row=rows[index];
              final details=row.entries.where((e)=>e.value!=null&&e.value.toString().isNotEmpty)
                .map((e)=>'${_label(e.key)}: ${_value(e.key,e.value)}').join(' · ');
              return Card(child:ListTile(leading:const Icon(Icons.description_outlined),
                title:Text(_title(row),maxLines:2,overflow:TextOverflow.ellipsis),
                subtitle:Text(details),isThreeLine:false));
            })),
      ])));
  }
}
