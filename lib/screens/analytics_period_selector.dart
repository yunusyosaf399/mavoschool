import 'package:flutter/material.dart';
import '../data/analytics_period.dart';

/// One compact, responsive row. Narrow windows and large accessibility
/// text sizes may scroll horizontally rather than wrapping or clipping.
class AnalyticsPeriodSelector extends StatelessWidget {
  const AnalyticsPeriodSelector({super.key, required this.value,
    required this.onChanged, this.recentLabel});
  final AnalyticsPeriod value;
  final ValueChanged<AnalyticsPeriod> onChanged;
  final String? recentLabel;

  String _scopeLabel(AnalyticsScope scope) => switch(scope) {
    AnalyticsScope.recent => recentLabel ?? 'Recent',
    AnalyticsScope.month => 'Monthly',
    AnalyticsScope.year => 'Yearly',
    AnalyticsScope.all => 'All time',
  };

  @override
  Widget build(BuildContext context) {
    final scopes = [
      if (recentLabel != null || value.scope == AnalyticsScope.recent) AnalyticsScope.recent,
      AnalyticsScope.month, AnalyticsScope.year, AnalyticsScope.all,
    ];
    final now = AnalyticsPeriod.current();
    final years = <int>{for (var y=now.year+1; y>=2000; y--) y, value.year}.toList()
      ..sort((a,b)=>b.compareTo(a));
    final showYear = value.scope == AnalyticsScope.month || value.scope == AnalyticsScope.year;
    final showMonth = value.scope == AnalyticsScope.month;
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 500;
        final factor = scale.clamp(1.0, 3.0).toDouble();
        final periodWidth = (wide ? 132.0 : 100.0) * factor;
        final yearWidth = (wide ? 92.0 : 72.0) * factor;
        final monthWidth = (wide ? 142.0 : 112.0) * factor;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            key: const Key('analytics_period_row'),
            children: [
              _CompactPeriodField<AnalyticsScope>(
                key: const Key('analytics_scope'),
                label: 'Reporting period', width: periodWidth,
                value: value.scope, options: scopes, text: _scopeLabel,
                onChanged: (scope) => onChanged(AnalyticsPeriod(scope,value.year,value.month)),
              ),
              if (showYear) ...[
                const SizedBox(width: 6),
                _CompactPeriodField<int>(
                  key: ValueKey('analytics_year_${value.year}'),
                  label: 'Year', width: yearWidth,
                  value: value.year, options: years, text: (year)=>year.toString(),
                  onChanged: (year)=>onChanged(AnalyticsPeriod(value.scope,year,value.month)),
                ),
              ],
              if (showMonth) ...[
                const SizedBox(width: 6),
                _CompactPeriodField<int>(
                  key: ValueKey('analytics_month_${value.month}'),
                  label: 'Month', width: monthWidth,
                  value: value.month, options: [for(var m=1;m<=12;m++)m],
                  text: (month)=>AnalyticsPeriod.names[month-1],
                  onChanged: (month)=>onChanged(AnalyticsPeriod(value.scope,value.year,month)),
                ),
              ],
            ],
          ),
        );
      }),
    );
  }
}

class _CompactPeriodField<T> extends StatelessWidget {
  const _CompactPeriodField({super.key, required this.label, required this.width,
    required this.value, required this.options, required this.text, required this.onChanged});
  final String label;
  final double width;
  final T value;
  final List<T> options;
  final String Function(T) text;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return Semantics(label: label, child: Tooltip(
      message: label,
      child: Container(
        width: width,
        height: 44 * scale.clamp(1.0, 3.0).toDouble(),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(9),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            isDense: true,
            icon: const Icon(Icons.keyboard_arrow_down, size: 16),
            style: TextStyle(color: colors.onSurface, fontSize: 13,
              fontWeight: FontWeight.w600),
            borderRadius: BorderRadius.circular(10),
            menuMaxHeight: 360,
            selectedItemBuilder: (context) => [
              for (final item in options) Align(alignment: Alignment.centerLeft,
                child: Text(text(item), maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            items: [
              for (final item in options) DropdownMenuItem<T>(value: item,
                child: Text(text(item), maxLines: 1, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (item) { if (item != null && item != value) onChanged(item); },
          ),
        ),
      ),
    ));
  }
}
