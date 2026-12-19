import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_listener_demand.dart';

void main(){
  test('two open screens retain one category until both close',(){
    final demand=SchoolListenerDemand();
    demand.acquire('Students');
    demand.acquire('Students');
    demand.release('Students');
    expect(demand.hasDemand('Students'),isTrue);
    demand.release('Students');
    expect(demand.hasDemand('Students'),isFalse);
  });
  test('manual download retains listener after last screen closes',(){
    final demand=SchoolListenerDemand();
    demand.acquire('Staff');
    expect(demand.beginDownload('Staff'),isTrue);
    expect(demand.beginDownload('Staff'),isFalse);
    demand.release('Staff');
    expect(demand.hasDemand('Staff'),isTrue);
    expect(demand.finishDownload('Staff'),isTrue);
    expect(demand.hasDemand('Staff'),isFalse);
  });
  test('manual completion does not close an open screen',(){
    final demand=SchoolListenerDemand();
    demand.acquire('Classes');
    demand.beginDownload('Classes');
    demand.finishDownload('Classes');
    expect(demand.hasDemand('Classes'),isTrue);
    demand.release('Classes');
    expect(demand.hasDemand('Classes'),isFalse);
  });
  test('logout clears all leases and downloads; late releases are harmless',(){
    final demand=SchoolListenerDemand();
    demand.acquire('Students');
    demand.beginDownload('Staff');
    demand.clear();
    demand.release('Students');
    expect(demand.hasDemand('Students'),isFalse);
    expect(demand.downloading('Staff'),isFalse);
    demand.acquire('Students');
    expect(demand.hasDemand('Students'),isTrue);
  });
  test('deferred categories exclude financial and attendance records',(){
    for(final key in ['Students','Staff','Classes','Examinations','Classwork','My examinations','My classwork']){
      expect(schoolOnDemandCategory(key),isTrue);
    }
    for(final key in ['Fee bills','Salary bills','My salary bills','Fee bills · child','Attendance · child','Examination marks · exam']){
      expect(schoolOnDemandCategory(key),isFalse);
    }
  });
}
