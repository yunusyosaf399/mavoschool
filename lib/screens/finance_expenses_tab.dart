import 'package:flutter/material.dart';
import '../data/finance_models.dart';
import '../data/finance_repository.dart';
import '../data/finance_scheduler_models.dart';
import '../data/finance_schedule_zones.dart';
import '../data/school_errors.dart';
import 'finance_common.dart';
import 'finance_monthly_scheduler_page.dart';
import 'finance_fees_tab.dart';

class FinanceExpensesTab extends StatefulWidget {
  const FinanceExpensesTab({super.key,required this.repository,this.initialAction=''});
  final FinanceRepository repository;
  final String initialAction;
  @override State<FinanceExpensesTab> createState()=>_FinanceExpensesTabState();
}

class _FinanceExpensesTabState extends State<FinanceExpensesTab>{
  String _status='all';
  DateTime get _schoolNow=>widget.repository.tenant==null?DateTime.now():DateTime.now().toUtc().add(const Duration(hours:5));
  late String? _month=financeMonth(_schoolNow);
  String? _setup;
  bool _formBusy=false,_loading=false;
  Object? _error;
  int _generation=0;
  FinanceOutstandingPager? _bills,_direct;
  List<FinanceBill> _rows=[];
  Future<List<FinanceAutomationPlan>>? _plans;
  final _scroll=ScrollController();
  bool get _more=>(_bills?.hasMore??false)||(_direct?.hasMore??false);
  @override void initState(){
    super.initState();
    _scroll.addListener(_scrollMore);
    if(widget.initialAction=='directExpense')_setup='direct';
    if(widget.initialAction=='monthlyExpense')_setup='monthly';
    if(_setup==null)_reload();else if(_setup=='monthly')_plans=_fetchPlans();
  }
  @override void didUpdateWidget(covariant FinanceExpensesTab oldWidget){
    super.didUpdateWidget(oldWidget);
    if(!identical(oldWidget.repository,widget.repository)){
      _setup=null;_formBusy=false;_plans=null;_reload();
    }
  }
  @override void dispose(){_generation++;_scroll.dispose();super.dispose();}
  void _scrollMore(){
    if(_scroll.hasClients&&_scroll.position.maxScrollExtent>0&&_scroll.position.extentAfter<180&&!_loading&&_error==null&&_more)_next();
  }
  void _reload(){
    _generation++;
    setState((){
      _rows=[];_loading=false;_error=null;_bills=null;_direct=null;
      try{
        _bills=widget.repository.expenseRegisterPager(direct:false,month:_month,status:_status);
        if(_status!='outstanding')_direct=widget.repository.expenseRegisterPager(direct:true,month:_month,status:_status);
      }catch(e){_error=e;}
    });
    if(_scroll.hasClients)_scroll.jumpTo(0);
    if(_error==null)_next();
  }
  Future<void> _next()async{
    if(_loading||!_more)return;
    final gen=_generation,bills=_bills,direct=_direct;
    setState((){_loading=true;_error=null;});
    Object? error;
    try{await Future.wait([if(bills?.hasMore==true)bills!.next(),if(direct?.hasMore==true)direct!.next()]);}catch(e){error=e;}
    if(!mounted||gen!=_generation)return;
    try{
      final rows=[...?bills?.records,...?direct?.records]..sort((a,b){
        final month=b.month.compareTo(a.month);
        if(month!=0)return month;
        return a.id.compareTo(b.id);
      });
      setState((){_rows=rows;_loading=false;_error=error;});
    }catch(e){setState((){_rows=[];_loading=false;_error=e;});}
  }
  Future<void> _chooseMonth()async{
    final initial=DateTime.tryParse('${_month??financeMonth(_schoolNow)}-01')??DateTime.now();
    var year=initial.year,month=initial.month;
    final selected=await showDialog<String>(context:context,builder:(dialog)=>StatefulBuilder(builder:(context,update)=>AlertDialog(
      title:const Text('Choose expense month'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        Row(children:[
          IconButton(tooltip:'Previous year',onPressed:year>2000?()=>update(()=>year--):null,icon:const Icon(Icons.chevron_left)),
          Expanded(child:Text('$year',textAlign:TextAlign.center,style:Theme.of(context).textTheme.titleMedium)),
          IconButton(tooltip:'Next year',onPressed:year<2100?()=>update(()=>year++):null,icon:const Icon(Icons.chevron_right)),
        ]),
        DropdownButtonFormField<int>(initialValue:month,isExpanded:true,decoration:const InputDecoration(labelText:'Billing month'),
          items:[for(var n=1;n<=12;n++)DropdownMenuItem(value:n,child:Text(financeMonthLabel(financeMonth(DateTime(year,n)))))],
          onChanged:(v){if(v!=null)update(()=>month=v);}),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(dialog,financeMonth(DateTime(year,month))),child:const Text('Apply'))],
    )));
    if(selected!=null&&mounted){setState(()=>_month=selected);_reload();}
  }
  void _openSetup([String mode='one_time']){
    setState((){_setup=mode;if(mode=='monthly')_plans??=_fetchPlans();});
  }
  Future<List<FinanceAutomationPlan>> _fetchPlans()=>widget.repository.loadExpensePlans();
  Future<void> _disable(FinanceAutomationPlan plan)async{
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Stop recurring expense?'),content:Text('Stop future bills for ${plan.name}? Existing bills and payments remain.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Stop plan'))]));
    if(ok!=true||!mounted)return;
    try{await widget.repository.disableRecurringExpense(plan.id);if(mounted)setState(()=>_plans=_fetchPlans());}catch(e){if(mounted)financeSnack(context,schoolErrorMessage(e));}
  }
  void _saved(String id){
    final monthly=_setup=='monthly';
    setState((){_formBusy=false;_setup=null;_plans=null;_status='all';if(!monthly)_month=financeMonth(_schoolNow);});
    _reload();
    financeSnack(context,monthly?'Monthly plan and schedule saved.':'Expense saved: $id');
  }
  Widget _setupView(){
    if(_setup=='scheduler')return FinanceMonthlySchedulerPage(repository:widget.repository,embedded:true,onBack:(){setState((){_setup='monthly';_plans=_fetchPlans();});});
    return Column(children:[
      Row(children:[IconButton(tooltip:'Back to expenses',onPressed:_formBusy?null:(){setState(()=>_setup=null);_reload();},icon:const Icon(Icons.arrow_back)),const Expanded(child:Text('Expense setup',style:TextStyle(fontWeight:FontWeight.w600)))]),
      Padding(padding:const EdgeInsets.symmetric(horizontal:10),child:SegmentedButton<String>(
        segments:const [ButtonSegment(value:'one_time',label:Text('One-time')),ButtonSegment(value:'monthly',label:Text('Monthly')),ButtonSegment(value:'direct',label:Text('Already paid'))],
        selected:{_setup!},showSelectedIcon:false,onSelectionChanged:_formBusy?null:(s)=>_openSetup(s.single))),
      Expanded(child:ListView(padding:const EdgeInsets.all(14),children:[
        if(_setup=='monthly')...[
          if(widget.repository.schedulerAvailable)OutlinedButton.icon(onPressed:_formBusy?null:()=>setState(()=>_setup='scheduler'),icon:const Icon(Icons.event_repeat),label:const Text('Monthly finance scheduler')),
          FutureBuilder<List<FinanceAutomationPlan>>(future:_plans,builder:(context,s){
            if(s.hasError)return Text(schoolErrorMessage(s.error!));
            if(!s.hasData)return const LinearProgressIndicator();
            final active=s.data!.where((p)=>p.active);
            return Column(children:[for(final p in active)Card(child:ListTile(title:Text(p.name),subtitle:Text('${financeMoney(p.amountMinor)} · Day ${p.scheduleDay} · ${p.automaticEnabled&&p.cloudflareConfigured?'${financeScheduleClock(p.scheduleMinute)} · ${p.scheduleTimeZone}':'Manual / not activated'}'),trailing:IconButton(tooltip:'Stop future charges',onPressed:_formBusy?null:()=>_disable(p),icon:const Icon(Icons.more_vert))))]);
          }),
          const SizedBox(height:12),const Text('Create monthly expense plan',style:TextStyle(fontWeight:FontWeight.w600)),const SizedBox(height:12),
        ],
        _ExpenseEntryForm(key:ValueKey(_setup),mode:_setup!,repository:widget.repository,onSaved:_saved,onBusy:(v){if(mounted)setState(()=>_formBusy=v);}),
      ])),
    ]);
  }
  Future<void> _pay(FinanceBill bill) async {
    final operation=widget.repository.tenant==null?null:widget.repository.newFeeOperation();
    final receipt = await showDialog<String>(
      context: context,
      builder: (_) => FinancePaymentDialog(
        bill: bill,
        title: 'Pay expense',
        submitLabel: 'Pay expense & record debit',
        onPay: (amount, method, reference, notes, payerName) =>
            operation!=null?widget.repository.payTenantExpense(bill:bill,operationId:operation,amountMinor:amount,method:method,reference:reference,notes:notes):widget.repository.payRecurringExpense(
              billId: bill.id, amountMinor: amount,
              method: method, reference: reference, notes: notes),
      ),
    );
    if (receipt != null && mounted) {
      financeSnack(context,'Expense payment recorded in Debit. Receipt: $receipt');
      _reload();
    }
  }


  Widget _expenseCard(FinanceBill bill){
    final status=bill.isPaid?'Paid':bill.paidMinor>0?'Partial':'Outstanding';
    final dark=Theme.of(context).brightness==Brightness.dark;
    final color=bill.isPaid?(dark?Colors.greenAccent.shade100:Colors.green.shade800):bill.paidMinor>0?(dark?Colors.amber.shade200:Colors.amber.shade900):(dark?Colors.red.shade200:Colors.red.shade800);
    final type=bill.expenseKind=='direct'?'One-time · direct payment':bill.expenseKind=='one_time'?'One-time':'Monthly';
    return Card(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14),side:BorderSide(color:color.withValues(alpha:.65))),
      child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[Expanded(child:Text(bill.title,style:const TextStyle(fontWeight:FontWeight.w600))),const SizedBox(width:8),Text(status,style:TextStyle(color:color,fontWeight:FontWeight.w600))]),
        const SizedBox(height:4),Text('$type · ${financeMonthLabel(bill.month)}${bill.subcategory.isEmpty?'':' · ${bill.subcategory}'}',style:Theme.of(context).textTheme.bodySmall),
        if(bill.description.isNotEmpty)Text(bill.description,maxLines:2,overflow:TextOverflow.ellipsis),
        const SizedBox(height:8),
        Row(children:[Expanded(child:Text('Total ${financeMoney(bill.amountMinor)}',style:const TextStyle(fontWeight:FontWeight.w600))),Text('Paid ${financeMoney(bill.paidMinor)}',style:TextStyle(color:color))]),
        if(!bill.isPaid)Row(children:[Expanded(child:Text('Due ${financeMoney(bill.remainingMinor)}',style:TextStyle(color:color))),TextButton.icon(onPressed:()=>_pay(bill),icon:const Icon(Icons.payments_outlined),label:const Text('Pay (Debit)'))]),
      ])));
  }
  @override Widget build(BuildContext context){
    if(_setup!=null)return _setupView();
    return Column(children:[
      Padding(padding:const EdgeInsets.fromLTRB(12,6,6,0),child:Row(children:[
        Expanded(child:Text('Expenses',style:Theme.of(context).textTheme.titleMedium)),
        IconButton(tooltip:'Refresh expenses',onPressed:_loading?null:_reload,icon:const Icon(Icons.refresh)),
        IconButton(key:const Key('expense_add'),tooltip:'Add expense or monthly plan',onPressed:()=>_openSetup(),icon:const Icon(Icons.add_circle_outline)),
      ])),
      Padding(padding:const EdgeInsets.fromLTRB(12,0,12,8),child:Row(children:[
        Expanded(child:DropdownButtonFormField<String>(key:const Key('expense_status'),initialValue:_status,isExpanded:true,decoration:const InputDecoration(labelText:'Status',isDense:true),
          items:const [DropdownMenuItem(value:'all',child:Text('All expenses')),DropdownMenuItem(value:'paid',child:Text('Paid')),DropdownMenuItem(value:'outstanding',child:Text('Outstanding'))],
          onChanged:(v){if(v!=null){setState(()=>_status=v);_reload();}})),
        const SizedBox(width:8),
        Expanded(child:PopupMenuButton<String>(tooltip:'Filter month',onSelected:(v){if(v=='choose'){_chooseMonth();return;}setState(()=>_month=v=='all'?null:financeMonth(_schoolNow));_reload();},
          itemBuilder:(_)=>const [PopupMenuItem(value:'all',child:Text('All months')),PopupMenuItem(value:'current',child:Text('Current month')),PopupMenuItem(value:'choose',child:Text('Choose month…'))],
          child:InputDecorator(decoration:const InputDecoration(labelText:'Month',isDense:true),child:Row(children:[Expanded(child:Text(_month==null?'All months':financeMonthLabel(_month!),overflow:TextOverflow.ellipsis)),const Icon(Icons.arrow_drop_down)])))),
      ])),
      Expanded(child:ListView.builder(key:const Key('expense_register'),controller:_scroll,padding:const EdgeInsets.fromLTRB(12,0,12,24),itemCount:_rows.length+1,itemBuilder:(context,i){
        if(i<_rows.length)return _expenseCard(_rows[i]);
        return Padding(padding:const EdgeInsets.all(12),child:Column(children:[
          if(_rows.isEmpty&&!_loading&&_error==null)Text(_more?'No matching expenses in loaded pages.':'No expenses for this filter.'),
          if(_error!=null)Text(schoolErrorMessage(_error!),style:TextStyle(color:Theme.of(context).colorScheme.error)),
          if(_loading)const CircularProgressIndicator(),
          if(!_loading&&(_more||_error!=null))TextButton(onPressed:_more?_next:_reload,child:Text(_error!=null?'Retry':'Load more expenses')),
          if(_rows.isNotEmpty&&!_more&&!_loading&&_error==null)const Text('All matching records loaded',style:TextStyle(fontSize:11)),
        ]));
      })),
    ]);
  }
}

