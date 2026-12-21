import 'package:cloud_firestore/cloud_firestore.dart';

/// No global collection fallback. Authorization is enforced by Firestore rules.
class TenantDatabase {
  TenantDatabase(this.schoolId, {FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance {
    if (schoolId.isEmpty || schoolId.contains('/')) {
      throw ArgumentError.value(schoolId, 'schoolId');
    }
  }
  final String schoolId;
  final FirebaseFirestore _db;
  DocumentReference<Map<String,dynamic>> get school => _db.collection('schools').doc(schoolId);
  CollectionReference<Map<String,dynamic>> get classes => school.collection('classes');
  CollectionReference<Map<String,dynamic>> get students => school.collection('students');
  CollectionReference<Map<String,dynamic>> get staff => school.collection('staff');
}
