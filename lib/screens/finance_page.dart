import 'package:flutter/material.dart';
import 'school_tab_motion.dart';
import '../data/school_tenant_scope.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../data/finance_repository.dart';
import '../data/school_errors.dart';
import 'finance_analytics_tab.dart';
import 'finance_common.dart';
import 'finance_expenses_tab.dart';
import 'finance_fees_tab.dart';
import 'finance_salary_tab.dart';
import 'finance_quick_pay_tab.dart';
import 'cashbook_page.dart';
import 'finance_corrections_page.dart';
import 'finance_reconciliation_page.dart';
import 'fee_adjustments_page.dart';
import 'school_cached_module.dart';

/// School financial management: obligations are separate from cash movements.
class FinancePage extends StatefulWidget {
  const FinancePage({
    super.key,
    required this.role,
    this.scopeLoader,
    this.repository,
    this.initialTab=0,
    this.initialAction='',this.tenant,
  });
  final SchoolTenantScope? tenant;
  final int initialTab;
  final String initialAction;
  final String role;
  final Future<FinanceScope> Function()? scopeLoader;
  final FinanceRepository? repository;

  @override
  State<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends State<FinancePage>
    with SingleTickerProviderStateMixin {
  late final _repo = widget.repository ?? FinanceRepository(tenant:widget.tenant);
  late final TabController _tabs;
  Future<FinanceScope>? _scope;
  int _scopeVersion = 0;
  int _selectedTab = 0;
  late String _initialAction=widget.initialAction;
  double _dragDistance = 0;

  @override
  void initState() {
    super.initState();
    // Initialize before build, including for roles that have no finance access.
    final length=widget.tenant==null?13:4+(SchoolTenantScope.feeAdjustmentsEnabled?1:0)+(SchoolTenantScope.quickPayEnabled?1:0)+(SchoolTenantScope.salaryEnabled?2:0)+(SchoolTenantScope.expensesEnabled?1:0)+(SchoolTenantScope.cashbookEnabled?1:0)+(SchoolTenantScope.financeAuditEnabled?2:0);
    _selectedTab=widget.initialTab.clamp(0,length-1).toInt();
    _tabs = TabController(length: length, vsync: this,initialIndex:_selectedTab, animationDuration: schoolTabDuration);
    _tabs.addListener(_syncTab);
  }

  void _syncTab() {
    // TabController.index changes at the start of animateTo(). Show the
    // matching content immediately instead of waiting for PageView to settle.
    if (mounted && _selectedTab != _tabs.index) {
      setState(() { _selectedTab = _tabs.index; _initialAction=''; });
    }
  }

  void _changeTab(int index) {
    if (index < 0 || index >= _tabs.length || index == _tabs.index) return;
    _tabs.animateTo(index, curve: schoolTabCurve);
  }

  void _handleSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragDistance < -70 || velocity < -350) {
      _changeTab(_tabs.index + 1);
    } else if (_dragDistance > 70 || velocity > 350) {
      _changeTab(_tabs.index - 1);
    }
    _dragDistance = 0;
  }

  bool get _canManage => widget.tenant!=null?widget.role=='owner'&&SchoolTenantScope.financeEnabled&&FirebaseAuth.instance.currentUser?.uid==widget.tenant!.uid:widget.role == 'owner' || widget.role == 'principal';

  Future<FinanceScope> _load() => _scope ??= _fetchScope();

  Future<FinanceScope> _fetchScope() async {
    if (widget.scopeLoader != null) return widget.scopeLoader!();
    // Start these reads concurrently; do not make every tab wait for them.
    final students = _repo.loadStudents();
    final classes = _repo.loadClasses();
    final teachers = _repo.loadTeachers();
    return FinanceScope(
      classes: await classes,
      students: await students,
      teachers: await teachers,
    );
  }

  void _reload() => setState(() {
    _scope = null;
    _scopeVersion++;
  });

  @override
  void dispose() {
    _tabs.removeListener(_syncTab);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_canManage) {
      return const Scaffold(
        body: FinanceEmpty('Only the school owner or principal can manage finances.'));
    }

    return Scaffold(
      appBar: AppBar(toolbarHeight: MediaQuery.sizeOf(context).width>=1100?42:kToolbarHeight,
        title: const Text('Fees & Finance'),
        actions: [
          IconButton(
            key: const Key('finance_previous_tab'),
            tooltip: 'Previous finance tab',
            onPressed: () => _changeTab(_tabs.index - 1),
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            key: const Key('finance_next_tab'),
            tooltip: 'Next finance tab',
            onPressed: () => _changeTab(_tabs.index + 1),
            icon: const Icon(Icons.chevron_right),
          ),
          IconButton(
            tooltip: 'Reload students, classes and staff',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: 'Fee Setup'),
            Tab(text: 'Generate Finance'),
            Tab(text: 'One-time Fees'),
            Tab(text: 'Collections'),
            if(widget.tenant!=null&&SchoolTenantScope.feeAdjustmentsEnabled)const Tab(text:'Fee Adjustments'),
            if(widget.tenant!=null&&SchoolTenantScope.quickPayEnabled)const Tab(text:'Quick Pay'),
            if(widget.tenant!=null&&SchoolTenantScope.salaryEnabled)...const [Tab(text:'Salary Setup'),Tab(text:'Pay Salary')],
            if(widget.tenant!=null&&SchoolTenantScope.expensesEnabled)const Tab(text:'Expenses'),
            if(widget.tenant!=null&&SchoolTenantScope.cashbookEnabled)const Tab(text:'Cashbook'),
            if(widget.tenant!=null&&SchoolTenantScope.financeAuditEnabled)...const [Tab(text:'Corrections'),Tab(text:'Reconciliation')],
            if(widget.tenant==null)...const [Tab(text: 'Salary Setup'),
            Tab(text: 'Pay Salary'),
            Tab(text: 'Expenses'),
            Tab(text: 'Analytics'),
            Tab(text: 'Quick Pay'),
            Tab(text: 'Cashbook'),
            Tab(text: 'Corrections'),
            Tab(text: 'Reconciliation'),
            Tab(text: 'Fee Adjustments')],
          ],
        ),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => _dragDistance = 0,
        onHorizontalDragUpdate: (details) =>
            _dragDistance += details.primaryDelta ?? 0,
        onHorizontalDragEnd: _handleSwipe,
        child: SizedBox.expand(
          // Only the active and temporarily outgoing tabs are mounted.
          // Do not preload all eight finance tabs.
          child: SchoolSlidingTab(index: _selectedTab, child: _buildSelectedTab()),
        ),
      ),
    );
  }
  Widget _buildSelectedTab() {
    if(widget.tenant!=null&&SchoolTenantScope.financeAuditEnabled){final index=4+(SchoolTenantScope.feeAdjustmentsEnabled?1:0)+(SchoolTenantScope.quickPayEnabled?1:0)+(SchoolTenantScope.salaryEnabled?2:0)+(SchoolTenantScope.expensesEnabled?1:0)+(SchoolTenantScope.cashbookEnabled?1:0);if(_selectedTab==index)return FinanceCorrectionsPage(role:widget.role,tenant:widget.tenant);if(_selectedTab==index+1)return FinanceReconciliationPage(role:widget.role,tenant:widget.tenant);}
    if(widget.tenant!=null&&SchoolTenantScope.cashbookEnabled&&_selectedTab==4+(SchoolTenantScope.feeAdjustmentsEnabled?1:0)+(SchoolTenantScope.quickPayEnabled?1:0)+(SchoolTenantScope.salaryEnabled?2:0)+(SchoolTenantScope.expensesEnabled?1:0))return CashbookPage(role:widget.role,embedded:true,tenant:widget.tenant);
    if(widget.tenant!=null&&SchoolTenantScope.expensesEnabled&&_selectedTab==4+(SchoolTenantScope.feeAdjustmentsEnabled?1:0)+(SchoolTenantScope.quickPayEnabled?1:0)+(SchoolTenantScope.salaryEnabled?2:0))return FinanceExpensesTab(repository:_repo,initialAction:_initialAction);
    if(widget.tenant!=null&&SchoolTenantScope.salaryEnabled){final index=4+(SchoolTenantScope.feeAdjustmentsEnabled?1:0)+(SchoolTenantScope.quickPayEnabled?1:0);if(_selectedTab==index)return _FinanceScopeTab(key:ValueKey('salary-$_scopeVersion'),loader:_load,onRetry:_reload,builder:(scope)=>FinanceSalarySetupTab(scope:scope,repository:_repo));if(_selectedTab==index+1)return FinancePaySalaryTab(repository:_repo,serverHistory:true,onSwipePrevious:()=>_changeTab(index));}
    if(widget.tenant!=null&&SchoolTenantScope.quickPayEnabled&&_selectedTab==(SchoolTenantScope.feeAdjustmentsEnabled?5:4))return FinanceQuickPayTab(repository:_repo);
    switch (_selectedTab) {
      case 0:
        return _FinanceScopeTab(
          key: ValueKey('fee-$_scopeVersion'),
          loader: _load,
          onRetry: _reload,
          builder: (scope) => FinanceFeeSetupTab(
            scope: scope, role: widget.role, repository: _repo,initialAction:_initialAction),
        );
      case 1:
        return FinanceGenerateTab(repository: _repo,openScheduler:_initialAction=='scheduler');
      case 2:
        return _FinanceScopeTab(
          key: ValueKey('one-time-$_scopeVersion'),
          loader: _load,
          onRetry: _reload,
          builder: (scope) =>
              FinanceOneTimeTab(scope: scope, repository: _repo),
        );
      case 3:
        if(widget.tenant!=null)return FinanceCollectionsTab(repository:_repo,serverHistory:true);
        return SchoolCachedModule(title:'Fee collections',categories:const ['Fee bills'],embedded:true,
          enabled:widget.repository==null,liveBuilder:(_)=>FinanceCollectionsTab(repository:_repo,serverHistory:widget.repository==null));
      case 4:
        if(widget.tenant!=null)return FeeAdjustmentsPage(role:widget.role,tenant:widget.tenant);
        return _FinanceScopeTab(
          key: ValueKey('salary-$_scopeVersion'),
          loader: _load,
          onRetry: _reload,
          builder: (scope) =>
              FinanceSalarySetupTab(scope: scope, repository: _repo),
        );
      case 5:
        return SchoolCachedModule(title:'Salary records',categories:const ['Salary bills'],embedded:true,
          enabled:widget.repository==null,liveBuilder:(_)=>FinancePaySalaryTab(
            repository:_repo,serverHistory:widget.repository==null,onSwipePrevious:()=>_changeTab(4),onSwipeNext:()=>_changeTab(6)));

      case 6:
        return FinanceExpensesTab(repository: _repo,initialAction:_initialAction);
      case 7:
        return FinanceAnalyticsTab(repository: _repo);
      case 8:
        return FinanceQuickPayTab(repository: _repo);
      case 9:
        return CashbookPage(key:ValueKey('cashbook-$_scopeVersion'),role:widget.role,embedded:true);
      case 10:
        return FinanceCorrectionsPage(role:widget.role);
      case 11:
        return FinanceReconciliationPage(role:widget.role);
      case 12:
        return FeeAdjustmentsPage(role:widget.role);
      default:
        return const FinanceEmpty('Choose a Finance tab.');
    }
  }

}


/// Only tabs that need student, class and staff rosters wait for those reads.
/// Collection, payments, analytics and generation remain immediately accessible.
class _FinanceScopeTab extends StatefulWidget {
  const _FinanceScopeTab({
    super.key,
    required this.loader,
    required this.builder,
    required this.onRetry,
  });

  final Future<FinanceScope> Function() loader;
  final Widget Function(FinanceScope) builder;
  final VoidCallback onRetry;

  @override
  State<_FinanceScopeTab> createState() => _FinanceScopeTabState();
}

class _FinanceScopeTabState extends State<_FinanceScopeTab> {
  late final Future<FinanceScope> _future = widget.loader();

  @override
  Widget build(BuildContext context) => FutureBuilder<FinanceScope>(
    future: _future,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(schoolErrorMessage(snapshot.error!)),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: widget.onRetry,
              child: const Text('Retry loading school records'),
            ),
          ]),
        ));
      }
      if (!snapshot.hasData) {
        return const Center(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Loading students, classes and staff…'),
          ],
        ));
      }
      return widget.builder(snapshot.data!);
    },
  );
}
