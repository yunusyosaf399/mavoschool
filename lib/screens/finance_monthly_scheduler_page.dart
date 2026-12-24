import 'package:flutter/material.dart';

import '../data/finance_models.dart';
import '../data/finance_repository.dart';
import '../data/finance_scheduler_models.dart';
import '../data/finance_schedule_zones.dart';
import '../data/school_errors.dart';

/// Owner/principal preferences. Activation is only real when backend heartbeats
/// are present; mobile never generates scheduled bills on a timer.
class FinanceMonthlySchedulerPage extends StatefulWidget {
  const FinanceMonthlySchedulerPage({
    super.key,
    required this.repository,
    this.embedded=false,this.onBack,
  });

  final FinanceRepository repository;
  final bool embedded;
  final VoidCallback? onBack;

  @override
  State<FinanceMonthlySchedulerPage> createState() =>
      _FinanceMonthlySchedulerPageState();
}

class _FinanceMonthlySchedulerPageState
    extends State<FinanceMonthlySchedulerPage> {
  bool _loading = true;
  bool _saving = false;
  Object? _error;
  FinanceAutomationSnapshot? _saved;
  Map<String, FinanceAutomationPreference> _preferences = {};
  Map<String, FinanceAutomationPlan> _plans = {};

  @override
  void initState() {
    super.initState();
    _reload(initial: true);
  }

  Future<void> _reload({bool initial = false}) async {
    if (!initial) setState(() => _loading = true);
    try {
      final snapshot = await widget.repository.loadFinanceAutomation();
      if (!mounted) return;
      setState(() {
        _saved = snapshot;
        _preferences = {...snapshot.preferences};
        _plans = {for (final item in snapshot.plans) item.id: item};
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    if (_saving || _loading) return;
    setState(() => _saving = true);
    try {
      if(widget.repository.tenant!=null){
        final saved=_saved;if(saved==null)throw StateError('Reload schedule settings.');
        await widget.repository.saveTenantAutomation(saved,_preferences,_plans);
      }else{
      await widget.repository.saveGenerationSchedules(_preferences);
      final original = {
        for (final plan in _saved?.plans ?? <FinanceAutomationPlan>[])
          plan.id: plan,
      };
      for (final plan in _plans.values.where((p) => p.active)) {
        final old = original[plan.id];
        if (old != null && old.cloudflareConfigured &&
            old.scheduleDay == plan.scheduleDay &&
            old.scheduleTimeZone==plan.scheduleTimeZone && old.scheduleMinute==plan.scheduleMinute &&
            old.automaticEnabled == plan.automaticEnabled) continue;
        await widget.repository.saveRecurringAutomation(
          planId: plan.id,
          scheduleDay: plan.scheduleDay,
          automaticEnabled: plan.automaticEnabled,
          scheduleTimeZone:plan.scheduleTimeZone,scheduleMinute:plan.scheduleMinute,
        );
      }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(widget.repository.tenant==null?'Monthly schedules saved. Cloudflare checks enabled schedules automatically.':'School schedules saved. Automatic execution requires the deployed worker.'),
      ));
      await _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(schoolErrorMessage(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final registered=widget.repository.tenant!=null;
    final workerOnline = _saved?.workerConnected(DateTime.now()) ?? false;
    final expensePlans = _plans.values.where((p) => p.active).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading:!widget.embedded,
        leading:widget.embedded?IconButton(tooltip:'Back to expense setup',onPressed:_saving?null:widget.onBack,icon:const Icon(Icons.arrow_back)):null,
        title: const Text('Monthly Finance Scheduler'),
        actions: [
          IconButton(
            tooltip: 'Reload schedule settings',
            onPressed: _loading || _saving ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(schoolErrorMessage(_error!)),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _reload, child: const Text('Retry')),
                  ]),
                ))
              : ListView(
                  key: const Key('finance_scheduler_page'),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: [
                    Text('Automatic monthly generation',
                        style: theme.textTheme.titleLarge),
                    const SizedBox(height: 7),
                    const Text('Tuition, transport, teacher salaries and '
                        'monthly expenses generate unpaid bills only. '
                        'Actual payments create separate credit/debit receipts.'),
                    const SizedBox(height: 12),
                    Card(child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Icon(workerOnline
                                ? Icons.cloud_done_outlined
                                : Icons.cloud_off_outlined),
                            const SizedBox(width: 10),
                            Expanded(child: Text(
                              workerOnline
                                  ? 'Automatic worker online'
                                  : 'Automatic execution not active',
                              key: const Key('finance_scheduler_worker_status'),
                              style: theme.textTheme.titleSmall,
                            )),
                          ]),
                          const SizedBox(height: 8),
                          Text(workerOnline
                              ? 'The trusted worker has recently checked '
                                'your monthly schedule.'
                              : 'Preferences can be saved, but automatic '
                                'execution has no recent worker heartbeat. '
                                'Refresh to check the worker; manual generation remains available.',
                            style: theme.textTheme.bodySmall),
                          const SizedBox(height: 7),
                          Text(registered?'The shared worker checks every 10 minutes and processes schools in bounded batches. Each job uses its saved local time; days 29–31 fall back to the last day. A future Pakistan accounting month waits until that month begins. Missed runs can catch up within the same month.':'Cloudflare checks every 10 minutes. Each enabled job uses its saved local date and time. Days 29–31 fall back to the last day in shorter months. Missed runs catch up in the same month.',style:const TextStyle(fontSize:12)),
                          if(registered&&_saved?.lastRunSucceeded==false)const Text('Some jobs failed in the last check. Review setup and retry through the next scheduled check or manual generation.'),
                        ],
                      ),
                    )),
                    const SizedBox(height: 18),
                    Text('Fees and teacher salaries',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    const Text('Enable the types you want to generate '
                        'automatically and select a monthly day, time and time zone.'),
                    const SizedBox(height: 8),
                    for (final key in financeSchedulerCategories.keys)
                      if (_preferences.containsKey(key))
                        _SchedulerRow(
                          key: Key('scheduler_row_$key'),
                          title: financeSchedulerCategories[key]!,
                          subtitle: key == 'tuition'
                              ? 'Fixed class tuition rates'
                              : key == 'transport'
                                  ? 'Individual student transport rates'
                                  : 'Active teachers with salary setup',
                          day: _preferences[key]!.scheduleDay,
                          zone:_preferences[key]!.scheduleTimeZone,minute:_preferences[key]!.scheduleMinute,
                          onZone:(zone)=>setState(()=>_preferences[key]=_preferences[key]!.copyWith(scheduleTimeZone:zone)),
                          onMinute:(minute)=>setState(()=>_preferences[key]=_preferences[key]!.copyWith(scheduleMinute:minute)),
                          enabled: _preferences[key]!.automaticEnabled,
                          onDay: (day) => setState(() {
                            _preferences[key] =
                                _preferences[key]!.copyWith(scheduleDay: day);
                          }),
                          onEnabled: (enabled) => setState(() {
                            _preferences[key] = _preferences[key]!
                                .copyWith(automaticEnabled: enabled);
                          }),
                        ),
                    const SizedBox(height: 18),
                    Text('Recurring monthly expenses',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: 6),
                    const Text('Each active expense plan can have '
                        'its own date, time, time zone and automatic switch.'),
                    const SizedBox(height: 8),
                    if (expensePlans.isEmpty)
                      const Card(child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No monthly expense plans yet. '
                            'Create one in the Expenses tab.'),
                      )),
                    for (final plan in expensePlans)
                      _SchedulerRow(
                        key: Key('scheduler_expense_${plan.id}'),
                        title: plan.name,
                        subtitle: financeMoney(plan.amountMinor),
                        day: plan.scheduleDay,
                        zone:plan.scheduleTimeZone,minute:plan.scheduleMinute,
                        onZone:(zone)=>setState(()=>_plans[plan.id]=_plans[plan.id]!.copyWith(scheduleTimeZone:zone)),
                        onMinute:(minute)=>setState(()=>_plans[plan.id]=_plans[plan.id]!.copyWith(scheduleMinute:minute)),
                        enabled: plan.automaticEnabled,
                        onDay: (day) => setState(() {
                          _plans[plan.id] = plan.copyWith(scheduleDay: day);
                        }),
                        onEnabled: (enabled) => setState(() {
                          _plans[plan.id] =
                              plan.copyWith(automaticEnabled: enabled);
                        }),
                      ),
                    if(registered)...[
                      const SizedBox(height:18),Text('Recent execution history',style:theme.textTheme.titleMedium),
                      if(_saved?.runs.isEmpty??true)const Text('No verified execution records yet.'),
                      for(final run in _saved?.runs??const <FinanceSchedulerRun>[])ListTile(dense:true,title:Text((financeSchedulerCategories[run.category]??_plans[run.category.replaceFirst('expense_','')]?.name??run.category)+' · '+run.month),subtitle:Text('New: ${run.created} · Existing: ${run.existing} · Missing setup: ${run.missingSetup} · Checked: ${run.checked}'),trailing:Text(run.status=='success'?'Completed':run.status=='running'?'In progress':run.status)),
                    ],
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      key: const Key('finance_save_scheduler'),
                      onPressed: _saving ? null : _save,
                      icon: const Icon(Icons.save_outlined),
                      label: Text(_saving
                          ? 'Saving…' : 'Save monthly schedules'),
                    ),
                    const SizedBox(height: 12),
                    Text('Existing bills, balances and receipts are never '
                        'overwritten. Enabling a schedule whose time has already passed '
                        'can generate this month’s missing bills at the next check.',
                      style: theme.textTheme.bodySmall),
                  ],
                ),
    );
  }
}