class _ExpenseEntryForm extends StatefulWidget {
  const _ExpenseEntryForm({
    super.key,required this.mode,
    required this.repository,required this.onSaved,required this.onBusy,
  });
  final String mode;
  bool get monthly=>mode=='monthly';
  bool get direct=>mode=='direct';
  final ValueChanged<String> onSaved;
  final ValueChanged<bool> onBusy;
  final FinanceRepository repository;

  @override
  State<_ExpenseEntryForm> createState() => _ExpenseEntryFormState();
}

class _ExpenseEntryFormState extends State<_ExpenseEntryForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _amount = TextEditingController();
  final _description = TextEditingController();
  final _reference = TextEditingController();
  String _category = financeExpenseCategories.keys.first;
  late String _subcategory = financeExpenseCategories[_category]!.first;
  String _method = financePaymentMethods.first;
  int _day = 1;
  int _minute=financeDefaultMinute;
  String _zone=financeDefaultZone;
  bool _automatic=false;
  String? _operation;
  Map<String,dynamic>? _pending;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _description.dispose();
    _reference.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate() || _busy) return;
    setState(() => _busy = true);widget.onBusy(true);
    try {
      final amount = financeMinorUnits(_amount.text);
      final payload=<String,dynamic>{'name':_name.text,'category':_category,'subcategory':_subcategory,'description':_description.text,'amountMinor':amount,if(widget.monthly)...{'scheduleDay':_day,'automaticEnabled':false},if(widget.direct)...{'method':_method,'reference':_reference.text}};
      if(widget.repository.tenant!=null){if(_pending!=null&&_pending.toString()!=payload.toString())throw StateError('Previous request may have been saved. Restore its original details and retry, or verify the expense register.');_operation??=widget.repository.newFeeOperation();_pending=payload;}
      final id = widget.repository.tenant!=null?await widget.repository.tenantExpense(widget.monthly?'expenseCreatePlan':widget.direct?'expenseDirectPayment':'expenseCreateBill',{...payload,'operationId':_operation!}):widget.monthly
          ? await widget.repository.setRecurringExpense(
              name: _name.text,
              category: _category,
              subcategory: _subcategory,
              description: _description.text,
              amountMinor: amount,
              scheduleDay: _day,automaticEnabled:_automatic,scheduleTimeZone:_zone,scheduleMinute:_minute,
            )
          : widget.direct ? await widget.repository.recordExpense(
              category: _category,
              subcategory: _subcategory,
              description: _description.text,
              amountMinor: amount,
              method: _method,
              reference: _reference.text,
            ) : await widget.repository.createOneTimeExpense(name:_name.text,category:_category,subcategory:_subcategory,description:_description.text,amountMinor:amount);
      if (mounted){widget.onBusy(false);widget.onSaved(id);}
    } catch (error) {
      if (mounted) {
        financeSnack(context, schoolErrorMessage(error));
        setState(() => _busy = false);widget.onBusy(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Form(
      key: _form, child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!widget.direct) ...[
            TextFormField(
              key: const Key('expense_plan_name'),
              controller: _name,
              decoration: InputDecoration(
                labelText: widget.monthly?'Monthly expense name (e.g. Building rent)':'Expense name'),
              validator: (v) => v?.trim().isEmpty == true
                  ? 'Enter a name.' : null,
            ),
            const SizedBox(height: 12),
          ],
          DropdownButtonFormField<String>(
            key: const Key('expense_category'),
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Expense category'),
            isExpanded: true,
            items: [
              for (final category in financeExpenseCategories.keys)
                DropdownMenuItem(value: category, child: Text(category)),
            ],
            onChanged: _busy ? null : (value) {
              if (value == null) return;
              setState(() {
                _category = value;
                _subcategory = financeExpenseCategories[value]!.first;
              });
            },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey(_category),
            initialValue: _subcategory,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Subcategory'),
            items: [
              for (final part in financeExpenseCategories[_category]!)
                DropdownMenuItem(value: part, child: Text(part)),
            ],
            onChanged: _busy ? null : (v) {
              if (v != null) setState(() => _subcategory = v);
            },
          ),
          const SizedBox(height: 12),
          FinanceAmountField(controller: _amount,
            label: widget.monthly ? 'Monthly expense amount' : widget.direct?'Amount paid':'Expense amount'),
          const SizedBox(height: 12),
          TextFormField(
            controller: _description,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Description / notes'),
            validator: (v) => _subcategory == 'Other' &&
                    (v == null || v.trim().isEmpty)
                ? 'Enter a description for Other.' : null,
          ),
          if (widget.monthly) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _day,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Planned monthly generation day'),
              items: [
                for (var day = 1; day <= 31; day++)
                  DropdownMenuItem(value: day, child: Text('Day $day')),
              ],
              onChanged: _busy?null:(v) => setState(() => _day = v ?? 1),
            ),
            const SizedBox(height: 8),
            if(widget.repository.tenant==null)SwitchListTile.adaptive(contentPadding:EdgeInsets.zero,title:const Text('Automatic monthly generation'),value:_automatic,onChanged:_busy?null:(v)=>setState(()=>_automatic=v)),
            if(widget.repository.tenant==null)Row(children:[const Expanded(child:Text('Trigger time')),TextButton.icon(icon:const Icon(Icons.schedule),label:Text(financeScheduleClock(_minute)),onPressed:_busy?null:()async{
              final t=await showTimePicker(context:context,initialTime:TimeOfDay(hour:_minute~/60,minute:_minute%60));
              if(t!=null&&mounted)setState(()=>_minute=t.hour*60+t.minute);
            })]),
            if(widget.repository.tenant==null)Row(children:[const Text('Time zone'),Expanded(child:TextButton.icon(icon:const Icon(Icons.public),label:Text(_zone.replaceAll('_',' '),overflow:TextOverflow.ellipsis),onPressed:_busy?null:()async{
              final zone=await showDialog<String>(context:context,builder:(_)=>FinanceScheduleZonePicker(selected:_zone));
              if(zone!=null&&mounted)setState(()=>_zone=zone);
            }))]),
            Text(widget.repository.tenant==null?'Creates a monthly plan, not a payment. If enabled and already due this month, Cloudflare can generate its unpaid bill on the next check.':'Creates a monthly plan, not a payment. Generate manually or enable it from Monthly finance scheduler when available.',style:const TextStyle(fontSize:11)),
          ] else if(widget.direct) ...[
            const SizedBox(height: 12),
            FinanceMethodSelector(value: _method,
                onChanged: (v) => setState(() => _method = v)),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reference,
              decoration: const InputDecoration(
                labelText: 'Payment reference (optional)')),
            const SizedBox(height: 8),
            const Text('A direct expense creates an immutable Debit '
                'entry with receipt ID, date, time and operator.',
              style: TextStyle(fontSize: 11)),
          ],
          const SizedBox(height:16),
          if(!widget.monthly&&!widget.direct)const Text('Creates an unpaid expense. Record the debit when you pay.'),
          const SizedBox(height:10),
          SizedBox(width:double.infinity,child:FilledButton(
            key:const Key('finance_submit_expense'),onPressed:_busy?null:_submit,
            child:Text(_busy?'Saving…':widget.monthly?'Save monthly plan':widget.direct?'Record debit':'Create expense'))),
        ],
      ),
  );
}
