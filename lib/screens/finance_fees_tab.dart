import 'student_avatar.dart';
import 'package:flutter/material.dart';

import '../data/finance_models.dart';
import '../data/analytics_period.dart';
import '../data/finance_repository.dart';
import '../data/school_errors.dart';
import '../data/school_repository.dart';
import 'finance_common.dart';
import '../data/finance_document_reports.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import 'school_print_wizard.dart';
import 'finance_monthly_scheduler_page.dart';

class FinanceFeeSetupTab extends StatefulWidget {
  const FinanceFeeSetupTab({
    super.key,
    required this.scope,
    required this.role,
    required this.repository,
    this.initialAction='',
  });
  final String initialAction;
  final FinanceScope scope;
  final String role;
  final FinanceRepository repository;
  @override
  State<FinanceFeeSetupTab> createState() => _FinanceFeeSetupTabState();
}

class _FinanceFeeSetupTabState extends State<FinanceFeeSetupTab> {
  late Future<List<Map<String, Map<String, dynamic>>>> _rates = _load();
  @override
  void initState(){super.initState();WidgetsBinding.instance.addPostFrameCallback((_) {if(!mounted)return;if(widget.initialAction=='tuition'&&widget.role=='owner'){_tuitionDialog();}else if(widget.initialAction=='transport'){_transportDialog();}});}

  Future<List<Map<String, Map<String, dynamic>>>> _load() => Future.wait([
    widget.repository.loadTuitionRates(),
    widget.repository.loadTransportRates(),
  ]);

  Future<void> _tuitionDialog() async {
    if (widget.scope.classes.isEmpty) {
      financeSnack(context, 'Create a class first.');
      return;
    }
    Map<String, Map<String, dynamic>> currentRates;
    try {
      currentRates = (await _rates)[0];
    } catch (error) {
      if (mounted) financeSnack(context, schoolErrorMessage(error));
      return;
    }
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _FinanceTuitionDialog(
        scope: widget.scope,
        repository: widget.repository,
        rates: currentRates,
      ),
    );
    if (saved == true && mounted) {
      setState(() { _rates = _load(); });
      financeSnack(context, 'Monthly tuition rate saved for the class.');
    }
  }

  Future<void> _transportDialog() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _FinanceTransportDialog(
        scope: widget.scope,
        repository: widget.repository,
      ),
    );
    if (saved == true && mounted) {
      setState(() { _rates = _load(); });
      financeSnack(context, 'Individual transport rates saved.');
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text('Monthly fee setup', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      const Text('Setting a fee does not create a bill, credit or debit. '
          'Monthly bills are created separately in Generate Finance.',
        style: TextStyle(fontSize: 12)),
      const SizedBox(height: 12),
      Card(child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.school_outlined)),
        title: const Text('Tuition fee setup'),
        subtitle: Text(widget.role == 'owner'
            ? 'Fixed monthly rate per class. Only owner can edit.'
            : 'View fixed tuition rates. Only the owner can change them.'),
        trailing: widget.role == 'owner'
            ? const Icon(Icons.edit_outlined) : const Icon(Icons.lock_outline),
        onTap: widget.role == 'owner' ? _tuitionDialog : null,
      )),
      Card(child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.directions_bus_outlined)),
        title: const Text('Transport fee setup'),
        subtitle: const Text('Personal amount for single or multiple students'),
        trailing: const Icon(Icons.edit_outlined),
        onTap: _transportDialog,
      )),
      const SizedBox(height: 15),
      FutureBuilder<List<Map<String, Map<String, dynamic>>>>(
        future: _rates,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Text(
              schoolErrorMessage(snapshot.error!));
          if (!snapshot.hasData) return const LinearProgressIndicator();
          final tuition = snapshot.data![0];
          final transport = snapshot.data![1];
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Class tuition rates', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            for (final item in widget.scope.classes)
              Card(child: ListTile(
                dense: true,
                title: Text(item.label),
                trailing: Text(
                  tuition[item.id]?['amountMinor'] is num
                      ? financeMoney((tuition[item.id]!['amountMinor'] as num).toInt())
                      : 'Not set',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              )),
            const SizedBox(height: 14),
            Text('Transport rates configured: ${transport.values.where((d) => d['active'] == true).length} students',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          ]);
        },
      ),
    ],
  );
}

class FinanceGenerateTab extends StatefulWidget {
  const FinanceGenerateTab({
    super.key, required this.repository,this.openScheduler=false,
  });
  final bool openScheduler;
  final FinanceRepository repository;
  @override
  State<FinanceGenerateTab> createState() => _FinanceGenerateTabState();
}