class _SchedulerRow extends StatelessWidget {
  const _SchedulerRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.day,
    required this.enabled,
    required this.onDay,
    required this.onEnabled,
    required this.zone,required this.minute,required this.onZone,required this.onMinute,
  });

  final String title;
  final String subtitle;
  final int day;
  final bool enabled;
  final String zone;
  final int minute;
  final ValueChanged<String> onZone;
  final ValueChanged<int> onMinute;
  final ValueChanged<int> onDay;
  final ValueChanged<bool> onEnabled;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SwitchListTile.adaptive(
          dense: true,
          contentPadding: EdgeInsets.zero,
          value: enabled,
          onChanged: onEnabled,
          title: Text(title,
            style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(subtitle),
        ),
        Row(children: [
          const Expanded(child: Text('Generate monthly on',
              style: TextStyle(fontSize: 12))),
          DropdownButton<int>(
            value: day,
            items: [
              for (var n = 1; n <= 31; n++)
                DropdownMenuItem(value: n, child: Text('Day $n')),
            ],
            onChanged: (v) {
              if (v != null) onDay(v);
            },
          ),
        ]),
        Row(children:[
          const Expanded(child:Text('Trigger time',style:TextStyle(fontSize:12))),
          TextButton.icon(icon:const Icon(Icons.schedule,size:18),label:Text(financeScheduleClock(minute)),
            onPressed:()async{
              final t=await showTimePicker(context:context,initialTime:TimeOfDay(hour:minute~/60,minute:minute%60));
              if(t!=null&&context.mounted)onMinute(t.hour*60+t.minute);
            }),
        ]),
        Row(children:[
          const Text('Time zone',style:TextStyle(fontSize:12)),
          const SizedBox(width:8),
          Expanded(child:TextButton.icon(icon:const Icon(Icons.public,size:18),
            label:Text(zone.replaceAll('_',' '),overflow:TextOverflow.ellipsis),
            onPressed:()async{
              final value=await showDialog<String>(context:context,builder:(_)=>FinanceScheduleZonePicker(selected:zone));
              if(value!=null&&context.mounted)onZone(value);
            })),
        ]),
        Text(enabled ? 'Automatic · saved local time' : 'Manual only',
          style: Theme.of(context).textTheme.labelSmall),
      ]),
    ),
  );
}

