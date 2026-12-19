/// View models for the local encrypted outbox. Counts are remaining local
/// entries, not confirmed server uploads or necessarily distinct students.
class OfflineUploadJob {
  OfflineUploadJob.fromMap(Map<String,dynamic> data):
    id=(data['jobId']??'').toString(),
    kind=(data['kind']??'attendance').toString(),
    state=(data['state']??'unknown').toString(),
    classId=(data['classId']??'').toString(),
    assessmentId=(data['assessmentId']??'').toString(),
    date=(data['date']??'').toString(),
    reason=(data['error']??'').toString(),
    createdAt=data['createdAt'] is int
      ?DateTime.fromMillisecondsSinceEpoch(data['createdAt'] as int):null,
    maximum=data['maximum'] is num?data['maximum'] as num:null,
    entries=Map<String,dynamic>.unmodifiable(
      data['marks'] is Map?Map<String,dynamic>.from(data['marks'] as Map):const {}),
    retryable=data['state']=='blocked'&&data['retryable']==true&&
      (data['jobId'] is String)&&(data['jobId'] as String).startsWith('job_');
  final String id,kind,state,classId,assessmentId,date,reason;
  final DateTime? createdAt;
  final num? maximum;
  final Map<String,dynamic> entries;
  final bool retryable;
  bool get pending=>state=='pending';
  bool get blocked=>state=='blocked';
  bool get needsInspection=>!pending&&!blocked;
  bool get attendanceConflict=>blocked&&kind=='attendance'&&id.startsWith('job_')&&
      reason=='Existing marks differ; contact the school to review';
  bool get scoreConflict=>blocked&&const ['exam','classwork'].contains(kind)&&
      id.startsWith('job_')&&assessmentId.isNotEmpty&&
      reason=='Existing score, assignment or assessment status changed';
  String get label=>switch(kind){
    'attendance'=>'Student attendance',
    'exam'=>'Examination marks',
    'classwork'=>'Assignment / classwork marks',
    _=>'Unknown upload',
  };
}

class OfflineUploadReport {
  OfflineUploadReport(List<Map<String,dynamic>> records,Map<String,int> usage):
    jobs=List.unmodifiable(records.map(OfflineUploadJob.fromMap)),
    teacherCacheBytes=usage['teacherCacheBytes']??0,
    outboxBytes=usage['outboxBytes']??0;
  final List<OfflineUploadJob> jobs;
  final int teacherCacheBytes,outboxBytes;
  int get pendingEntries=>jobs.where((j)=>j.pending).fold(0,(n,j)=>n+j.entries.length);
  int get blockedEntries=>jobs.where((j)=>j.blocked).fold(0,(n,j)=>n+j.entries.length);
  int get unreadableJobs=>jobs.where((j)=>j.needsInspection).length;
  int get retryableJobs=>jobs.where((j)=>j.retryable).length;
}
