import 'analytics_period.dart';
import 'dashboard_live_cache.dart';
import 'tenant_inventory_client.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

/// Owner/manager-only inventory profitability report. Profit is a gross
/// margin estimate based on the CURRENT confidential purchase cost; changing
/// acquisition prices later can change historical estimates. Never persist
/// purchase cost on customer-visible item or sale documents.
enum InventoryReportPeriod { month, year, all }

class InventoryTrendPoint {
  const InventoryTrendPoint({
    required this.key,
    required this.label,
    required this.salesMinor,
    required this.purchasesMinor,
    required this.estimatedProfitMinor,
  });
  final String key;
  final String label;
  final int salesMinor;
  final int purchasesMinor;
  final int estimatedProfitMinor;
}

class InventoryDepartmentAnalytics {
  const InventoryDepartmentAnalytics({
    required this.stockUnits,
    required this.soldUnits,
    required this.salesMinor,
    required this.purchaseMinor,
    required this.estimatedProfitMinor,
    required this.uncostedUnits,
    required this.trend,
    required this.limited,
    this.historicalCosts=false,
    this.stockValueMinor,
    this.uncostedStockUnits=0,
    this.cashReceivedMinor,
    this.periodSaleOutstandingMinor,
  });
  final int stockUnits;
  final int soldUnits;
  final int salesMinor;
  final int purchaseMinor;
  final int estimatedProfitMinor;
  final int uncostedUnits;
  final List<InventoryTrendPoint> trend;
  final bool limited;
  final bool historicalCosts;
  final int? stockValueMinor,cashReceivedMinor,periodSaleOutstandingMinor;
  final int uncostedStockUnits;
  bool get completeCostCoverage => uncostedUnits == 0 && !limited;

  factory InventoryDepartmentAnalytics.fromTenantReport(Map<String,dynamic> report){
    int number(Map<String,dynamic> row,String key,{bool signed=false}){
      final value=row[key];
      if(value is! int||(!signed&&value<0))throw FormatException('Invalid inventory report: $key');
      return value;
    }
    final points=report['trend'];
    final limited=report['limited'];
    if(points is! List||limited is! bool)throw const FormatException('Invalid inventory report');
    final trend=points.map((raw){
      if(raw is! Map)throw const FormatException('Invalid inventory trend');
      final row=Map<String,dynamic>.from(raw);
      if(row['key'] is! String||row['label'] is! String)throw const FormatException('Invalid inventory trend labels');
      return InventoryTrendPoint(key:row['key'] as String,label:row['label'] as String,
        salesMinor:number(row,'salesMinor'),purchasesMinor:number(row,'purchasesMinor'),estimatedProfitMinor:number(row,'estimatedProfitMinor',signed:true));
    }).toList();
    return InventoryDepartmentAnalytics(stockUnits:number(report,'stockUnits'),soldUnits:number(report,'soldUnits'),salesMinor:number(report,'salesMinor'),
      purchaseMinor:number(report,'purchaseMinor'),estimatedProfitMinor:number(report,'estimatedProfitMinor',signed:true),uncostedUnits:number(report,'uncostedUnits'),
      trend:trend,limited:limited,historicalCosts:true,stockValueMinor:number(report,'stockValueMinor'),uncostedStockUnits:number(report,'uncostedStockUnits'),
      cashReceivedMinor:number(report,'cashReceivedMinor'),periodSaleOutstandingMinor:number(report,'periodSaleOutstandingMinor'));
  }
}

DateTime? _reportDate(dynamic value) =>
    value is Timestamp ? value.toDate().toUtc().add(const Duration(hours:5)) : value is DateTime ? value : null;

String _dayKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
String _monthKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

bool _within(DateTime date, InventoryReportPeriod period,
    int year, int month) {
  if (period == InventoryReportPeriod.all) return true;
  if (date.year != year) return false;
  return period == InventoryReportPeriod.year || date.month == month;
}

