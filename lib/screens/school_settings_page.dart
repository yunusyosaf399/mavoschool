import 'employee_documents_page.dart';
import 'authorization_settings_page.dart';
import 'backup_export_page.dart';
import 'school_legal_links.dart';
import 'database_usage_page.dart';
import 'school_runtime_diagnostics_page.dart';
import 'account_picture.dart';
import 'school_automation_page.dart';
import 'notification_diagnostics_page.dart';
import 'school_storage_page.dart';
import 'school_upload_queue_page.dart';
import '../data/offline_attendance.dart';
import 'ai_configuration_page.dart';
import '../data/school_user_service.dart';
import '../data/school_sync_session.dart';
import '../data/school_downloads.dart';
import '../data/school_download_history.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

String? _signedInUid() {
  try { return FirebaseAuth.instance.currentUser?.uid; }
  catch (_) { return null; }
}

final schoolThemeMode = ValueNotifier<ThemeMode>(ThemeMode.system);

enum SchoolPalette {
  violet('Classic violet', Color(0xFF7138D0)),
  ocean('Ocean blue', Color(0xFF1768B6)),
  emerald('Emerald', Color(0xFF087F65)),
  rose('Rose', Color(0xFFB63B72)),
  amber('Warm amber', Color(0xFFA66316)),
  slate('Slate', Color(0xFF546779)),
  teal('Deep teal', Color(0xFF007C91));

  const SchoolPalette(this.label, this.seed);
  final String label;
  final Color seed;
  static SchoolPalette parse(String? value) => values.firstWhere(
      (palette) => palette.name == value, orElse: () => violet);
}

final schoolLightPalette = ValueNotifier<SchoolPalette>(SchoolPalette.violet);
final schoolDarkPalette = ValueNotifier<SchoolPalette>(SchoolPalette.violet);

String schoolPaletteKey(Brightness brightness) =>
    brightness == Brightness.dark ? 'school_dark_palette' : 'school_light_palette';

class SchoolPalettePicker extends StatelessWidget {
  const SchoolPalettePicker({super.key, required this.brightness});
  final Brightness brightness;
  @override
  Widget build(BuildContext context) {
    final dark = brightness == Brightness.dark;
    final notifier = dark ? schoolDarkPalette : schoolLightPalette;
    return ValueListenableBuilder<SchoolPalette>(
      valueListenable: notifier,
      builder: (context, current, _) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(dark ? 'Dark color palette' : 'Light color palette',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('Selected: ${current.label}'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final palette in SchoolPalette.values)
                ChoiceChip(
                  key: ValueKey('palette-${brightness.name}-${palette.name}'),
                  selected: current == palette,
                  avatar: CircleAvatar(
                    backgroundColor: ColorScheme.fromSeed(
                        seedColor: palette.seed, brightness: brightness).primary,
                    radius: 9),
                  label: Text(palette.label),
                  onSelected: (selected) async {
                    if (!selected) return;
                    notifier.value = palette;
                    try {
                      final saved = await (await SharedPreferences.getInstance())
                          .setString(schoolPaletteKey(brightness), palette.name);
                      if (!saved) throw StateError('Preference not saved');
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Palette applied for this session; preference could not be saved.')));
                      }
                    }
                  },
                ),
            ]),
            const SizedBox(height: 12),
            _PalettePreview(palette: current, brightness: brightness),
          ]),
        ),
      ),
    );
  }
}

class _PalettePreview extends StatelessWidget {
  const _PalettePreview({required this.palette, required this.brightness});
  final SchoolPalette palette;
  final Brightness brightness;
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(seedColor: palette.seed, brightness: brightness);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: colors.surface,
        borderRadius: BorderRadius.circular(12), border: Border.all(color: colors.outlineVariant)),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Preview', style: TextStyle(color: colors.onSurface, fontWeight: FontWeight.w700)),
          Text('Background & accent', style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11)),
        ])),
        const SizedBox(width: 8),
        for (final color in [colors.primary, colors.secondary, colors.tertiary])
          Padding(padding: const EdgeInsets.only(left: 5),
            child: CircleAvatar(radius: 12, backgroundColor: color)),
      ]),
    );
  }
}

