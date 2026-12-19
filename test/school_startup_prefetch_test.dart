import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_startup_prefetch.dart';

void main(){
  testWidgets('background queries stagger, skip already started work and clear on logout',(tester)async{
    final queue=SchoolStartupPrefetch();
    final started=<String>[];
    final live=<String>{};
    queue.schedule(['Classes','Students','Staff','Examinations'],
      shouldStart:(key)=>!live.contains(key),
      start:(key){started.add(key);live.add(key);});
    expect(queue.pendingCount,4);
    await tester.pump(const Duration(milliseconds:1));
    expect(started,['Classes']);
    // Screen opens before its delayed background slot.
    live.add('Students');queue.cancel('Students');
    await tester.pump(const Duration(milliseconds:240));
    expect(started,['Classes','Staff']);
    queue.clear();
    await tester.pump(const Duration(seconds:1));
    expect(started,['Classes','Staff']);
    expect(queue.pendingCount,0);
  });
  testWidgets('duplicate queued categories and revoked scope do not start extra work',(tester)async{
    final queue=SchoolStartupPrefetch();
    final started=<String>[];
    var verified=true;
    void schedule()=>queue.schedule(['A','B'],
      shouldStart:(_)=>verified,start:started.add);
    schedule();schedule();
    expect(queue.pendingCount,2);
    await tester.pump(const Duration(milliseconds:1));
    expect(started,['A']);
    verified=false;
    await tester.pump(const Duration(milliseconds:150));
    expect(started,['A']);
    expect(queue.pendingCount,0);
  });
}
