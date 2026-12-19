import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_download_history.dart';

/// All callers keep the original linked-child collection path. Only date
/// bounds and limits change. A single-field date index suffices.
Query<Map<String,dynamic>> parentAttendanceHistoryQuery(
    Query<Map<String,dynamic>> query,SchoolDownloadHistory history,DateTime now){
  final range=schoolHistoryDateRange(history,now);
  if(range!=null){
    query=query.where('date',isGreaterThanOrEqualTo:range.from)
      .where('date',isLessThanOrEqualTo:range.to);
  }
  return query.orderBy('date',descending:true);
}