Future<void> loadSchoolTheme() async {
  try {
    final prefs=await SharedPreferences.getInstance();
    final stored=prefs.getString('school_theme');
    schoolLightPalette.value=SchoolPalette.parse(prefs.getString(schoolPaletteKey(Brightness.light)));
    schoolDarkPalette.value=SchoolPalette.parse(prefs.getString(schoolPaletteKey(Brightness.dark)));
    schoolThemeMode.value=ThemeMode.values.firstWhere((m)=>m.name==stored,orElse:()=>ThemeMode.system);
  } catch (_) {
    // The system setting remains available if local storage is unavailable.
  }
}

class SchoolSettingsButton extends StatelessWidget {
  const SchoolSettingsButton({super.key});
  @override
  Widget build(BuildContext context)=>IconButton(tooltip:'Settings',
    icon:const Icon(Icons.settings_outlined),
    onPressed:()=>Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>const SchoolSettingsPage())));
}

class SchoolSettingsPage extends StatelessWidget {
  const SchoolSettingsPage({super.key});
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Settings')),
    body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:640),
      child:ValueListenableBuilder<ThemeMode>(valueListenable:schoolThemeMode,builder:(context,mode,_)=>ListView(
        padding:const EdgeInsets.all(16),children:[
          if(_signedInUid() case final String uid) Card(child:ListTile(leading:AccountPicture(uid:uid,name:'Me'),
            title:const Text('Account picture'),subtitle:const Text('Upload, replace or remove your profile picture'),
            onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const AccountPicturePage())))),
          if(_signedInUid()!=null&&_signedInUid()!=schoolOwnerUid)Card(child:ListTile(leading:const Icon(Icons.description_outlined),title:const Text('My employment documents'),subtitle:const Text('For linked employees: signed contract and resignation letter'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const EmployeeDocumentsPage())))),
          if(_signedInUid()!=null)Card(child:ListTile(leading:const Icon(Icons.notifications_outlined),title:const Text('Automatic notices'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolAutomationNoticesPage())))),
          if(_signedInUid()!=null)Card(child:ListTile(leading:const Icon(Icons.fact_check_outlined),title:const Text('Notification diagnostics'),subtitle:const Text('Test Android push delivery and export a diagnostic report'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const NotificationDiagnosticsPage())))),
          if(_signedInUid()==schoolOwnerUid)Card(child:ListTile(leading:const Icon(Icons.settings_outlined),title:const Text('Automation & notifications'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolAutomationSettingsPage())))),
          if(_signedInUid()!=null)Card(child:ListTile(
            key:const Key('school_sync_settings'),
            leading:const Icon(Icons.sync_outlined),
            title:const Text('Storage & synchronization'),
            subtitle:const Text('Encrypted local records, download status and refresh controls'),
            onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolSyncSettingsPage())))),
          if(_signedInUid()==schoolOwnerUid)Card(child:ListTile(
            key:const Key('database_usage_settings'),
            leading:const Icon(Icons.insights_outlined),title:const Text('Database Usage'),
            subtitle:const Text('Local read, write and cache diagnostics'),
            onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const DatabaseUsagePage())))),
          if(_signedInUid()==schoolOwnerUid)Card(child:ListTile(key:const Key('school_backup_settings'),leading:const Icon(Icons.download_for_offline_outlined),title:const Text('Backup & Export'),subtitle:const Text('Manual JSON, Excel and CSV exports'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const BackupExportPage())))),
          if(_signedInUid()==schoolOwnerUid)Card(child:ListTile(leading:const Icon(Icons.verified_outlined),title:const Text('Authorized signatures & seals'),subtitle:const Text('Manage up to four signatures and three school badges in private R2 storage'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const AuthorizationSettingsPage())))),
          if(_signedInUid()==schoolOwnerUid)Card(child:ListTile(leading:const Icon(Icons.storage_outlined),title:const Text('Storage & notification cleanup'),subtitle:const Text('Firestore and Cloudflare R2 usage'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolStoragePage())))),
          if(_signedInUid()==schoolOwnerUid)Card(child:ListTile(leading:const Icon(Icons.auto_awesome),title:const Text('AI configuration'),subtitle:const Text('Device-only Gemini API key and model'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const AiConfigurationPage())))),
          Card(child:ListTile(leading:const Icon(Icons.monitor_heart_outlined),title:const Text('App error diagnostics'),subtitle:const Text('Local anonymous error counts and timestamps'),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const SchoolRuntimeDiagnosticsPage())))),
          Text('Appearance',style:Theme.of(context).textTheme.titleLarge),
          const Text('Choose how the school app looks on this device.'),
          const SizedBox(height:12),
          for(final choice in ThemeMode.values) Card(child:ListTile(
            leading:Icon(choice==ThemeMode.system?Icons.brightness_auto_outlined:choice==ThemeMode.dark?Icons.dark_mode_outlined:Icons.light_mode_outlined),
            title:Text(choice==ThemeMode.system?'Follow system':choice==ThemeMode.dark?'Dark theme':'Light theme'),
            trailing:Icon(choice==mode?Icons.check_circle:Icons.radio_button_unchecked),
            onTap:() async {
              schoolThemeMode.value=choice;
              try {await (await SharedPreferences.getInstance()).setString('school_theme',choice.name);}
              catch(_) {if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Theme applied for this session; preference could not be saved.')));}
            })),
          const SizedBox(height: 12),
          const SchoolPalettePicker(brightness: Brightness.light),
          const SchoolPalettePicker(brightness: Brightness.dark),
          const SizedBox(height:8),
          const SchoolLegalLinks(),
        ]))),
    ));
}