class FinanceScheduleZonePicker extends StatefulWidget {
  const FinanceScheduleZonePicker({super.key,required this.selected});
  final String selected;
  @override State<FinanceScheduleZonePicker> createState()=>_FinanceScheduleZonePickerState();
}
class _FinanceScheduleZonePickerState extends State<FinanceScheduleZonePicker>{
  String search='';
  @override Widget build(BuildContext context){
    final aliases={'Asia/Riyadh':'Saudi Arabia Makkah Jeddah','Asia/Karachi':'Pakistan Islamabad Lahore','Asia/Dubai':'United Arab Emirates UAE','Europe/Vienna':'Austria','Asia/Kolkata':'India','Asia/Dhaka':'Bangladesh','Asia/Kathmandu':'Nepal','Asia/Shanghai':'China','Asia/Tokyo':'Japan'};
    final rows=financeScheduleZones.where((z)=>('${z.replaceAll('_',' ')} ${aliases[z]??''}').toLowerCase().contains(search)).toList();
    return AlertDialog(title:const Text('Choose schedule time zone'),content:SizedBox(width:420,height:400,child:Column(children:[
      TextField(autofocus:true,decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search country or city'),onChanged:(v)=>setState(()=>search=v.trim().toLowerCase())),
      const SizedBox(height:8),Expanded(child:ListView.builder(itemCount:rows.length,itemBuilder:(context,i){final z=rows[i];return ListTile(dense:true,title:Text(z.replaceAll('_',' ')),subtitle:aliases[z]==null?null:Text(aliases[z]!),trailing:z==widget.selected?const Icon(Icons.check):null,onTap:()=>Navigator.pop(context,z));})),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel'))]);
  }
}
