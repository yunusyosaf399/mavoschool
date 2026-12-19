import 'finance_schedule_zones.dart';

class FinanceAutomationPreference {
  const FinanceAutomationPreference({
    required this.category,
    required this.scheduleDay,
    required this.automaticEnabled,
    this.scheduleTimeZone=financeDefaultZone,
    this.scheduleMinute=financeDefaultMinute,
  });

  final String category;
  final int scheduleDay;
  final bool automaticEnabled;
  final String scheduleTimeZone;
  final int scheduleMinute;

  FinanceAutomationPreference copyWith({
    int? scheduleDay,
    bool? automaticEnabled,
    String? scheduleTimeZone,
    int? scheduleMinute,
  }) => FinanceAutomationPreference(
    category: category,
    scheduleDay: scheduleDay ?? this.scheduleDay,
    automaticEnabled: automaticEnabled ?? this.automaticEnabled,
    scheduleTimeZone:scheduleTimeZone??this.scheduleTimeZone,
    scheduleMinute:scheduleMinute??this.scheduleMinute,
  );
}

class FinanceAutomationPlan {
  const FinanceAutomationPlan({
    required this.id,
    required this.name,
    required this.amountMinor,
    required this.scheduleDay,
    required this.active,
    required this.automaticEnabled,
    this.scheduleTimeZone=financeDefaultZone,
    this.scheduleMinute=financeDefaultMinute,
    this.cloudflareConfigured=false,
  });

  final String id;
  final String name;
  final int amountMinor;
  final int scheduleDay;
  final bool active;
  final bool automaticEnabled;
  final String scheduleTimeZone;
  final int scheduleMinute;
  final bool cloudflareConfigured;

  FinanceAutomationPlan copyWith({
    int? scheduleDay,
    bool? automaticEnabled,
    String? scheduleTimeZone,
    int? scheduleMinute,
  }) => FinanceAutomationPlan(
    id: id,
    name: name,
    amountMinor: amountMinor,
    scheduleDay: scheduleDay ?? this.scheduleDay,
    active: active,
    automaticEnabled: automaticEnabled ?? this.automaticEnabled,
    scheduleTimeZone:scheduleTimeZone??this.scheduleTimeZone,
    scheduleMinute:scheduleMinute??this.scheduleMinute,
    cloudflareConfigured:cloudflareConfigured,
  );
}

class FinanceAutomationSnapshot {
  const FinanceAutomationSnapshot({
    required this.preferences,
    required this.plans,
    this.lastHeartbeat,
    this.lastCompleted,
    this.backend='',
  });

  final Map<String, FinanceAutomationPreference> preferences;
  final List<FinanceAutomationPlan> plans;
  final DateTime? lastHeartbeat;
  final DateTime? lastCompleted;
  final String backend;

  /// A stale worker heartbeat is not evidence that the scheduler is online.
  bool workerConnected(DateTime now) {
    final last = lastHeartbeat;
    if (last == null || backend!='cloudflare_v1') return false;
    final difference = now.difference(last);
    return difference >= Duration.zero &&
        difference < const Duration(minutes: 30);
  }
}

const financeSchedulerCategories = <String, String>{
  'tuition': 'Tuition fees',
  'transport': 'Transport fees',
  'salary': 'Teacher salaries',
};