class _FinanceGenerateTabState extends State<FinanceGenerateTab> {
  @override
  void initState(){super.initState();if(widget.openScheduler)WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)_editGenerationDay();});}
  late String _month = financeMonth(widget.repository.tenant==null?DateTime.now():DateTime.now().toUtc().add(const Duration(hours:5)));
  bool _tuition = true;
  bool _transport = false;
  bool _salary = false;
  bool _recurringExpenses = false;
  bool _busy = false;
  String? _result;

  Future<void> _editGenerationDay() async {
    if(!widget.repository.schedulerAvailable)return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => FinanceMonthlySchedulerPage(
        repository: widget.repository),
    ));
  }

  Future<void> _generate() async {
    if (!_tuition && !_transport && !_salary && !_recurringExpenses) {
      financeSnack(context, 'Select at least one finance type.');
      return;
    }
    setState(() { _busy = true; _result = null; });
    try {
      final output = <String>[];
      if (_tuition || _transport) {
        final r = await widget.repository.generateFees(
          month: _month, tuition: _tuition, transport: _transport);
        output.add('Student fees: ${r.created} new, ${r.existing} existing, '
            '${r.missingSetup} with no applicable rate.');
      }
      if (_salary) {
        final r = await widget.repository.generateSalaries(_month);
        output.add('Teacher salaries: ${r.created} new, '
            '${r.existing} existing, ${r.missingSetup} missing salary setup.');
      }
      if (_recurringExpenses) {
        final r = await widget.repository.generateRecurringExpenses(_month);
        output.add('Recurring expenses: ${r.created} new, '
            '${r.existing} existing.');
      }
      if (mounted) setState(() => _result = output.join('\n'));
    } catch (error) {
      if (mounted) financeSnack(context, schoolErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text('Generate monthly finance', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      const Text('Choose the current or previous month. Generating fees, '
          'salaries and recurring expenses creates outstanding records only. '
          'It never adds money to credit or debit.',
        style: TextStyle(fontSize: 12)),
      const SizedBox(height: 16),
      FinanceMonthSelector(value: _month, schoolTime:widget.repository.tenant!=null,onChanged: (s) =>
          setState(() => _month = s)),
      const SizedBox(height: 12),
      CheckboxListTile(
        key: const Key('generate_tuition'),
        value: _tuition,
        title: const Text('Monthly tuition fees'),
        subtitle: const Text('All active, admitted students with a class rate'),
        onChanged: _busy ? null : (v) => setState(() => _tuition = v ?? false)),
      CheckboxListTile(
        key: const Key('generate_transport'),
        value: _transport,
        title: const Text('Monthly transport fees'),
        subtitle: const Text('Only students with an individual transport rate'),
        onChanged: _busy ? null : (v) => setState(() => _transport = v ?? false)),
      if(widget.repository.tenant==null||SchoolTenantScope.salaryEnabled)CheckboxListTile(
        key: const Key('generate_salaries'),
        value: _salary,
        title: const Text('Monthly teacher salaries'),
        subtitle: const Text('All active teachers with salary setup'),
        onChanged: _busy ? null : (v) => setState(() => _salary = v ?? false)),
      if(widget.repository.tenant==null||SchoolTenantScope.expensesEnabled)CheckboxListTile(
        key: const Key('generate_recurring_expenses'),
        value: _recurringExpenses,
        title: const Text('Monthly recurring expenses'),
        subtitle: const Text('Active rent, WiFi and other monthly plans'),
        onChanged: _busy ? null : (v) => setState(() =>
            _recurringExpenses = v ?? false)),
      const SizedBox(height: 18),
      FilledButton.icon(
        key: const Key('generate_finance_button'),
        onPressed: _busy ? null : _generate,
        icon: const Icon(Icons.event_repeat_outlined),
        label: Text(_busy ? 'Generating finance…' : 'Generate Finance'),
      ),
      if (_result != null) Card(child: Padding(
        padding: const EdgeInsets.all(16),
        child: SelectableText(_result!))),
      const SizedBox(height: 16),
      if(widget.repository.schedulerAvailable)Card(child: ListTile(
        leading: const Icon(Icons.edit_calendar_outlined),
        title: const Text('Monthly finance scheduler'),
        subtitle: const Text('Schedule tuition, transport, salary and '
            'recurring expenses by month and day'),
        trailing: const Icon(Icons.chevron_right),
        onTap: _editGenerationDay,
      )),
      const SizedBox(height: 8),
      if(widget.repository.schedulerAvailable)const Text('Automatic execution requires a deployed Firebase Functions '
          'scheduler on the Blaze plan. View its real deployment status and '
          'configure each type in Monthly finance scheduler.',
        style: TextStyle(fontSize: 11)),
    ],
  );
}

class FinanceOneTimeTab extends StatefulWidget {
  const FinanceOneTimeTab({
    super.key, required this.scope, required this.repository,
  });
  final FinanceScope scope;
  final FinanceRepository repository;
  @override
  State<FinanceOneTimeTab> createState() => _FinanceOneTimeTabState();
}

class _FinanceOneTimeTabState extends State<FinanceOneTimeTab> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _description = TextEditingController();
  String _category = financeOneTimeCategories.first;
  List<StudentRecord> _selected = [];
  String? _operation;
  String? _operationInput;
  String? _operationMonth;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (!_form.currentState!.validate()) return;
    if (_selected.isEmpty) {
      financeSnack(context, 'Select one or more students.');
      return;
    }
    setState(() => _busy = true);
    try {
      final input=(_category,_description.text,financeMinorUnits(_amount.text),(_selected.map((s)=>s.id).toList()..sort()).join(','));
      if(widget.repository.tenant!=null){if(_operationInput!=null&&_operationInput!=input.toString())throw StateError('Previous request may have been recorded. Restore its original details and retry, or verify Collections before reopening this screen.');if(_selected.length>100)throw StateError('Select up to 100 students per one-time fee batch.');_operation??=widget.repository.newFeeOperation();_operationMonth??=financeMonth(DateTime.now().toUtc().add(const Duration(hours:5)));_operationInput=input.toString();}
      final count = widget.repository.tenant!=null?await widget.repository.createTenantOneTimeFees(groupId:_operation!,month:_operationMonth!,category:_category,description:_description.text,amountMinor:financeMinorUnits(_amount.text),students:_selected):await widget.repository.createOneTimeFees(
        category: _category, description: _description.text,
        amountMinor: financeMinorUnits(_amount.text),
        students: _selected, classes: widget.scope.classesById);
      if (!mounted) return;
      financeSnack(context, '$count one-time fee bills added. '
          'No credit has been recorded; collect payment in Collections.');
      setState((){_selected=[];_operation=null;_operationInput=null;_operationMonth=null;});
      _amount.clear();
      _description.clear();
    } catch (error) {
      if (mounted) financeSnack(context, schoolErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text('One-time student fees', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Text(widget.repository.tenant==null?'Assign a fee to one student, a class, selected students or all students. It becomes an outstanding fee until collected.':'Assign a fee to up to 100 selected students in one verified batch. It becomes an outstanding fee until collected.',
        style: TextStyle(fontSize: 12)),
      const SizedBox(height: 15),
      Form(key: _form, child: Column(children: [
        DropdownButtonFormField<String>(
          key: const Key('one_time_category'),
          initialValue: _category,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Fee category'),
          items: [
            for (final item in financeOneTimeCategories)
              DropdownMenuItem(value: item, child: Text(item)),
          ],
          onChanged: _busy ? null : (v) {
            if (v != null) setState(() => _category = v);
          }),
        const SizedBox(height: 12),
        FinanceAmountField(controller: _amount, label: 'Amount per student'),
        const SizedBox(height: 12),
        TextFormField(
          controller: _description,
          maxLines: 2,
          decoration: InputDecoration(
            labelText: _category == 'Other'
                ? 'Description (required)' : 'Description / notes'),
          validator: (v) => _category == 'Other' && (v?.trim().isEmpty ?? true)
              ? 'Enter a description for Other.' : null,
        ),
      ])),
      const SizedBox(height: 15),
      OutlinedButton.icon(
        key: const Key('one_time_pick_students'),
        onPressed: _busy ? null : () async {
          final picked = await pickFinanceStudents(context, widget.scope,tenant:widget.repository.tenant);
          if (picked != null) setState(() => _selected = picked);
        },
        icon: const Icon(Icons.people_outline),
        label: Text(_selected.isEmpty
            ? 'Select student(s)' : '${_selected.length} students selected'),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        key: const Key('one_time_create'),
        onPressed: _busy ? null : _create,
        icon: const Icon(Icons.post_add_outlined),
        label: Text(_busy ? 'Creating bills…' : 'Apply one-time fee'),
      ),
    ],
  );
}

class FinanceCollectionsTab extends StatefulWidget {
  const FinanceCollectionsTab({super.key, required this.repository,this.serverHistory=false});
  final FinanceRepository repository;
  final bool serverHistory;
  @override
  State<FinanceCollectionsTab> createState() => _FinanceCollectionsTabState();
}

class _FinanceCollectionsTabState extends State<FinanceCollectionsTab> {
  late Stream<List<FinanceBill>> _feeStream;
  Map<String,StudentRecord> _students={};
  Future<void> _loadStudentNames()async{
    final repo=widget.repository;
    try{final students=await repo.loadStudents();if(mounted&&identical(repo,widget.repository))setState(()=>_students={for(final s in students)s.id:s});}catch(_){}
  }
  String _type = 'all';
  String _subcategory = 'all';
  String _search = '';
  String? _monthSearch;
  void _searchChanged(String value){
    final search=value.trim().toLowerCase();
    final month=financeSearchMonth(search,defaultYear:AnalyticsPeriod.current().year);
    final changed=month!=_monthSearch;
    setState((){_search=search;_monthSearch=month;});
    if(changed){_changeCategory();}else{_top();}
  }
  bool _showPaid = false;
  final _scroll=ScrollController();
  bool get _categoryScoped=>widget.serverHistory&&(_type!='all'||_monthSearch!=null);
  bool get _loading=>_categoryScoped?_categoryLoading:_showPaid?_paidLoading:_outstandingLoading;
  Object? get _pageError=>_categoryScoped?_categoryError:_showPaid?_paidError:_outstandingError;
  bool get _more=>_categoryScoped?(_categoryPager?.hasMore??true):_showPaid?(_paidPager?.hasMore??true):(_outstandingPager?.hasMore??true);
  void _nextPage(){
    if(!widget.serverHistory||_loading||!_more)return;
    if(_categoryScoped){_loadCategory();}else if(_showPaid){_loadPaid();}else{_loadOutstanding();}
  }
  void _onScroll(){
    if(_scroll.hasClients&&_scroll.position.extentAfter<180&&_pageError==null&&_scroll.position.maxScrollExtent>0)_nextPage();
  }
  void _top(){if(_scroll.hasClients)_scroll.jumpTo(0);}
  void _switchView(bool paid){
    if(paid==_showPaid)return;
    _top();setState(()=>_showPaid=paid);
    if(widget.serverHistory){
      if(_categoryScoped){_resetCategory();return;}
      if(paid&&_paidPager==null)_resetPaid();
      if(!paid&&_outstandingPager==null)_resetOutstanding();
    }
  }
  void _refresh(){
    _top();
    if(widget.serverHistory){if(_categoryScoped){_resetCategory();}else if(_showPaid){_resetPaid();}else{_resetOutstanding();}}
    else{setState(()=>_feeStream=_watch());}
  }
  @override void dispose(){_scroll.dispose();super.dispose();}
  FinanceOutstandingPager? _categoryPager;
  bool _categoryLoading=false;
  Object? _categoryError;
  int _categoryGeneration=0;
  void _resetCategory(){
    setState((){_categoryGeneration++;_categoryPager=null;_categoryLoading=false;_categoryError=null;});
    if(_categoryScoped)_loadCategory();
  }
  Future<void> _loadCategory()async{
    if(!mounted||!_categoryScoped||_categoryLoading||_categoryPager?.hasMore==false)return;
    final generation=_categoryGeneration;
    setState((){_categoryLoading=true;_categoryError=null;});
    try{
      final month=_monthSearch;
      final pager=_categoryPager??=(month!=null
        ?widget.repository.monthFeePager(month:month,category:_type,subcategory:_subcategory,paid:_showPaid)
        :widget.repository.categoryFeePager(category:_type,subcategory:_subcategory,paid:_showPaid,period:_showPaid?_paidPeriod:null));
      await pager.next();
      if(mounted&&generation==_categoryGeneration)setState(()=>_categoryLoading=false);
    }catch(error){
      if(mounted&&generation==_categoryGeneration)setState((){_categoryLoading=false;_categoryError=error;});
    }
  }
  void _changeCategory(){
    _top();
    if(!widget.serverHistory)return;
    _resetCategory();
    if(!_categoryScoped){
      if(_showPaid&&_paidPager==null)_resetPaid();
      if(!_showPaid&&_outstandingPager==null)_resetOutstanding();
    }
  }
  AnalyticsPeriod _paidPeriod=AnalyticsPeriod.current();
  FinancePaidHistoryPager? _paidPager;
  bool _paidLoading=false;
  Object? _paidError;
  FinanceOutstandingPager? _outstandingPager;
  bool _outstandingLoading=false;
  Object? _outstandingError;
  int? _outstandingCount;
  int _outstandingGeneration=0;
  Stream<List<FinanceBill>> _watch()=>widget.serverHistory
    ?Stream.value(const <FinanceBill>[]):widget.repository.watchFeeBills();
  void _resetOutstanding(){
    _outstandingGeneration++;
    _outstandingPager=null;_outstandingLoading=false;
    _outstandingError=null;_outstandingCount=null;
    if(widget.serverHistory){
      _loadOutstanding();
      _countOutstanding(_outstandingGeneration);
    }
  }
  Future<void> _countOutstanding(int generation)async{
    try{
      final count=await widget.repository.countOutstandingFees();
      if(mounted&&generation==_outstandingGeneration)setState(()=>_outstandingCount=count);
    }catch(_){
      // Aggregation may not be supported on a platform; the paged
      // authoritative bills remain usable without a school-wide count.
    }
  }
  Future<void> _loadOutstanding()async{
    if(!mounted||!widget.serverHistory||_outstandingLoading||_outstandingPager?.hasMore==false)return;
    final generation=_outstandingGeneration;
    setState((){_outstandingLoading=true;_outstandingError=null;});
    try{
      final pager=_outstandingPager??=widget.repository.outstandingFeePager();
      await pager.next();
      if(mounted&&generation==_outstandingGeneration)setState((){
        _outstandingLoading=false;
      });
    }catch(error){
      if(mounted&&generation==_outstandingGeneration)setState((){
        _outstandingLoading=false;_outstandingError=error;
      });
    }
  }
  void _resetPaid(){
    _paidPager=null;_paidLoading=false;_paidError=null;
    if(widget.serverHistory&&_showPaid)_loadPaid();
  }
  Future<void> _loadPaid()async{
    if(!mounted||_paidLoading||!widget.serverHistory||!_showPaid||_paidPager?.hasMore==false)return;
    FinancePaidHistoryPager? pager;
    try{
      pager=_paidPager??widget.repository.paidHistoryPager(salary:false,period:_paidPeriod);
      final active=pager;
      setState((){_paidPager=active;_paidLoading=true;_paidError=null;});
      await active.next();
      if(mounted&&identical(_paidPager,active))setState(()=>_paidLoading=false);
    }catch(error){
      if(mounted&&identical(_paidPager,pager))setState((){_paidLoading=false;_paidError=error;});
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _feeStream = _watch();
    _resetOutstanding();
    _loadStudentNames();
  }

  @override
  void didUpdateWidget(covariant FinanceCollectionsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository||oldWidget.serverHistory!=widget.serverHistory) {
      _students={};_feeStream = _watch();
      _resetOutstanding();
      _resetPaid();
      _resetCategory();
      _loadStudentNames();
    }
  }

  Future<void> _printReceipt(FinanceBill bill,{String? receipt})async{
    final tenant=widget.repository.tenant;if(tenant==null)return;
    try{
      final repo=FinanceDocumentRepository(tenant:tenant);
      if(receipt==null){final rows=await repo.feeReceipts(bill.id);if(!mounted)return;if(rows.isEmpty)throw StateError('No recorded payments.');receipt=await showDialog<String>(context:context,builder:(_)=>SimpleDialog(title:const Text('Choose payment receipt'),children:[for(final row in rows)SimpleDialogOption(onPressed:()=>Navigator.pop(context,row.entry.id),child:Text(financeMoney(row.entry.amountMinor)+' · '+ledgerTime(row.entry.createdAt)))]));}
      if(receipt==null||!mounted)return;
      final verified=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(verified.uid!=tenant.uid)throw StateError('School session changed.');
      final branding=RegisteredPrintIdentity.fromData(await verified.registeredIdentity()),storage=AdmissionStorage(tenant:verified);
      final logo=await (()async{try{return await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}})();
      final data=await repo.feeReceipt(receipt,bill.id);final bytes=await FinanceReportPdf.build(data,branding:branding,registeredLogo:logo);repo.checkTenant();
      if(mounted)await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Fee receipt - '+receipt!)));
    }catch(e){if(mounted)financeSnack(context,schoolErrorMessage(e));}
  }
  Future<void> _collect(FinanceBill bill) async {
    final operation=widget.repository.tenant==null?null:widget.repository.newFeeOperation();
    final receipt = await showDialog<String>(
      context: context,
      builder: (_) => FinancePaymentDialog(
        bill: bill,
        title: 'Collect student fee',
        submitLabel: 'Collect & record credit',
        onPay: (amount, method, reference, notes, payerName) =>
            operation!=null?widget.repository.collectTenantFee(bill:bill,operationId:operation,amountMinor:amount,method:method,reference:reference,notes:notes,payerName:payerName):widget.repository.collectFee(
              billId: bill.id,
              amountMinor: amount,
              method: method,
              reference: reference,
              notes: notes,
              payerName: payerName,
            ),
      ),
    );
    if (receipt != null && mounted) {
      financeSnack(context,
          'Fee received. Credit receipt: $receipt');
      if(widget.serverHistory){
        _resetPaid();_resetOutstanding();
        if(_categoryScoped)_resetCategory();
      }
      if(widget.repository.tenant!=null)await _printReceipt(bill,receipt:receipt);
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
    Padding(padding:const EdgeInsets.fromLTRB(12,10,12,6),child:Column(children:[
      Row(children:[
        Expanded(flex:2,child:DropdownButtonFormField<String>(
          key:const Key('finance_collections_category'),initialValue:_type,isExpanded:true,
          decoration:const InputDecoration(labelText:'Category',isDense:true,contentPadding:EdgeInsets.symmetric(horizontal:10,vertical:10)),
          items:const [
            DropdownMenuItem(value:'all',child:Text('All fees',overflow:TextOverflow.ellipsis)),
            DropdownMenuItem(value:'tuition',child:Text('Tuition')),
            DropdownMenuItem(value:'transport',child:Text('Transport')),
            DropdownMenuItem(value:'one_time',child:Text('One-time',overflow:TextOverflow.ellipsis)),
          ],
          onChanged:(v){setState((){_type=v??'all';_subcategory='all';});_changeCategory();},
        )),
        const SizedBox(width:8),
        Expanded(flex:3,child:TextField(
          key:const Key('finance_collections_search'),
          decoration:const InputDecoration(hintText:'Search fees',isDense:true,
            prefixIcon:Icon(Icons.search,size:19),prefixIconConstraints:BoxConstraints(minWidth:34),
            contentPadding:EdgeInsets.symmetric(horizontal:8,vertical:10)),
          onChanged:_searchChanged,
        )),
      ]),
      if(_type=='one_time')Padding(padding:const EdgeInsets.only(top:6),child:DropdownButtonFormField<String>(
        key:ValueKey('fee-subcategory-$_type'),initialValue:_subcategory,isExpanded:true,
        decoration:const InputDecoration(labelText:'One-time category',isDense:true),
        items:[const DropdownMenuItem(value:'all',child:Text('All categories')),
          for(final category in financeOneTimeCategories)DropdownMenuItem(value:category,child:Text(category))],
        onChanged:(v){setState(()=>_subcategory=v??'all');_changeCategory();},
      )),
      const SizedBox(height:6),
      Row(children:[
        Expanded(child:SegmentedButton<bool>(
          key:const Key('finance_collection_status'),
          segments:const [ButtonSegment(value:false,label:Text('Outstanding')),ButtonSegment(value:true,label:Text('Paid'))],
          selected:{_showPaid},showSelectedIcon:false,
          style:const ButtonStyle(visualDensity:VisualDensity.compact),
          onSelectionChanged:(v)=>_switchView(v.single),
        )),
        IconButton(tooltip:_showPaid?'Refresh paid fees':'Refresh outstanding fees',
          key:const Key('finance_refresh_outstanding'),onPressed:_loading?null:_refresh,icon:const Icon(Icons.refresh)),
      ]),
      if(_monthSearch!=null)Align(alignment:Alignment.centerLeft,child:Padding(
        padding:const EdgeInsets.only(top:4),child:Text('Billing month: ${financeMonthLabel(_monthSearch!)}',key:const Key('finance_month_search_label'),style:Theme.of(context).textTheme.bodySmall))),
      if(widget.serverHistory&&_showPaid&&_monthSearch==null)Align(alignment:Alignment.centerLeft,child:
        FinancePaidHistoryButton(period:_paidPeriod,paidOnly:true,onChanged:(value){_top();setState(()=>_paidPeriod=value);_paidPager=null;_paidLoading=false;_paidError=null;if(_categoryScoped){_resetCategory();}else{_resetPaid();}})),
    ])),
    Expanded(child: StreamBuilder<List<FinanceBill>>(
      stream: _feeStream,
      builder: (context, snapshot) {
        if (snapshot.hasError) return FinanceEmpty(schoolErrorMessage(snapshot.error!));
        if (!snapshot.hasData) {
          return const Center(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 14),
              Text('Loading generated student fee bills…'),
            ],
          ));
        }
        final loaded=widget.serverHistory?(_categoryScoped?_categoryPager?.records:_showPaid?_paidPager?.records:_outstandingPager?.records)??const <FinanceBill>[]:snapshot.data!;
        final bills = loaded.where((bill) =>
          (_type == 'all' || bill.category == _type) &&
          (_subcategory == 'all' || bill.subcategory == _subcategory) &&
          (bill.isPaid==_showPaid) &&
          (_monthSearch!=null?bill.month==_monthSearch:studentListName(bill.studentName,_students[bill.studentId]?.guardianName??'').toLowerCase().contains(_search) ||
            bill.studentId.toLowerCase().contains(_search) ||
            (_students[bill.studentId]?.admissionNo??'').toLowerCase().contains(_search) ||
            bill.className.toLowerCase().contains(_search) ||
            bill.title.toLowerCase().contains(_search)))
          .toList();
        // Keep cursor order in server mode so subsequent pages append rather
        // than moving already visible rows under a scrolling user.
        if(!widget.serverHistory)bills.sort((a,b)=>b.month.compareTo(a.month));
        final empty=bills.isEmpty;
        return ListView.builder(
          key:const Key('finance_collections_list'),
          controller:_scroll,
          padding:const EdgeInsets.fromLTRB(12,0,12,24),
          itemCount:(empty?1:bills.length)+(widget.serverHistory?1:0),
          itemBuilder:(context,i){
            if(empty&&i==0)return Padding(
              padding:const EdgeInsets.symmetric(vertical:24),
              child:Center(child:Text(_loading?'Loading fees…':_pageError!=null?'Could not load fees.':_more&&widget.serverHistory?'No matching records in loaded pages.':'No matching fees.')),
            );
            if(i==(empty?1:bills.length)){
              return Padding(padding:const EdgeInsets.symmetric(vertical:14),child:Column(children:[
                Text(_showPaid?'Paid: ${loaded.length} loaded':'Outstanding: ${loaded.length} loaded${_outstandingCount==null||_categoryScoped?'':' / $_outstandingCount'}',
                  style:Theme.of(context).textTheme.bodySmall),
                if(_search.isNotEmpty&&_monthSearch==null)const Text('Search applies to loaded records.',style:TextStyle(fontSize:11)),
                if(!_categoryScoped&&_paidPager?.usingMonthFallback==true&&_showPaid)
                  const Text('Using month-based history until the database index is ready.',style:TextStyle(fontSize:11)),
                if(_pageError!=null)Text(schoolErrorMessage(_pageError!),style:TextStyle(color:Theme.of(context).colorScheme.error)),
                if(_loading)const Padding(padding:EdgeInsets.all(8),child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
                  SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)),SizedBox(width:8),Text('Loading more fees…')])),
                if(!_loading&&(_more||_pageError!=null))TextButton.icon(
                  key:const Key('finance_more_outstanding'),onPressed:_nextPage,icon:const Icon(Icons.expand_more),
                  label:Text(_pageError!=null?'Retry fees':_showPaid?'Load more paid fees':'Load more outstanding fees')),
                if(!_loading&&!_more&&_pageError==null)const Text('All records loaded',style:TextStyle(fontSize:11)),
              ]));
            }
            final bill = bills[i];
            return Card(
              key: Key('finance_bill_${bill.id}'),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        StudentAvatar(studentId:bill.studentId,name:bill.studentName,photoPath:_students[bill.studentId]?.photoPath,tenant:widget.repository.tenant),
                        const SizedBox(width:8),
                        Expanded(child: Text(
                          studentListName(bill.studentName,_students[bill.studentId]?.guardianName??''),
                          style: Theme.of(context).textTheme.titleSmall,
                        )),
                        const SizedBox(width: 8),
                        Flexible(child:FittedBox(
                          fit:BoxFit.scaleDown,alignment:Alignment.centerRight,
                          child:Text(
                            financeMoney(bill.isPaid?bill.paidMinor:bill.remainingMinor),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        )),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${_students[bill.studentId]?.admissionNo??bill.studentId} · ${bill.className} · ${bill.title} · ${financeMonthLabel(bill.month)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Due ${financeMoney(bill.amountMinor)} · '
                            'Paid ${financeMoney(bill.paidMinor)}'
                            '${bill.adjustmentMinor>0?' · Reduced '+financeMoney(bill.adjustmentMinor):''}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if(widget.repository.tenant!=null&&bill.paidMinor>0)IconButton(icon:const Icon(Icons.receipt_long_outlined),tooltip:'Payment receipts',onPressed:()=>_printReceipt(bill)),
                        if (bill.isPaid)
                          const Icon(Icons.check_circle_outline, size: 22)
                        else
                          TextButton(
                            key: Key('finance_collect_${bill.id}'),
                            onPressed: () => _collect(bill),
                            child: const Text('Collect'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    )),
  ]);
}

typedef FinancePayAction = Future<String> Function(
  int amountMinor, String method, String reference,
  String notes, String payerName);

class FinancePaymentDialog extends StatefulWidget {
  const FinancePaymentDialog({
    super.key,
    required this.bill,
    required this.title,
    required this.submitLabel,
    required this.onPay,
    this.allocationPreview,
  });
  final FinanceBill bill;
  final String title;
  final String submitLabel;
  final FinancePayAction onPay;
  final String Function(int)? allocationPreview;

  @override
  State<FinancePaymentDialog> createState() => _FinancePaymentDialogState();
}

class _FinancePaymentDialogState extends State<FinancePaymentDialog> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: '${widget.bill.remainingMinor ~/ 100}.${(widget.bill.remainingMinor % 100).toString().padLeft(2, '0')}');
  final _reference = TextEditingController();
  final _notes = TextEditingController();
  late final _payerName =
      TextEditingController(text: widget.bill.studentName);
  String _method = 'Cash';
  bool _busy = false;
  int? _entered;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _notes.dispose();
    _payerName.dispose();
    super.dispose();
  }

  Future<void> _pay() async {
    if (_busy||!_form.currentState!.validate()) return;
    final amount = financeMinorUnits(_amount.text);
    if (amount > widget.bill.remainingMinor) {
      financeSnack(context, 'Amount exceeds outstanding balance.');
      return;
    }
    setState(() => _busy = true);
    try {
      final id = await widget.onPay(
        amount, _method, _reference.text, _notes.text, _payerName.text);
      if (mounted) {setState(()=>_busy=false);Navigator.of(context).pop(id);}
    } catch (error) {
      if (mounted) financeSnack(context, schoolErrorMessage(error));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final remains = _entered == null
        ? widget.bill.remainingMinor
        : widget.bill.remainingMinor - _entered!;
    return PopScope(canPop:!_busy,child:AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal:16,vertical:20),
      title: Text(widget.title),
      content: SizedBox(width: 430, child: Form(
        key: _form,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(widget.bill.studentName.isNotEmpty
              ? widget.bill.studentName
              : widget.bill.staffName.isNotEmpty
                  ? widget.bill.staffName : widget.bill.title,
            style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 7),
          Text('Bill: ${widget.bill.id}', style: const TextStyle(fontSize: 11)),
          Text('Net fee: ${financeMoney(widget.bill.amountMinor)}'),
          if(widget.bill.adjustmentMinor>0)Text('Original: ${financeMoney(widget.bill.grossMinor)} · Reduction: ${financeMoney(widget.bill.adjustmentMinor)}'),
          Text('Already paid: ${financeMoney(widget.bill.paidMinor)}'),
          Text('Outstanding: ${financeMoney(widget.bill.remainingMinor)}',
            style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          TextFormField(
            key: const Key('finance_payment_amount'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Amount being paid', prefixText: 'Rs '),
            validator: (v) {
              final error = financeValidateAmount(v);
              if (error != null) return error;
              if (financeMinorUnits(v!) > widget.bill.remainingMinor) {
                return 'Payment exceeds remaining balance.';
              }
              return null;
            },
            onChanged: (v) => setState(() {
              try { _entered = financeMinorUnits(v); }
              catch (_) { _entered = null; }
            }),
          ),
          const SizedBox(height: 8),
          Text('Remains after payment: ${financeMoney(remains > 0 ? remains : 0)}',
            style: const TextStyle(fontWeight: FontWeight.w600)),
          if(widget.allocationPreview!=null)...[
            const SizedBox(height:8),const Text('Oldest unpaid months first',style:TextStyle(fontWeight:FontWeight.bold)),
            Text(widget.allocationPreview!(_entered??widget.bill.remainingMinor)),
          ],
          if (widget.bill.studentId.isNotEmpty) ...[
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('finance_payer_name'),
              controller: _payerName,
              decoration: const InputDecoration(
                labelText: 'Payer / guardian name'),
              validator: (v) => v?.trim().isEmpty == true
                  ? 'Enter who paid the fee.' : null,
            ),
          ],
          const SizedBox(height: 12),
          FinanceMethodSelector(value: _method,
              onChanged: (v) => setState(() => _method = v)),
          const SizedBox(height: 12),
          TextFormField(controller: _reference,
            decoration: const InputDecoration(
              labelText: 'Bank/reference number (optional)')),
          const SizedBox(height: 10),
          TextFormField(controller: _notes, maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Payment notes (optional)')),
          const SizedBox(height: 10),
          const Text('Payment date, time, receipt ID, operator and ledger '
              'entry are generated automatically.',
            style: TextStyle(fontSize: 11)),
        ]),
      )),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel')),
        FilledButton(
          key: const Key('finance_confirm_payment'),
          onPressed: _busy ? null : _pay,
          child: Text(_busy ? 'Recording…' : widget.submitLabel)),
      ],
    ));
  }
}

