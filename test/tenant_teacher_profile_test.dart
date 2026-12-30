import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/tenant_teacher_profile.dart';

void main(){
  const staff='EMP-2026-0001';
  final data=<String,dynamic>{
    'profile':{'staffNo':staff,'fullName':'Example Teacher','designation':'Teacher',
      'joinDate':'2025-01-01','email':'teacher@example.test','phone':'123','qualification':'MSc',
      'subjectSpecialization':'Science','privateNotes':'not for the client'},
    'contract':{'type':'Permanent','startDate':'2025-01-01','endDate':'','details':'Agreed terms','signaturePath':'private.pdf'},
  };
  Map<String,dynamic> decode(Map<String,dynamic> value)=>TenantTeacherProfile.decode(value,staffId:staff);
  test('preserves original personal and employment fields without private metadata',(){
    final parsed=decode(data);
    expect(parsed['profile'],{
      'staffNo':staff,'fullName':'Example Teacher','designation':'Teacher','joinDate':'2025-01-01',
      'email':'teacher@example.test','phone':'123','qualification':'MSc','subjectSpecialization':'Science',
    });
    expect(parsed['contract'],{'type':'Permanent','startDate':'2025-01-01','endDate':'','details':'Agreed terms'});
  });
  test('missing contract is represented by empty details',(){
    expect(decode({...data,'contract':<String,dynamic>{}})['contract'],isEmpty);
  });
  test('wrong or missing linked staff number fails closed',(){
    expect(()=>decode({...data,'profile':{'staffNo':'EMP-2026-0002'}}),throwsStateError);
    expect(()=>decode({...data,'profile':{'fullName':'Unknown'}}),throwsStateError);
    expect(()=>TenantTeacherProfile.decode(data,staffId:'../staff'),throwsStateError);
  });
  test('rejects malformed or oversized personal and contract fields',(){
    expect(()=>decode({...data,'profile':[]}),throwsFormatException);
    expect(()=>decode({...data,'contract':{'details':123}}),throwsFormatException);
    expect(()=>decode({...data,'contract':{'details':List.filled(20001,'x').join()}}),throwsFormatException);
  });
}
