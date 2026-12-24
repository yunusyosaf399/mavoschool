import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import '../data/finance_models.dart';
import '../data/finance_document_reports.dart';
import 'school_print_wizard.dart';
import 'authorization_settings_page.dart';
import '../data/authorization_storage.dart';
import '../data/school_tenant_scope.dart';
import '../data/school_print_identity.dart';
import '../data/admission_storage.dart';
import '../data/analytics_period.dart';
import '../data/finance_repository.dart';
import '../data/school_errors.dart';
import '../data/school_user_service.dart' show schoolOwnerUid;
import 'finance_fees_tab.dart';
import 'school_responsive_layout.dart';

/// A dedicated payroll payments page: one scroll owner, indexed salary rows,
/// no nested scrolling widgets and no conditional collection-for children.
/// Generation remains completely separate from confirmed debit payments.
class FinancePaySalaryTab extends StatefulWidget {
  const FinancePaySalaryTab({
    super.key,
    required this.repository,
    this.onSwipePrevious,
    this.onSwipeNext,
    this.serverHistory=false,
  });

  final FinanceRepository repository;
  final VoidCallback? onSwipePrevious;
  final VoidCallback? onSwipeNext;
  final bool serverHistory;

  @override
  State<FinancePaySalaryTab> createState() => _FinancePaySalaryTabState();
}

class _FinancePaySalaryTabState extends State<FinancePaySalaryTab> {
  List<FinanceBill> _bills = const [];
  Object? _readError;
  bool _loading = true;
  bool _includePaid = true;
  bool _working=false;
  int get _year=>DateTime.now().toUtc().add(const Duration(hours:5)).year;
  void _togglePaid(bool value)=>setState(()=>_includePaid=value);
  String _query = '';
  String _month = 'all';
  int _requestNumber = 0;
  double _horizontalSwipeDistance = 0;

  @override
  void initState() {
    super.initState();
    _loadBills(initial: true);
  }