/// Dialog widgets own their controllers for the entire Navigator route lifetime.
/// Disposing a controller immediately after showDialog completes is too early:
/// Flutter still animates and unmounts the departing dialog after pop().
class _FinanceTuitionDialog extends StatefulWidget {
  const _FinanceTuitionDialog({
    required this.scope,
    required this.repository,
    required this.rates,
  });

  final FinanceScope scope;
  final FinanceRepository repository;
  final Map<String, Map<String, dynamic>> rates;

  @override
  State<_FinanceTuitionDialog> createState() => _FinanceTuitionDialogState();
}

class _FinanceTuitionDialogState extends State<_FinanceTuitionDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  late String _classId = widget.scope.classes.first.id;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _fillClassRate();
  }

  void _fillClassRate() {
    final minor = (widget.rates[_classId]?['amountMinor'] as num?)?.toInt();
    _amount.text = minor == null ? '' :
      '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    setState(() => _saving = true);
    try {
      if(widget.repository.tenant!=null){await widget.repository.setTenantTuition(classId:_classId,amountMinor:financeMinorUnits(_amount.text),expected:widget.rates[_classId]?['updatedAt']);}else await widget.repository.setTuition(
        schoolClass: widget.scope.classes.firstWhere((c) => c.id == _classId),
        amountMinor: financeMinorUnits(_amount.text),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        financeSnack(context, schoolErrorMessage(error));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Monthly tuition fee setup'),
    content: SizedBox(
      width: 450,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Tuition is fixed per class. Only the owner may change the '
              'class rate. New rates apply to future generation; '
              'previously generated bills are not altered.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 15),
            DropdownButtonFormField<String>(
              key: const Key('finance_tuition_class'),
              initialValue: _classId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Class / section'),
              items: [
                for (final c in widget.scope.classes)
                  DropdownMenuItem(value: c.id, child: Text(c.label)),
              ],
              onChanged: _saving ? null : (value) {
                if (value == null) return;
                setState(() {
                  _classId = value;
                  _fillClassRate();
                });
              },
            ),
            const SizedBox(height: 14),
            FinanceAmountField(
              controller: _amount, label: 'Fixed tuition per month'),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save_tuition_rate'),
        onPressed: _saving ? null : _apply,
        child: Text(_saving ? 'Saving…' : 'Apply tuition'),
      ),
    ],
  );
}