/// Manages general downloaded records, never cloud records or queued teacher uploads.
class SchoolSyncSettingsPage extends StatelessWidget {
  const SchoolSyncSettingsPage({super.key});
  String _size(int bytes){
    if(bytes<1024)return '$bytes B';
    if(bytes<1048576)return '${(bytes/1024).toStringAsFixed(1)} KB';
    return '${(bytes/1048576).toStringAsFixed(2)} MB';
  }
  String _time(BuildContext context,DateTime value){
    final local=value.toLocal();
    final format=MaterialLocalizations.of(context);
    return '${format.formatShortDate(local)} · ${format.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  }
  Future<void> _clear(BuildContext context,SchoolSyncSession sync)async{
    final confirmed=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      title:const Text('Clear downloaded records?'),
      content:const Text('This clears general downloaded records and their download preferences, and pauses general synchronization for this session. It does not remove cloud records, teacher rosters or pending attendance and marks.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Clear and pause')),
      ],
    ));
    if(confirmed==true&&context.mounted){
      sync.setEnabled(false);
      final cleared=await SchoolDownloads.instance.clearAndPause();
      if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(cleared?
        'General cache cleared. Synchronization paused.':'Synchronization paused. Local file removal could not be fully verified.')));
    }
  }
  Future<void> _category(BuildContext context,SchoolDownloads downloads,SchoolSyncSession sync,String key,bool enabled)async{
    if(!enabled){
      final confirmed=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
        title:Text('Remove downloaded $key?'),
        content:const Text('Only the local read-only copy will be removed. Live records and teacher upload jobs remain untouched.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Disable & remove'))]));
      if(confirmed!=true||!context.mounted)return;
    }
    final saved=await downloads.setCategoryEnabled(key,enabled);
    if(!context.mounted)return;
    final queued=saved&&enabled&&sync.saveLiveDownload(key);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(!saved?
      'Could not complete the download preference change. Check storage status.':
      enabled?(queued?'Download enabled. Saving verified records.':'Download enabled. Waiting for verified server data.'):
      'Local download disabled and removed.')));
  }
  Future<void> _retention(BuildContext context,SchoolDownloads downloads,SchoolSyncSession sync,int days)async{
    final saved=await downloads.setRetentionDays(days);
    if(!context.mounted)return;
    if(saved){
      for(final key in downloads.categories){
        if(downloads.categoryEnabled(key)&&downloads.category(key)==null)sync.saveLiveDownload(key);
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(saved?
      'Local retention set to $days day(s).':'Could not complete retention change. Check storage status.')));
  }
  Future<void> _history(BuildContext context,SchoolDownloads downloads,SchoolSyncSession sync,SchoolHistoryPeriod period)async{
    final uid=_signedInUid();
    if(uid==null||!downloads.canManageDownloads||!downloads.serverVerified)return;
    var selection=SchoolDownloadHistory(period:period);
    try{
      if(period==SchoolHistoryPeriod.custom){
        final today=DateUtils.dateOnly(DateTime.now());
        final previous=downloads.history;
        final initial=previous.period==SchoolHistoryPeriod.custom&&previous.valid?
          DateTimeRange(start:previous.start!,end:previous.end!):DateTimeRange(start:today.subtract(const Duration(days:29)),end:today);
        final dates=await showDateRangePicker(context:context,firstDate:DateTime(2000),lastDate:DateTime(2100,12,31),
          initialDateRange:initial,helpText:'Select download history dates');
        if(dates==null||!context.mounted||_signedInUid()!=uid)return;
        selection=SchoolDownloadHistory(period:period,start:dates.start,end:dates.end);
      }else if(period==SchoolHistoryPeriod.academicYear){
        final snapshot=await FirebaseFirestore.instance.collection('academic_years')
          .where('status',isEqualTo:'active').limit(2).get(const GetOptions(source:Source.server))
          .timeout(const Duration(seconds:15));
        if(!context.mounted||_signedInUid()!=uid)return;
        if(snapshot.docs.length!=1)throw StateError('Register exactly one active academic year in the school calendar.');
        final year=snapshot.docs.single.data();
        selection=SchoolDownloadHistory(period:period,start:schoolHistoryDate(year['start']),
          end:schoolHistoryDate(year['end']),academicLabel:year['title']?.toString());
        if(!selection.valid)throw StateError('The active academic year has invalid dates.');
      }
      if(!context.mounted||_signedInUid()!=uid)return;
      final saved=await downloads.setHistory(selection);
      if(!context.mounted||_signedInUid()!=uid)return;
      if(saved){
        for(final key in downloads.categories.where(schoolHistoryCategory)){
          if(downloads.categoryEnabled(key))sync.saveLiveDownload(key);
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(saved?
        'History period saved. Matching verified records are being downloaded.':
        'History period could not be fully saved. Check storage status.')));
    }catch(error){
      if(context.mounted&&_signedInUid()==uid)ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:Text(error is StateError?error.message.toString():'Unable to verify the academic year. Check connectivity and calendar access.')));
    }
  }
  @override Widget build(BuildContext context){
    final sync=SchoolSyncSession.instance;
    final downloads=SchoolDownloads.instance;
    return Scaffold(
      appBar:AppBar(title:const Text('Storage & synchronization')),
      body:SafeArea(top:false,child:Center(child:ConstrainedBox(
        constraints:const BoxConstraints(maxWidth:720),
        child:ListenableBuilder(listenable:Listenable.merge([sync,downloads]),builder:(context,_){
          final categories=downloads.supported?downloads.categories:sync.categories;
          final counts=sync.counts;
          final updated=sync.updated;
          final errors=sync.errors;
          final total=counts.values.fold<int>(0,(sum,count)=>sum+count);
          final last=updated.values.fold<DateTime?>(null,(latest,value)=>latest==null||value.isAfter(latest)?value:latest);
          final active=sync.enabled&&categories.isNotEmpty;
          final localTotal=categories.fold<int>(0,(sum,key)=>sum+(downloads.category(key)?.rows.length??0));
          final status=!sync.enabled?'Paused':categories.isEmpty?'No configured downloads':!downloads.serverVerified&&downloads.supported?'Offline / awaiting account verification':errors.isNotEmpty||downloads.errors.isNotEmpty?'Some downloads unavailable':updated.length==categories.length?'Up to date':'Waiting for server verification';
          return ListView(padding:const EdgeInsets.all(16),children:[
            Card(child:Column(children:[
              SwitchListTile(
                key:const Key('school_sync_enabled'),
                title:const Text('Automatic synchronization'),
                subtitle:const Text('General synchronization for this session. Turning it off clears general downloads and preferences, not queued teacher uploads.'),
                value:sync.enabled,onChanged:downloads.policyBusy?null:(value)async{
                  if(value){downloads.resume();sync.setEnabled(true);}
                  else{await _clear(context,sync);}
                }),
              const Divider(height:1),
              ListTile(leading:const Icon(Icons.sync),title:const Text('Status'),subtitle:Text(status)),
              ListTile(leading:const Icon(Icons.memory_outlined),title:const Text('Session cache'),subtitle:Text('$total records · ${_size(sync.estimatedBytes)} estimated data size')),
              ListTile(leading:const Icon(Icons.sensors),title:const Text('Active shared listeners'),
                subtitle:Text('${sync.activeListenerCount} session queries · excludes independent screen queries')),
              if(_signedInUid()==schoolOwnerUid)SwitchListTile(
                key:const Key('school_sync_on_demand'),title:const Text('Reduce background directory and academic reads'),
                subtitle:const Text('Enabled by default for each session. Load directories and academic lists when opened or downloaded. Financial and attendance history loads on demand for supported roles; unused listeners close after 30 seconds.'),
                value:sync.onDemandDirectories,
                onChanged:sync.enabled&&sync.verified?(value)=>sync.setOnDemandDirectories(value):null),

              if(downloads.supported)ListTile(leading:const Icon(Icons.lock_outline),title:const Text('Encrypted local downloads'),subtitle:Text('$localTotal available records · ${_size(downloads.diskBytes)} on disk'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>const DownloadedSchoolRecordsPage()))),
              if(OfflineAttendance.supported&&_signedInUid()!=null)const SchoolUploadStorageTile(),
              ListTile(leading:const Icon(Icons.schedule_outlined),title:const Text('Last successful synchronization'),subtitle:Text(last==null?'Not yet synchronized':_time(context,last))),
              Padding(padding:const EdgeInsets.fromLTRB(16,8,16,16),child:Wrap(spacing:8,runSpacing:8,children:[
                FilledButton.icon(key:const Key('school_sync_refresh'),onPressed:active&&!downloads.policyBusy&&(!downloads.supported||downloads.serverVerified)?sync.restart:null,icon:const Icon(Icons.refresh),label:const Text('Restart active sync')),
                OutlinedButton.icon(key:const Key('school_sync_clear'),onPressed:!downloads.policyBusy&&(sync.enabled||total>0||downloads.diskBytes>0)?()=>_clear(context,sync):null,icon:const Icon(Icons.delete_outline),label:const Text('Clear cache')),
              ])),
            ])),
            const SizedBox(height:16),
            if(downloads.supported)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(
              crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                Text('Local download preferences',style:Theme.of(context).textTheme.titleMedium),
                const SizedBox(height:8),
                DropdownButtonFormField<int>(
                  key:ValueKey('download_retention_${downloads.retentionDays}'),initialValue:downloads.retentionDays,
                  decoration:const InputDecoration(labelText:'Maximum age of a downloaded copy',border:OutlineInputBorder()),
                  items:schoolDownloadRetentionOptions.map((days)=>DropdownMenuItem(value:days,child:Text('$days day(s)'))).toList(),
                  onChanged:downloads.canManageDownloads?(days){if(days!=null)_retention(context,downloads,sync,days);}:null),
                const SizedBox(height:6),
                const Text('Retention controls how long a copy is valid. The account verification limit stays seven days.'),
                const SizedBox(height:14),
                InputDecorator(
                  decoration:const InputDecoration(labelText:'Download history period',border:OutlineInputBorder()),
                  child:DropdownButtonHideUnderline(child:DropdownButton<SchoolHistoryPeriod>(
                    key:const Key('download_history_period'),value:downloads.history.period,isExpanded:true,isDense:true,
                    items:SchoolHistoryPeriod.values.map((period)=>DropdownMenuItem(value:period,
                      child:Text(period.label,overflow:TextOverflow.ellipsis))).toList(),
                    onChanged:downloads.canManageDownloads&&downloads.serverVerified?
                      (period){if(period!=null)_history(context,downloads,sync,period);}:null))),
                if(downloads.history.bounds(schoolHistoryNow()) case final range?)
                  Padding(padding:const EdgeInsets.only(top:6),child:Text(
                    '${schoolHistoryDateKey(range.start)} to ${schoolHistoryDateKey(range.end)}${downloads.history.academicLabel==null?'':' · ${downloads.history.academicLabel}'}')),
                if(downloads.history.period==SchoolHistoryPeriod.custom||downloads.history.period==SchoolHistoryPeriod.academicYear)
                  Align(alignment:Alignment.centerLeft,child:TextButton.icon(
                    onPressed:downloads.canManageDownloads&&downloads.serverVerified?
                      ()=>_history(context,downloads,sync,downloads.history.period):null,
                    icon:const Icon(Icons.calendar_today_outlined),label:Text(
                      downloads.history.period==SchoolHistoryPeriod.custom?'Change dates':'Refresh academic year'))),
                const SizedBox(height:6),
                const Text('Parent attendance and paid fee/salary history use the selected period in server queries. Outstanding fee and salary balances are kept from all months. Download copies remain bounded and read only. Other history still filters locally; directories and teacher marking caches are separate.'),
                if(downloads.policyBusy)const LinearProgressIndicator(),
                if(downloads.errors['Download preferences'] case final error?)Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
                if(downloads.errors['Storage'] case final error?)Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
              ],
            ))),
            const SizedBox(height:12),
            Text('Downloaded categories',style:Theme.of(context).textTheme.titleLarge),
            const SizedBox(height:6),
            if(downloads.supported)const Text('Switch off a local download to reclaim storage. Live access continues under existing school permissions.'),
            const SizedBox(height:8),
            if(categories.isEmpty)const Card(child:ListTile(title:Text('No synchronization categories configured'),subtitle:Text('Downloads depend on your verified school account and role.'))),
            for(final category in categories)
              Card(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[ListTile(
                leading:Icon(errors.containsKey(category)?Icons.error_outline:updated.containsKey(category)?Icons.check_circle_outline:Icons.sync),
                title:Text(category),
                subtitle:Text(!sync.enabled?'Paused':downloads.supported&&!downloads.categoryEnabled(category)?'Local download disabled':downloads.errors[category]??errors[category]??(downloads.category(category)!=null?'${downloads.category(category)!.rows.length} downloaded records · ${_time(context,downloads.category(category)!.savedAt)}':updated[category]==null?'Waiting for verified data':'${counts[category]??0} session records · ${_time(context,updated[category]!)}')),
                onTap:downloads.category(category)==null?null:()=>Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>DownloadedSchoolRecordsPage(initialCategory:category))),
              ),
              if(sync.isDeferredCategory(category)&&!sync.hasLiveCategory(category))
                Padding(padding:const EdgeInsets.symmetric(horizontal:16,vertical:4),child:Text(
                  'On-demand mode: live records load when needed. Offline copies may be older.',
                  style:Theme.of(context).textTheme.bodySmall)),
              if(sync.financeFallbackCategories.contains(category))Padding(
                padding:const EdgeInsets.symmetric(horizontal:16,vertical:4),
                child:Text('Compatibility query: required finance index is not ready. More records may be read. Use Sync now after indexes become ready.',
                  style:TextStyle(color:Theme.of(context).colorScheme.error))),
              if(downloads.supported&&schoolHistoryCategory(category))Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Text(schoolFinanceHistoryCategory(category)?'Paid history: ${downloads.history.label} · outstanding: all months':'History: ${downloads.history.label}',style:Theme.of(context).textTheme.bodySmall)),
              if(downloads.supported)SwitchListTile(
                key:ValueKey('download_category_$category'),dense:true,
                title:const Text('Keep offline copy'),
                subtitle:Text('${_size(downloads.categoryBytes[category]??0)} encrypted files'),
                value:downloads.categoryEnabled(category),
                onChanged:downloads.canManageDownloads?(enabled)=>_category(context,downloads,sync,category,enabled):null),
              if(downloads.supported&&downloads.categoryEnabled(category))Padding(
                padding:const EdgeInsets.fromLTRB(16,0,16,8),
                child:Align(alignment:Alignment.centerLeft,child:OutlinedButton.icon(
                  onPressed:downloads.canManageDownloads&&sync.canRequestDownload(category)&&!sync.directoryPilotBusy(category)?(){
                    if(sync.saveLiveDownload(category))ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Requesting a verified download. Check category status.')));
                  }:null,
                  icon:const Icon(Icons.download_outlined),label:Text(sync.waitingForDownload(category)?'Verifying…':'Download now')))),

              if(sync.directoryPilotAvailable&&const ['Students','Staff','Classes'].contains(category)&&downloads.categoryEnabled(category))
                Padding(padding:const EdgeInsets.fromLTRB(16,0,16,12),child:Column(
                  crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Text(sync.directoryPilotActive(category)?
                      'Directory journal pilot: offline copy updates when you refresh below. Live records remain unchanged.':
                      'Optional directory journal pilot. Uses an ordinary verified download if the journal is unavailable.',
                      style:Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height:6),
                    OutlinedButton.icon(
                      key:ValueKey('directory_pilot_$category'),
                      onPressed:sync.canRefreshDirectory(category)?()async{
                        final uid=_signedInUid();
                        final ok=await sync.refreshPilotDirectory(category);
                        if(context.mounted&&_signedInUid()==uid)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(ok?
                          'Directory journal checked and encrypted copy saved.':
                          'Journal unavailable or superseded. Ordinary verified download used if available.')));
                      }:null,
                      icon:const Icon(Icons.sync_outlined),
                      label:Text(sync.directoryPilotBusy(category)?'Checking journal…':'Refresh directory journal')),
                    if(sync.directoryPilotActive(category))TextButton(
                      onPressed:!sync.directoryPilotBusy(category)&&sync.hasLiveCategory(category)?(){
                        sync.saveLiveDownload(category);
                      }:null,child:const Text('Return to automatic downloads')),
                  ])),
              if(downloads.stats[category] case final stats?)
                Padding(padding:const EdgeInsets.fromLTRB(16,0,16,12),
                  child:Text(
                    'Last check: ${_time(context,stats.checkedAt)} · +${stats.delta.added} new · ${stats.delta.modified} changed · ${stats.delta.removed} removed\n'
                    '${stats.shardsWritten} encrypted data chunks written · ${stats.checkpointWritten?'Checkpoint updated':'No disk rewrite needed'}',
                    style:Theme.of(context).textTheme.bodySmall)),
              ])),
            const SizedBox(height:12),
            const Text('General disk totals include encrypted manifests and data chunks, so they may exceed the sum of category sizes. Expired copies are hidden immediately when checked and pruned on cache initialization or retention changes. Storage excludes attachments and unrelated app files. Financial transactions, edits and result publication require live verification.'),
          ]);
        }),
      ))),
    );
  }
}