  @override
  void didUpdateWidget(covariant FinancePaySalaryTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository||oldWidget.serverHistory!=widget.serverHistory) _loadBills();
  }

  @override
  void dispose() {
    _requestNumber++;
    super.dispose();
  }

  Future<void> _loadBills({bool initial = false}) async {
    final request = ++_requestNumber;
    if (!initial && mounted) {
      setState(() {
        _loading = true;
        _readError = null;
      });
    }
    try {
      final fetched = await (widget.serverHistory?widget.repository.loadSalaryBillsForHistory(paidPeriod:AnalyticsPeriod(AnalyticsScope.year,_year,1)):widget.repository.loadSalaryBills())
          .timeout(const Duration(seconds: 24));
      if (!mounted || request != _requestNumber) return;
      setState(() {
        _bills = fetched;
        _readError = null;
        _loading = false;
        if (_month != 'all' &&
            !_bills.any((bill) => bill.month == _month)) {
          _month = 'all';
        }
      });
    } catch (error) {
      if (!mounted || request != _requestNumber) return;
      setState(() {
        _readError = error;
        _loading = false;
      });
    }
  }

  FinanceBill _aggregate(List<FinanceBill> rows){
    final first=rows.first;
    return FinanceBill(id:first.id,month:first.month,category:'salary',title:'Employee salary balance',staffId:first.staffId,staffName:first.staffName,
      amountMinor:rows.fold(0,(n,b)=>n+b.amountMinor),paidMinor:rows.fold(0,(n,b)=>n+b.paidMinor));
  }
  Future<void> _printReceipt(String id)async{
    final account=FirebaseAuth.instance.currentUser?.uid;
    if(account==null||!mounted)return;
    final tenant=widget.repository.tenant;
    final verified=tenant==null?null:await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);
    if(verified!=null&&verified.uid!=account)throw StateError('School session changed.');
    if(!mounted)return;
    final auth=await chooseDocumentAuthorization(context,title:'Authorize salary slip',tenant:verified);
    if(auth==null||!mounted||FirebaseAuth.instance.currentUser?.uid!=account)return;
    final branding=verified==null?null:RegisteredPrintIdentity.fromData(await verified.registeredIdentity());
    final logo=verified==null?null:await (()async{final storage=AdmissionStorage(tenant:verified);try{return await storage.downloadSchoolLogoIfPresent();}finally{storage.close();}})();
    final data=await FinanceDocumentRepository(tenant:tenant).employeeReceipt(id);
    final bytes=await FinanceReportPdf.salaryBatch([data],authorization:auth,branding:branding,registeredLogo:logo);
    if(tenant!=null){final current=await SchoolTenantScope.verifyOwner(schoolId:tenant.schoolId);if(current.uid!=account)throw StateError('School session changed.');}
    if(!mounted||FirebaseAuth.instance.currentUser?.uid!=account||(tenant==null&&!auth.isEmpty&&!AuthorizationStorage.canApply))return;
    await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:'Salary slip - '+id)));
  }
  Future<void> _pay(FinanceBill employee)async{
    if(_working)return;
    setState(()=>_working=true);
    try{
      final bills=await widget.repository.employeeSalaryBills(employee.staffId);
      if(!mounted)return;
      if(bills.isEmpty)throw StateError('No salary bills found.');
      final balance=_aggregate(bills);
      if(balance.isPaid)throw StateError('No outstanding salary.');
      final paymentId=widget.repository.newSalaryPaymentId();
      final receipt=await showDialog<String>(context:context,barrierDismissible:false,builder:(_)=>FinancePaymentDialog(
        bill:balance,title:'Pay employee salary (oldest month first)',submitLabel:'Record salary debit',
        allocationPreview:(amount){
          try{
            final allocations=allocateEmployeeSalary(bills,amount);
            return allocations.map((a)=>financeMonthLabel(bills.firstWhere((b)=>b.id==a['billId']).month)+': '+financeMoney(a['amountMinor'] as int)).join('\n');
          }catch(_){return 'Enter a valid amount within the outstanding balance.';}
        },
        onPay:(amount,method,reference,notes,payerName)=>widget.repository.payEmployeeSalary(staffId:employee.staffId,paymentId:paymentId,
          amountMinor:amount,method:method,reference:reference,notes:notes,reviewedBills:bills),
      ));
      if(!mounted)return;
      await _loadBills();
      if(receipt==null||!mounted)return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Salary debit recorded. Receipt: '+receipt)));
      final print=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Salary payment recorded'),
        content:const Text('Print office and staff copies side by side now? To print two employees on one sheet, use Salary payment slips in Documents Center.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Later')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Print slip'))]));
      if(print==true&&mounted){
        try{await _printReceipt(receipt);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Payment saved. Reprint from salary payment history. '+schoolErrorMessage(e))));}
      }
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(schoolErrorMessage(e))));}
    finally{if(mounted)setState(()=>_working=false);}
  }
  Future<void> _details(FinanceBill employee)async{
    if(_working)return;
    setState(()=>_working=true);
    try{
      final results=await Future.wait([widget.repository.employeeSalaryBills(employee.staffId),FinanceDocumentRepository(tenant:widget.repository.tenant).employeeTransactions(employee.staffId)]);
      if(!mounted)return;
      final bills=results[0] as List<FinanceBill>,transactions=results[1] as List<CashbookEntry>;
      if(bills.isEmpty)throw StateError('No salary bills found.');
      final total=_aggregate(bills);
      final year=_year.toString();
      final current=bills.where((b)=>b.month.startsWith(year+'-')).toList();
      final older=bills.where((b)=>b.month.compareTo(year+'-01')<0&&b.remainingMinor>0).toList();
      final entries=transactions.where((r)=>r.entry.postedMonth.startsWith(year+'-')).toList();
      final reversedIds=transactions.where((r)=>r.entry.sourceType=='salary_reversal').map((r)=>r.entry.reference).toSet();
      final grouped=<String,List<CashbookEntry>>{};
      for(final row in entries){grouped.putIfAbsent(row.receiptId,()=>[]).add(row);}
      final chosen=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
        title:Text(employee.staffName+' · '+year),
        content:SizedBox(width:700,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('Paid on all saved bills: '+financeMoney(total.paidMinor)),
          Text('Outstanding across all months: '+financeMoney(total.remainingMinor),style:const TextStyle(fontWeight:FontWeight.bold)),
          Text('Net cash paid in '+year+': '+financeMoney(entries.fold(0,(n,r)=>n+(r.entry.direction=='credit'?-r.entry.amountMinor:r.entry.amountMinor)))),
          const Divider(),Text('Monthly salary records — '+year,style:const TextStyle(fontWeight:FontWeight.bold)),
          for(var month=1;month<=12;month++)...[
            if(!current.any((b)=>b.month==financeMonth(DateTime(_year,month))))ListTile(dense:true,title:Text(financeMonthLabel(financeMonth(DateTime(_year,month)))),subtitle:const Text('No salary bill generated')),
            for(final b in current.where((b)=>b.month==financeMonth(DateTime(_year,month))))_monthTile(b),
          ],
          if(older.isNotEmpty)...[const Divider(),const Text('Older unpaid months'),for(final b in older)_monthTile(b)],
          const Divider(),Text('Payment transactions — '+year,style:const TextStyle(fontWeight:FontWeight.bold)),
          if(grouped.isEmpty)const Text('No recorded salary payments in this year.'),
          for(final group in grouped.entries)ListTile(dense:true,title:Text(financeMoney(group.value.fold(0,(n,r)=>n+r.entry.amountMinor))+' · '+group.value.first.entry.method+(group.value.first.entry.sourceType=='salary_reversal'?' · Salary reversal':group.value.any((r)=>reversedIds.contains(r.entry.id))?' · REVERSED':'')),
            subtitle:Text(ledgerTime(group.value.first.entry.createdAt)+'\n'+group.value.map((r)=>financeMonthLabel(r.billMonth)+': '+financeMoney(r.entry.amountMinor)).join('\n')+'\nReceipt: '+group.key),
            trailing:group.value.first.entry.sourceType=='salary_reversal'||group.value.any((r)=>reversedIds.contains(r.entry.id))?null:IconButton(tooltip:'Print receipt',icon:const Icon(Icons.print_outlined),onPressed:()=>Navigator.pop(ctx,'receipt:'+group.value.first.entry.id))),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),if(!total.isPaid)FilledButton(onPressed:()=>Navigator.pop(ctx,'pay'),child:const Text('Pay salary'))]));
      if(!mounted)return;
      if(chosen=='pay'){setState(()=>_working=false);await _pay(employee);}
      else if(chosen!=null&&chosen.startsWith('receipt:'))await _printReceipt(chosen.substring(8));
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(schoolErrorMessage(e))));}
    finally{if(mounted)setState(()=>_working=false);}
  }
  Widget _monthTile(FinanceBill b)=>ListTile(dense:true,title:Text(financeMonthLabel(b.month)),
    subtitle:Text('Salary '+financeMoney(b.amountMinor)+' · Paid '+financeMoney(b.paidMinor)),trailing:Text(financeMoney(b.remainingMinor)));

  String _connectionDetails() {
    try {
      final projectId = Firebase.app().options.projectId;
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final account = uid == null
          ? 'signed out'
          : uid == (widget.repository.tenant?.uid??schoolOwnerUid)
              ? 'registered owner'
              : 'account …${uid.substring(uid.length > 5 ? uid.length - 5 : 0)}';
      return 'Project: $projectId · $account';
    } catch (_) {
      return 'Firebase connection details unavailable in test mode';
    }
  }

  Future<void> _probeSalaryDocument() async {
    var billId = widget.repository.tenant==null?'SAL-202611-EMP-2026-0001':'';
    String? result;
    bool busy = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          scrollable: true,
          title: const Text('Check a saved salary document'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text(
                'Read-only Firestore check. No salary balances or receipts '
                'will be changed.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 10),
              Text(
                _connectionDetails(),
                style: const TextStyle(fontSize: 11),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('salary_probe_document_id'),
                initialValue: billId,
                decoration: const InputDecoration(
                    labelText: 'Exact salary bill document ID'),
                onChanged: (value) => billId = value,
              ),
              if (result != null) ...[
                const SizedBox(height: 12),
                SelectableText(result!, key: const Key('salary_probe_result')),
              ],
            ]),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
            FilledButton.icon(
              key: const Key('salary_probe_read'),
              onPressed: busy ? null : () async {
                updateDialog(() {
                  busy = true;
                  result = 'Checking saved salary document…';
                });
                try {
                  final bill = await widget.repository.probeSalaryBill(billId);
                  if (!dialogContext.mounted) return;
                  updateDialog(() {
                    result = bill == null
                        ? 'Document GET succeeded but no document has that ID.'
                        : 'Document GET succeeded.\n'
                          'Teacher: ${bill.staffName}\n'
                          'Month: ${bill.month}\n'
                          'Remaining: ${financeMoney(bill.remainingMinor)}';
                    busy = false;
                  });
                } catch (error) {
                  if (!dialogContext.mounted) return;
                  updateDialog(() {
                    result = 'Document GET failed: ${schoolErrorMessage(error)}';
                    busy = false;
                  });
                }
              },
              icon: const Icon(Icons.search),
              label: const Text('Check document'),
            ),
          ],
        ),
      ),
    );
  }

  void _handleSwipe(DragEndDetails details) {
    final speed = details.primaryVelocity ?? 0;
    if (_horizontalSwipeDistance > 75 || speed > 400) {
      widget.onSwipePrevious?.call();
    } else if (_horizontalSwipeDistance < -75 || speed < -400) {
      widget.onSwipeNext?.call();
    }
    _horizontalSwipeDistance = 0;
  }

  @override
  Widget build(BuildContext context) {
    final combined=_bills;
    final months = combined
        .map((bill) => bill.month)
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
    final byEmployee=<String,List<FinanceBill>>{};
    for(final bill in combined){
      if(bill.staffId.isNotEmpty)byEmployee.putIfAbsent(bill.staffId,()=>[]).add(bill);
    }
    final records=byEmployee.values.where((rows){
      if(!_includePaid&&rows.every((b)=>b.isPaid))return false;
      if(_month!='all'&&!rows.any((b)=>b.month==_month))return false;
      final q=_query;
      return q.isEmpty||rows.any((b)=>[b.staffName,b.staffId,b.month,financeMonthLabel(b.month),b.id].join(' ').toLowerCase().contains(q));
    }).map(_aggregate).toList()..sort((a,b)=>a.staffName.toLowerCase().compareTo(b.staffName.toLowerCase()));
    final unpaid = _bills.where((bill) => !bill.isPaid).toList();
    final outstanding = unpaid.fold<int>(
      0, (sum, bill) => sum + bill.remainingMinor);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (widget.onSwipePrevious != null ||
              widget.onSwipeNext != null)
          ? (_) => _horizontalSwipeDistance = 0 : null,
      onHorizontalDragUpdate: (widget.onSwipePrevious != null ||
              widget.onSwipeNext != null)
          ? (detail) => _horizontalSwipeDistance += detail.primaryDelta ?? 0
          : null,
      onHorizontalDragEnd: (widget.onSwipePrevious != null ||
              widget.onSwipeNext != null)
          ? _handleSwipe : null,
      child: RefreshIndicator(
        onRefresh: _loadBills,
        child: CustomScrollView(
          key: const Key('salary_pay_scroll'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  key: const Key('salary_pay_header'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Pay monthly salaries',
                                  style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.bold)),
                              const SizedBox(height: 4),
                              Text(
                                'Current-year salary records and older outstanding bills. Tap an employee for history.',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          key: const Key('finance_salary_probe'),
                          tooltip: 'Check a saved salary bill',
                          onPressed: _probeSalaryDocument,
                          icon: const Icon(Icons.manage_search_outlined),
                        ),
                        IconButton(
                          key: const Key('finance_refresh_salaries'),
                          tooltip: 'Refresh salary bills',
                          onPressed: _loadBills,
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(children: [
                      Expanded(
                        child: _PayrollSummaryTile(
                          label: 'Outstanding salary',
                          value: financeMoney(outstanding),
                          icon: Icons.account_balance_wallet_outlined,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _PayrollSummaryTile(
                          label: 'Unpaid bills',
                          value: '${unpaid.length}',
                          icon: Icons.receipt_long_outlined,
                        ),
                      ),
                    ]),
                    const SizedBox(height: 14),
                    TextField(
                      key: const Key('salary_bill_search'),
                      decoration: InputDecoration(
                        hintText: 'Teacher, month or salary ID',
                        labelText: 'Search salaries',
                        prefixIcon: const Icon(Icons.search),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        isDense: true,
                      ),
                      onChanged: (value) =>
                          setState(() => _query = value.trim().toLowerCase()),
                    ),
                    const SizedBox(height: 10),
                    SchoolResponsivePair(
                      breakpoint:345,firstFlex:3,secondFlex:2,
                      first: DropdownButtonFormField<String>(
                          key: ValueKey('salary_month_$_month'),
                          initialValue: _month,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Salary month',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: 'all', child: Text('All months')),
                            for (final month in months)
                              DropdownMenuItem(
                                value: month,
                                child: Text(financeMonthLabel(month),
                                    overflow: TextOverflow.ellipsis),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) setState(() => _month = value);
                          },
                        ),
                      second: Row(mainAxisSize: MainAxisSize.min, children: [
                          Checkbox(
                            key: const Key('salary_show_paid_checkbox'),
                            value: _includePaid,
                            onChanged: (value) =>
                                _togglePaid(value??false),
                          ),
                          Flexible(
                            child: InkWell(
                              onTap: () =>
                                  _togglePaid(!_includePaid),
                              child: const Text('Show fully paid salaries',
                                maxLines: 2,
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                        ]),
                    ),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                        child: Text(
                          _loading
                              ? 'Read status: Loading saved salaries…'
                              : _readError != null
                                  ? 'Read status: Failed to load salaries'
                                  : 'Read status: ${combined.length} saved salaries loaded · '
                                    '${records.length} shown',
                          key: const Key('salary_read_status'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: _readError == null
                                ? scheme.onSurfaceVariant : scheme.error,
                          ),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 6),
                    // Stable source/version marker, deliberately below the
                    // filters rather than interspersed among payment cards.
                    Text(
                      'Payroll · Finance salary bills · Redesign v5',
                      key: const Key('salary_server_view_version'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            if (_loading)
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: LinearProgressIndicator(
                    key: Key('salary_server_loading')),
                ),
              )
            else if (_readError != null)
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    key: const Key('salary_server_error'),
                    children: [
                      Icon(Icons.cloud_off_outlined, color: scheme.error,
                        size: 36),
                      const SizedBox(height: 12),
                      const Text('Unable to load saved salary bills'),
                      const SizedBox(height: 8),
                      Text(schoolErrorMessage(_readError!),
                          textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: const Key('finance_salary_retry'),
                        onPressed: _loadBills,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry loading salaries'),
                      ),
                    ],
                  ),
                ),
              )
            else if (records.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    key: const Key('salary_server_empty'),
                    children: [
                      Icon(Icons.receipt_long_outlined,
                          size: 40, color: scheme.onSurfaceVariant),
                      const SizedBox(height: 10),
                      Text(
                        _query.isNotEmpty ? 'No matching salaries'
                            : _bills.isEmpty
                                ? 'No generated salary bills found'
                                : 'No unpaid salaries in this view',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 7),
                      Text(
                        _bills.isEmpty
                            ? 'Generate Finance creates salary bills. '
                              'Payments are recorded separately.'
                            : 'Change the month, search or paid filter.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    'Employees',
                    key: const Key('salary_results_heading'),
                    style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 28),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final bill = records[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _SalaryPaymentCard(
                          key: Key('salary_bill_${bill.id}'),
                          bill: bill,
                          onPay: _working?null:() => _pay(bill),
                          onDetails: _working?null:()=>_details(bill),
                        ),
                      );
                    },
                    childCount: records.length,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PayrollSummaryTile extends StatelessWidget {
  const _PayrollSummaryTile({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: scheme.primary, size: 20),
          const SizedBox(height: 7),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 4),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _SalaryPaymentCard extends StatelessWidget {
  const _SalaryPaymentCard({
    super.key,
    required this.bill,
    required this.onPay,
    required this.onDetails,
  });

  final FinanceBill bill;
  final VoidCallback? onPay,onDetails;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final double paidPercent = bill.amountMinor > 0
        ? (bill.paidMinor / bill.amountMinor).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final isPartial = bill.paidMinor > 0 && !bill.isPaid;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: InkWell(onTap:onDetails,child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
              backgroundColor: scheme.primaryContainer,
              child: Icon(Icons.person_outline, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(width: 10),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bill.staffName.isEmpty ? 'Teacher ${bill.staffId}' : bill.staffName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text('View monthly records and transactions',style:theme.textTheme.bodySmall),
              ],
            )),
            const SizedBox(width: 8),
            Text(
              bill.isPaid ? 'Paid' : isPartial ? 'Partial' : 'Unpaid',
              style: theme.textTheme.labelSmall?.copyWith(
                color: bill.isPaid ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ]),
          const SizedBox(height: 12),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: paidPercent,
            minHeight: 5,
            borderRadius: BorderRadius.circular(4),
            backgroundColor: scheme.surfaceContainerHighest,
          ),
          const SizedBox(height: 6),
          Text(
            'Recorded salary ${financeMoney(bill.amountMinor)} · '
            'Paid ${financeMoney(bill.paidMinor)}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          SchoolResponsivePair(
            breakpoint:300,firstFlex:3,secondFlex:2,
            first: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Remaining balance',
                    style: theme.textTheme.labelSmall),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    financeMoney(bill.remainingMinor > 0
                        ? bill.remainingMinor : 0),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: bill.isPaid ? scheme.primary : scheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            second: bill.isPaid
              ? Icon(Icons.check_circle_outline, color: scheme.primary)
              : FilledButton.icon(
                key: Key('finance_pay_salary_${bill.id}'),
                onPressed: onPay,
                // The app theme's full-width minimum cannot fit an inline Row.
                style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
                icon: const Icon(Icons.payments_outlined, size: 18),
                label: const Text('Pay salary'),
              ),
          ),
        ]),
      )),
    );
  }
}
