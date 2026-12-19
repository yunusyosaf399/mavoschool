# Appearance palettes and compact analytics

The added School Intelligence dashboard has been removed at the owner's request, including its independent Firestore reads, trend painter, and tests. The original finance preview, owner overview, detailed analytics, and report-sharing cache remain in place.

The shared analytics period selector now uses a compact single row of dropdowns for reporting scope, year and month. Yearly hides month; All time hides both year and month. Narrow windows or enlarged accessibility text scroll horizontally instead of wrapping. Period calculations and Firestore queries are unchanged.

Settings > Appearance supports independent light and dark Material color palettes, including a preview and local persistence. System mode switches between the two selections. Existing fixed semantic colors (errors, success, warnings) and school print branding are intentionally unchanged. Legacy screens that specify fixed colors may still need a separate color audit.

Tests: flutter analyze --no-fatal-infos; flutter test test/appearance_settings_test.dart test/analytics_period_selector_test.dart. Verify portrait, landscape and Windows and switching periods. No new dependencies or Firestore rule changes.