/// Dedicated snapshot viewer: deliberately has no edit, payment, submission,
/// printing or export actions. Never supplies stale data to business logic.
class DownloadedSchoolRecordsPage extends StatefulWidget {
  const DownloadedSchoolRecordsPage({super.key,this.initialCategory});
  final String? initialCategory;
  @override State<DownloadedSchoolRecordsPage> createState()=>_DownloadedSchoolRecordsPageState();
}
class _DownloadedSchoolRecordsPageState extends State<DownloadedSchoolRecordsPage> {
  String? _selected;
  String _search='';
  @override void initState(){super.initState();_selected=widget.initialCategory;}
  String _label(String key){
    const labels={'fullName':'Name','studentName':'Student','staffName':'Staff','classId':'Class',
      'className':'Class','rollNo':'Roll no.','admissionNo':'Admission no.','staffNo':'Staff no.',
      'amountMinor':'Amount','paidMinor':'Paid','examDate':'Exam date','dueDate':'Due date',
      'maxMarks':'Maximum marks','resultStatus':'Result status','roleType':'Role'};
    return labels[key]??(key.isEmpty?key:key[0].toUpperCase()+key.substring(1));
  }
  String _value(String key,Object? value){
    if(value is num&&(key=='amountMinor'||key=='paidMinor'))return 'PKR ${(value/100).toStringAsFixed(2)}';
    if(key=='active'&&value is bool)return value?'Yes':'No';
    return value?.toString()??'';
  }
  String _title(Map<String,dynamic> row){
    for(final key in ['fullName','name','title','studentName','staffName','subject','date','id']){
      final value=row[key]?.toString()??'';
      if(value.isNotEmpty)return value;
    }
    return 'Downloaded record';
  }
  @override Widget build(BuildContext context){
    final downloads=SchoolDownloads.instance;
    return Scaffold(appBar:AppBar(title:const Text('Downloaded school records')),
      body:ListenableBuilder(listenable:downloads,builder:(context,_){
        final categories=downloads.categories;
        final selected=categories.contains(_selected)?_selected:(categories.isEmpty?null:categories.first);
        final data=selected==null?null:downloads.category(selected);
        final needle=_search.trim().toLowerCase();
        final rows=(data?.rows??const <Map<String,dynamic>>[]).where((row)=>
          needle.isEmpty||row.values.any((value)=>value.toString().toLowerCase().contains(needle))).toList();
        return Column(children:[
          Padding(padding:const EdgeInsets.fromLTRB(16,12,16,6),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Text('Read-only local copies. Records may have changed on the server.'),
            const SizedBox(height:8),
            if(categories.isNotEmpty)DropdownButtonFormField<String>(
              key:ValueKey(selected),initialValue:selected,isExpanded:true,
              decoration:const InputDecoration(labelText:'Category',border:OutlineInputBorder()),
              items:categories.map((name)=>DropdownMenuItem(value:name,child:Text(name,overflow:TextOverflow.ellipsis))).toList(),
              onChanged:(value)=>setState(()=>_selected=value)),
            if(data!=null)...[
              const SizedBox(height:8),
              Text('${data.rows.length} downloaded · ${data.savedAt.toLocal().toString().substring(0,16)}'),
              if(data.truncated)const Text('This is a bounded snapshot, not a complete historical register.'),
              const SizedBox(height:8),
              TextField(decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search downloaded records'),
                onChanged:(value)=>setState(()=>_search=value)),
            ],
          ])),
          if(data==null)Expanded(child:Center(child:Padding(padding:const EdgeInsets.all(24),child:Text(
            downloads.paused?'Downloads are paused. Enable synchronization in settings.':
            (selected==null?null:downloads.errors[selected])??'No valid downloaded records. Connect to verify your account and download this category.',
            textAlign:TextAlign.center)))),
          if(data!=null&&rows.isEmpty)const Expanded(child:Center(child:Text('No matching downloaded records'))),
          if(data!=null&&rows.isNotEmpty)Expanded(child:ListView.builder(
            padding:const EdgeInsets.fromLTRB(12,4,12,16),itemCount:rows.length,
            itemBuilder:(context,index){
              final row=rows[index];
              final details=row.entries.where((e)=>e.key!='id'&&e.value!=null&&e.value.toString().isNotEmpty)
                .map((e)=>'${_label(e.key)}: ${_value(e.key,e.value)}').join(' · ');
              return Card(child:ListTile(title:Text(_title(row)),subtitle:Text(details.isEmpty?(row['id']?.toString()??''):details)));
            })),
        ]);
      }));
  }
}