class _FinanceTransportDialog extends StatefulWidget {
  const _FinanceTransportDialog({
    required this.scope,
    required this.repository,
  });
  final FinanceScope scope;
  final FinanceRepository repository;

  @override
  State<_FinanceTransportDialog> createState() => _FinanceTransportDialogState();
}

class _FinanceTransportDialogState extends State<_FinanceTransportDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amount = TextEditingController();
  List<StudentRecord> _selected = [];
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pickStudents() async {
    final selection = await pickFinanceStudents(context, widget.scope,tenant:widget.repository.tenant);
    if (mounted && selection != null) {
      setState(() => _selected = selection);
    }
  }

  Future<void> _apply() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    if (_selected.isEmpty) {
      financeSnack(context, 'Select at least one student.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.repository.setTransport(
        students: _selected,
        classes: widget.scope.classesById,
        amountMinor: financeOptionalAmount(_amount.text),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        financeSnack(context, schoolErrorMessage(error));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Monthly transport fee setup'),
    content: SizedBox(
      width: 450,
      child: Form(
        key: _formKey,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text(
            'Each student may have a different transport fee. Select one, '
            'several, a class or every student. The amount applies only to '
            'the chosen students.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 15),
          OutlinedButton.icon(
            key: const Key('select_transport_students'),
            onPressed: _saving ? null : _pickStudents,
            icon: const Icon(Icons.groups_outlined),
            label: Text(_selected.isEmpty
              ? 'Choose students'
              : '${_selected.length} students selected'),
          ),
          const SizedBox(height: 14),
          FinanceAmountField(
            controller: _amount,
            label: 'Individual monthly transport fee',
            optional: true,
          ),
          const SizedBox(height: 8),
          const Text(
            'Enter 0 to stop future monthly transport charges for the '
            'selected students. Existing generated bills remain unchanged.',
            style: TextStyle(fontSize: 11),
          ),
        ]),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('save_transport_rates'),
        onPressed: _saving ? null : _apply,
        child: Text(_saving ? 'Applying…' : 'Apply transport fee'),
      ),
    ],
  );
}
