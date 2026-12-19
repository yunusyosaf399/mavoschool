import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_repository.dart';
import 'staff_repository.dart';

/// Directory-only search. No fee, salary, marks or private attachments are
/// downloaded for each keystroke. A directory is loaded once per search mount.
class SchoolSearchDirectory {
  const SchoolSearchDirectory(this.students,this.staff,this.classes);
  final List<StudentRecord> students;
  final List<StaffMember> staff;
  final List<SchoolClass> classes;
  String classLabel(String id)=>classes.where((c)=>c.id==id).firstOrNull?.label??id;
  static Future<SchoolSearchDirectory> load()async{
    final db=FirebaseFirestore.instance;
    const server=GetOptions(source:Source.server);
    final results=await Future.wait([
      db.collection('students').get(server),
      db.collection('staff').get(server),
      db.collection('classes').get(server),
    ]).timeout(const Duration(seconds:30));
    return SchoolSearchDirectory(
      results[0].docs.map(StudentRecord.fromSnapshot).where((s)=>!s.isDraft).toList(),
      results[1].docs.map(StaffMember.fromSnapshot).toList(),
      results[2].docs.map(SchoolClass.fromSnapshot).toList(),
    );
  }
}
bool schoolSearchMatches(String query,Iterable<String> fields){
  final text=fields.join(' ').toLowerCase();
  return query.toLowerCase().trim().split(RegExp(r'\s+')).where((s)=>s.isNotEmpty).every(text.contains);
}
