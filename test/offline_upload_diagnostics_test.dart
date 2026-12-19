import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/offline_upload_diagnostics.dart';

void main(){
  test('outbox reports count remaining entries separately from unreadable jobs',(){
    final report=OfflineUploadReport([
      {'jobId':'job_1','state':'pending','kind':'attendance','marks':{'A':'present','B':'absent'}},
      {'jobId':'job_2','state':'blocked','kind':'exam','marks':{'A':18},'retryable':true,'error':'Server rejected upload: PERMISSION_DENIED. Review with the school.'},
      {'jobId':'job_3','state':'blocked','kind':'classwork','marks':{'B':7,'C':8},'retryable':false,'error':'Existing marks differ'},
      {'jobId':'job_4','state':'unreadable','retryable':false},
    ],{'teacherCacheBytes':1000,'outboxBytes':200});
    expect(report.pendingEntries,2);
    expect(report.blockedEntries,3);
    expect(report.unreadableJobs,1);
    expect(report.retryableJobs,1);
    expect(report.teacherCacheBytes,1000);
    expect(report.outboxBytes,200);
    expect(report.jobs[1].entries['A'],18);
    expect(report.jobs[2].retryable,isFalse);
  });
  test('score review only exposes known blocked academic conflicts',(){
    final data={'jobId':'job_2','state':'blocked','kind':'exam','assessmentId':'e','error':'Existing score, assignment or assessment status changed'};
    expect(OfflineUploadJob.fromMap(data).scoreConflict,isTrue);
    expect(OfflineUploadJob.fromMap({...data,'kind':'classwork'}).scoreConflict,isTrue);
    expect(OfflineUploadJob.fromMap({...data,'state':'pending'}).scoreConflict,isFalse);
    expect(OfflineUploadJob.fromMap({...data,'error':'Server rejected upload: PERMISSION_DENIED. Review with the school.'}).scoreConflict,isFalse);
  });
  test('only blocked attendance value conflicts can be reviewed',(){
    final data={'jobId':'job_1','state':'blocked','kind':'attendance','error':'Existing marks differ; contact the school to review'};
    expect(OfflineUploadJob.fromMap(data).attendanceConflict,isTrue);
    expect(OfflineUploadJob.fromMap({...data,'kind':'exam'}).attendanceConflict,isFalse);
    expect(OfflineUploadJob.fromMap({...data,'state':'pending'}).attendanceConflict,isFalse);
    expect(OfflineUploadJob.fromMap({...data,'error':'Attendance class assignment changed'}).attendanceConflict,isFalse);
  });
  test('retry is only presented for a blocked job with a native eligibility flag and id',(){
    for(final data in [
      {'state':'pending','retryable':true,'jobId':'job_1'},
      {'state':'blocked','retryable':false,'jobId':'job_2'},
      {'state':'blocked','retryable':true,'jobId':'cache_1'},
      {'state':'unreadable','retryable':true,'jobId':'job_3'},
    ]){
      expect(OfflineUploadJob.fromMap(data).retryable,isFalse);
    }
  });
}