InventoryDepartmentAnalytics calculateDepartmentInventoryAnalytics({
  required String department,
  required InventoryReportPeriod period,
  required int year,
  required int month,
  required List<Map<String, dynamic>> items,
  required List<Map<String, dynamic>> sales,
  required List<Map<String, dynamic>> purchases,
  required Map<String, int> currentCostsMinor,
  bool limited = false,
}) {
  final stock = items.where((item) =>
      item['department'] == department &&
      item['active'] == true && item['archived'] != true)
    .fold<int>(0, (total, item) =>
        total + ((item['stockQty'] as num?)?.toInt() ?? 0));

  final filteredSales = sales.where((row) {
    final date = _reportDate(row['soldAt']);
    return row['department'] == department && date != null &&
        _within(date, period, year, month);
  }).toList();
  final itemIds = {
    for (final item in items)
      (item['id'] ?? item['sku'] ?? '').toString(): item['department'],
  };
  final filteredPurchases = purchases.where((row) {
    final date = _reportDate(row['purchasedAt'] ?? row['recordedAt']);
    return itemIds[(row['itemId'] ?? '').toString()] == department &&
        date != null && _within(date, period, year, month);
  }).toList();

  final salesByKey = <String, int>{};
  final purchasesByKey = <String, int>{};
  final profitByKey = <String, int>{};
  String keyFor(DateTime date) => period == InventoryReportPeriod.month
      ? _dayKey(date) : _monthKey(date);
  var soldUnits = 0;
  var salesTotal = 0;
  var purchaseTotal = 0;
  var estimatedProfit = 0;
  var uncostedUnits = 0;
  for (final row in filteredSales) {
    final date = _reportDate(row['soldAt'])!;
    final key = keyFor(date);
    final amount = (row['totalMinor'] as num?)?.toInt() ?? 0;
    final qty = (row['quantity'] as num?)?.toInt() ?? 0;
    final itemId = (row['itemId'] ?? '').toString();
    final unitCost = currentCostsMinor[itemId];
    soldUnits += qty;
    salesTotal += amount;
    salesByKey[key] = (salesByKey[key] ?? 0) + amount;
    if (unitCost == null || unitCost <= 0) {
      uncostedUnits += qty;
    } else {
      final margin = amount - unitCost * qty;
      estimatedProfit += margin;
      profitByKey[key] = (profitByKey[key] ?? 0) + margin;
    }
  }
  for (final row in filteredPurchases) {
    final date = _reportDate(row['purchasedAt'] ?? row['recordedAt'])!;
    final key = keyFor(date);
    final amount = (row['totalCostMinor'] as num?)?.toInt() ?? 0;
    purchaseTotal += amount;
    purchasesByKey[key] = (purchasesByKey[key] ?? 0) + amount;
  }

  final dates = <DateTime>[];
  if (period == InventoryReportPeriod.month) {
    final days = DateTime(year, month + 1, 0).day;
    for (var day = 1; day <= days; day++) {
      dates.add(DateTime(year, month, day));
    }
  } else if (period == InventoryReportPeriod.year) {
    for (var m = 1; m <= 12; m++) {
      dates.add(DateTime(year, m));
    }
  } else {
    final allDates = [
      for (final row in filteredSales)
        if (_reportDate(row['soldAt']) != null) _reportDate(row['soldAt'])!,
      for (final row in filteredPurchases)
        if (_reportDate(row['purchasedAt'] ?? row['recordedAt']) != null)
          _reportDate(row['purchasedAt'] ?? row['recordedAt'])!,
    ];
    if (allDates.isEmpty) {
      dates.add(DateTime(year, month, 1));
    } else {
      allDates.sort();
      final first = allDates.first;
      final last = allDates.last;
      for (var date = DateTime(first.year, first.month);
          !date.isAfter(DateTime(last.year, last.month));
          date = DateTime(date.year, date.month + 1)) {
        dates.add(date);
      }
    }
  }
  final trends = [
    for (final date in dates)
      InventoryTrendPoint(
        key: keyFor(date),
        label: period == InventoryReportPeriod.month
            ? date.day.toString()
            : '${date.month.toString().padLeft(2, '0')}/${date.year.toString().substring(2)}',
        salesMinor: salesByKey[keyFor(date)] ?? 0,
        purchasesMinor: purchasesByKey[keyFor(date)] ?? 0,
        estimatedProfitMinor: profitByKey[keyFor(date)] ?? 0,
      ),
  ];

  return InventoryDepartmentAnalytics(
    stockUnits: stock,
    soldUnits: soldUnits,
    salesMinor: salesTotal,
    purchaseMinor: purchaseTotal,
    estimatedProfitMinor: estimatedProfit,
    uncostedUnits: uncostedUnits,
    trend: trends,
    limited: limited,
  );
}

class InventoryDepartmentAnalyticsRepository {
  InventoryDepartmentAnalyticsRepository({FirebaseFirestore? firestore,this.liveCache,this.tenant})
      : _db = firestore ?? FirebaseFirestore.instance;
  final FirebaseFirestore _db;
  final DashboardLiveCache? liveCache;
  final TenantInventoryClient? tenant;
  static const maxRecords = 2500;

  Future<InventoryDepartmentAnalytics> load({
    required String department,
    required InventoryReportPeriod period,
    required int year,
    required int month,
  }) async {
    if (department != 'canteen' && department != 'stationery') {
      throw ArgumentError('Choose a valid inventory department.');
    }
    if(tenant!=null){
      final report=await tenant!.request('inventoryReport',{'department':department,'period':period.name,'year':year,'month':month});
      return InventoryDepartmentAnalytics.fromTenantReport(report);
    }
    final scope=AnalyticsPeriod(period==InventoryReportPeriod.all?AnalyticsScope.all:period==InventoryReportPeriod.year?AnalyticsScope.year:AnalyticsScope.month,year,month);
    final rows=await Future.wait([
      liveCache?.read('inventory','items',_db.collection('inventory_items'))??analyticsDocuments(_db.collection('inventory_items')),
      liveCache?.read('inventory','costs',_db.collection('inventory_costs'))??analyticsDocuments(_db.collection('inventory_costs')),
      liveCache?.read('inventory','sales',scope.constrainTimestamp(_db.collection('inventory_sales'),'soldAt'))??analyticsDocuments(scope.constrainTimestamp(_db.collection('inventory_sales'),'soldAt')),
      liveCache?.read('inventory','purchases',scope.constrainTimestamp(_db.collection('inventory_purchases'),'purchasedAt'))??analyticsDocuments(scope.constrainTimestamp(_db.collection('inventory_purchases'),'purchasedAt')),
    ]);
    return calculateDepartmentInventoryAnalytics(
      department: department,
      period: period, year: year, month: month,
      items: [
        for (final doc in rows[0]) {...doc.data(), 'id': doc.id},
      ],
      sales: [for (final doc in rows[2]) doc.data()],
      purchases: [for (final doc in rows[3]) doc.data()],
      currentCostsMinor: {
        for (final doc in rows[1])
          if (doc.data()['unitCostMinor'] is num)
            doc.id: (doc.data()['unitCostMinor'] as num).toInt(),
      },
      limited:false,
    );
  }
}
