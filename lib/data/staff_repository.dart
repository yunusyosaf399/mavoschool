import 'school_tenant_scope.dart';
import 'school_admin_client.dart';
import 'database_usage.dart';
import 'school_sync_session.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'class_subject_repository.dart';

const staffTypes = <String, String>{
  'teacher': 'Teacher',
  'administration': 'Administration',
  'office': 'Office staff',
  'support': 'Support staff',
};

String staffDisplayName(String first, String middle, String last) =>
    [first.trim(), middle.trim(), last.trim()]
        .where((part) => part.isNotEmpty)
        .join(' ');

String staffNumber(int year, int sequence) {
  if (year < 2000 || year > 2200 || sequence < 1 || sequence > 9999) {
    throw ArgumentError('Invalid staff registration sequence.');
  }
  return 'EMP-${year}-${sequence.toString().padLeft(4, '0')}';
}

String teacherAssignmentId(String staffId, String classId, String subject) {
  if (staffId.isEmpty || classId.isEmpty ||
      staffId.contains('/') || classId.contains('/')) {
    throw ArgumentError('Choose a valid staff member and class.');
  }
  final name = subject.trim().toLowerCase().replaceAll(
    RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  if (name.isEmpty) {
    throw ArgumentError('Enter a subject for this assignment.');
  }
  return '${staffId}__${classId}__${name}';
}

class StaffInput {
  const StaffInput({
    required this.firstName,
    required this.lastName,
    required this.roleType,
    required this.designation,
    required this.phone,
    required this.joinDate,
    this.middleName = '',
    this.email = '',
    this.whatsapp = '',
    this.qualification = '',
    this.address = '',
    this.guardianName = '',
    this.dateOfBirth = '',
    this.gender = '',
    this.nationality = '',
    this.alternateEmail = '',
    this.emergencyContactName = '',
    this.emergencyContactPhone = '',
    this.presentAddress = '',
    this.permanentAddress = '',
    this.city = '',
    this.postalCode = '',
    this.country = '',
    this.highestQualification = '',
    this.educationDetails = '',
    this.subjectSpecialization = '',
    this.experienceYears = '',
    this.previousEmployer = '',
  });

  final String firstName;
  final String middleName;
  final String lastName;
  final String roleType;
  final String designation;
  final String phone;
  final String email;
  final String whatsapp;
  final String joinDate;
  final String qualification;
  final String address;
  final String guardianName;
  final String dateOfBirth;
  final String gender;
  final String nationality;
  final String alternateEmail;
  final String emergencyContactName;
  final String emergencyContactPhone;
  final String presentAddress;
  final String permanentAddress;
  final String city;
  final String postalCode;
  final String country;
  final String highestQualification;
  final String educationDetails;
  final String subjectSpecialization;
  final String experienceYears;
  final String previousEmployer;

  String get fullName => staffDisplayName(firstName, middleName, lastName);

  String? validate() {
    if (firstName.trim().isEmpty || lastName.trim().isEmpty) {
      return 'Enter staff first and last name.';
    }
    if (!staffTypes.containsKey(roleType)) return 'Choose a staff category.';
    if (designation.trim().isEmpty) return 'Enter the staff designation.';
    if (phone.trim().isEmpty) return 'Enter a contact phone number.';
    final emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
    if (email.trim().isNotEmpty && !emailPattern.hasMatch(email.trim())) {
      return 'Enter a valid email address.';
    }
    if (alternateEmail.trim().isNotEmpty &&
        !emailPattern.hasMatch(alternateEmail.trim())) {
      return 'Enter a valid alternate email address.';
    }
    final parsed = DateTime.tryParse(joinDate);
    if (parsed == null || parsed.year < 1950 ||
        parsed.isAfter(DateTime.now().add(const Duration(days: 1)))) {
      return 'Choose a valid date of joining.';
    }
    return null;
  }

  Map<String, dynamic> toFirestoreFields() => {
    'firstName': firstName.trim(),
    'middleName': middleName.trim(),
    'lastName': lastName.trim(),
    'fullName': fullName,
    'searchName': fullName.toLowerCase(),
    'roleType': roleType,
    'designation': designation.trim(),
    'phone': phone.trim(),
    'email': email.trim().toLowerCase(),
    'alternateEmail': alternateEmail.trim().toLowerCase(),
    'whatsapp': whatsapp.trim(),
    'joinDate': joinDate,
    'qualification': highestQualification.trim().isEmpty
        ? qualification.trim() : highestQualification.trim(),
    'highestQualification': highestQualification.trim().isEmpty
        ? qualification.trim() : highestQualification.trim(),
    'address': presentAddress.trim().isEmpty
        ? address.trim() : presentAddress.trim(),
    'guardianName': guardianName.trim(),
    'dateOfBirth': dateOfBirth.trim(),
    'gender': gender.trim(),
    'nationality': nationality.trim(),
    'emergencyContactName': emergencyContactName.trim(),
    'emergencyContactPhone': emergencyContactPhone.trim(),
    'presentAddress': presentAddress.trim().isEmpty
        ? address.trim() : presentAddress.trim(),
    'permanentAddress': permanentAddress.trim(),
    'city': city.trim(),
    'postalCode': postalCode.trim(),
    'country': country.trim(),
    'educationDetails': educationDetails.trim(),
    'subjectSpecialization': subjectSpecialization.trim(),
    'experienceYears': experienceYears.trim(),
    'previousEmployer': previousEmployer.trim(),
  };
}

class StaffMember {
  const StaffMember({
    required this.id,
    required this.staffNo,
    required this.fullName,
    required this.roleType,
    required this.designation,
    required this.phone,
    required this.active,
    this.firstName = '',
    this.middleName = '',
    this.lastName = '',
    this.email = '',
    this.whatsapp = '',
    this.joinDate = '',
    this.qualification = '',
    this.address = '',
    this.guardianName = '',
    this.dateOfBirth = '',
    this.gender = '',
    this.nationality = '',
    this.alternateEmail = '',
    this.emergencyContactName = '',
    this.emergencyContactPhone = '',
    this.presentAddress = '',
    this.permanentAddress = '',
    this.city = '',
    this.postalCode = '',
    this.country = '',
    this.highestQualification = '',
    this.educationDetails = '',
    this.subjectSpecialization = '',
    this.experienceYears = '',
    this.previousEmployer = '',
  });

  final String id;
  final String staffNo;
  final String fullName;
  final String roleType;
  final String designation;
  final String phone;
  final bool active;
  final String firstName;
  final String middleName;
  final String lastName;
  final String email;
  final String whatsapp;
  final String joinDate;
  final String qualification;
  final String address;
  final String guardianName;
  final String dateOfBirth;
  final String gender;
  final String nationality;
  final String alternateEmail;
  final String emergencyContactName;
  final String emergencyContactPhone;
  final String presentAddress;
  final String permanentAddress;
  final String city;
  final String postalCode;
  final String country;
  final String highestQualification;
  final String educationDetails;
  final String subjectSpecialization;
  final String experienceYears;
  final String previousEmployer;

  bool get isTeacher => roleType == 'teacher';

  List<String> get accountEmails => [email, alternateEmail]
      .map((value) => value.trim().toLowerCase())
      .where((value) =>
          RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value))
      .toSet()
      .toList();

  StaffInput get asInput => StaffInput(
    firstName: firstName,
    middleName: middleName,
    lastName: lastName,
    roleType: roleType,
    designation: designation,
    phone: phone,
    email: email,
    alternateEmail: alternateEmail,
    whatsapp: whatsapp,
    joinDate: joinDate,
    qualification: qualification,
    address: address,
    guardianName: guardianName,
    dateOfBirth: dateOfBirth,
    gender: gender,
    nationality: nationality,
    emergencyContactName: emergencyContactName,
    emergencyContactPhone: emergencyContactPhone,
    presentAddress: presentAddress,
    permanentAddress: permanentAddress,
    city: city,
    postalCode: postalCode,
    country: country,
    highestQualification: highestQualification,
    educationDetails: educationDetails,
    subjectSpecialization: subjectSpecialization,
    experienceYears: experienceYears,
    previousEmployer: previousEmployer,
  );

  factory StaffMember.fromSnapshot(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data() ?? <String, dynamic>{};
    String value(String key) => (data[key] as String?) ?? '';
    return StaffMember(
      id: snapshot.id,
      staffNo: value('staffNo').isEmpty ? snapshot.id : value('staffNo'),
      fullName: value('fullName'),
      firstName: value('firstName'),
      middleName: value('middleName'),
      lastName: value('lastName'),
      roleType: value('roleType'),
      designation: value('designation'),
      phone: value('phone'),
      email: value('email'),
      alternateEmail: value('alternateEmail'),
      whatsapp: value('whatsapp'),
      joinDate: value('joinDate'),
      qualification: value('qualification'),
      address: value('address'),
      guardianName: value('guardianName'),
      dateOfBirth: value('dateOfBirth'),
      gender: value('gender'),
      nationality: value('nationality'),
      emergencyContactName: value('emergencyContactName'),
      emergencyContactPhone: value('emergencyContactPhone'),
      presentAddress: value('presentAddress'),
      permanentAddress: value('permanentAddress'),
      city: value('city'),
      postalCode: value('postalCode'),
      country: value('country'),
      highestQualification: value('highestQualification'),
      educationDetails: value('educationDetails'),
      subjectSpecialization: value('subjectSpecialization'),
      experienceYears: value('experienceYears'),
      previousEmployer: value('previousEmployer'),
      active: data['active'] != false,
    );
  }
}

class TeacherAssignment {
  const TeacherAssignment({
    required this.id,
    required this.staffId,
    required this.classId,
    required this.subject,
    required this.active,
    this.className = '',
    this.subjectId = '',
  });

  final String id;
  final String staffId;
  final String classId;
  final String subject;
  final String subjectId;
  final bool active;
  final String className;

  factory TeacherAssignment.fromSnapshot(
    DocumentSnapshot<Map<String, dynamic>> snapshot,
  ) {
    final data = snapshot.data() ?? <String, dynamic>{};
    return TeacherAssignment(
      id: snapshot.id,
      staffId: (data['staffId'] as String?) ?? '',
      classId: (data['classId'] as String?) ?? '',
      subject: (data['subject'] as String?) ?? '',
      subjectId: (data['subjectId'] as String?) ?? '',
      active: data['active'] != false,
      className: (data['className'] as String?) ?? '',
    );
  }
}

/// Online-first staff and assignment catalog. Records are soft-archived.
class StaffRepository {
  StaffRepository({FirebaseFirestore? firestore, SchoolTenantScope? tenant})
      : _db = firestore ?? FirebaseFirestore.instance, _tenant = tenant;
  Future<Map<String,dynamic>> _adminRequest(String action, Map<String,dynamic> values) {
    if (_tenant != null) return SchoolAdminClient().request(action, values, _tenant.schoolId);
    return SchoolAdminClient().request(action, values);
  }
  final SchoolTenantScope? _tenant;
  CollectionReference<Map<String,dynamic>> _collection(String name) =>
      _tenant?.collection(name) ?? _db.collection(name);

  final FirebaseFirestore _db;

  Stream<List<StaffMember>> watchStaff() => _tenant != null ? _collection('staff').orderBy('searchName').limit(500).snapshots(includeMetadataChanges:true).where((s)=>!s.metadata.isFromCache&&!s.metadata.hasPendingWrites).map((s)=>s.docs.map(StaffMember.fromSnapshot).toList()) :
      SchoolSyncSession.instance.watchReadOnly(
        _collection('staff').orderBy('searchName').limit(500),
      ).map((docs) => docs.map(StaffMember.fromSnapshot).toList());

  Stream<List<TeacherAssignment>> watchAssignments() => _collection('teacher_assignments')
      .limit(1000)
      .snapshots(includeMetadataChanges:true)
      .where((s)=>_tenant==null||(!s.metadata.isFromCache&&!s.metadata.hasPendingWrites))
      .map((snapshot) =>
          snapshot.docs.map(TeacherAssignment.fromSnapshot).toList());

  Stream<List<TeacherAssignment>> watchAssignmentsForStaff(String staffId) =>
      _collection('teacher_assignments')
          .where('staffId', isEqualTo: staffId)
          .limit(1000)
          .snapshots(includeMetadataChanges:true)
      .where((s)=>_tenant==null||(!s.metadata.isFromCache&&!s.metadata.hasPendingWrites))
          .map((snapshot) => snapshot.docs
              .map(TeacherAssignment.fromSnapshot)
              .where((assignment) => assignment.active)
              .toList());

  /// Rebuilds the compact staff/class access index from active assignments.
  /// This is an owner/principal migration for assignments created before the
  /// teacher portal was enabled.
  Future<int> syncTeacherClassLinks() async {
    final marker = _collection('system_migrations')
        .doc('teacher_class_links_v1');
    final markerSnapshot = await marker.get(
      const GetOptions(source: Source.server),
    );
    if (markerSnapshot.data()?['completed'] == true) {
      return (markerSnapshot.data()?['count'] as num?)?.toInt() ?? 0;
    }
    final snapshot = await _collection('teacher_assignments')
        .limit(1000).get(const GetOptions(source: Source.server));
    final grouped = <String, Map<String, dynamic>>{};
    for (final doc in snapshot.docs) {
      final data = doc.data();
      if (data['active'] != true) continue;
      final staffId = (data['staffId'] as String?) ?? '';
      final classId = (data['classId'] as String?) ?? '';
      if (staffId.isEmpty || classId.isEmpty) continue;
      final id = '${staffId}__${classId}';
      final entry = grouped.putIfAbsent(id, () => {
        'staffId': staffId,
        'classId': classId,
        'className': (data['className'] as String?) ?? '',
        'assignmentIds': <String>[],
        'active': true,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      (entry['assignmentIds'] as List<String>).add(doc.id);
    }
    const chunkSize = 400;
    final entries = grouped.entries.toList();
    for (var start = 0; start < entries.length; start += chunkSize) {
      final batch = _db.batch();
      for (final entry in entries.skip(start).take(chunkSize)) {
        batch.set(
          _collection('teacher_class_links').doc(entry.key),
          entry.value,
          SetOptions(merge: true),
        );
      }
      await batch.commit();
    }
    await marker.set({
      'completed': true,
      'count': grouped.length,
      'completedAt': FieldValue.serverTimestamp(),
    });
    return grouped.length;
  }

  Future<void> createStaff(StaffInput input) async {
    final error = input.validate();
    if (error != null) throw ArgumentError(error);
    final year = DateTime.now().year;
    if(_tenant != null || SchoolAdminClient.atomicDirectoryWrites){
      await _adminRequest('directoryCreateStaff',{'year':year,'fields':input.toFirestoreFields()});
      return;
    }
    final counter = _collection('counters')
        .doc('staff_registration_${year}');
    try {
      await _db.runTransaction((transaction) async {
        final counterSnapshot = await transaction.get(counter);
        final next = ((counterSnapshot.data()?['last'] as num?)?.toInt() ?? 0) + 1;
        final number = staffNumber(year, next);
        final staffRef = _collection('staff').doc(number);
        final existing = await transaction.get(staffRef);
        if (existing.exists) {
          throw StateError(
            'Staff number already exists. Check the staff registration counter.',
          );
        }
        transaction.set(counter, {
          'last': next,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        transaction.set(staffRef, {
          ...input.toFirestoreFields(),
          'staffNo': number,
          'active': true,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
      DatabaseUsage.instance.record('Staff management',reads:2,writes:2);
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied') {
        throw StateError(
          'Staff registration was blocked by Firestore Rules. Publish the '
          'latest firestore.rules from GitHub in Firebase Console, then '
          'confirm you are signed in as the approved school owner.',
        );
      }
      rethrow;
    }
  }

  Future<void> updateStaff(String id, StaffInput input) async {
    final error = input.validate();
    if (error != null) throw ArgumentError(error);
    if (id.isEmpty || id.contains('/')) throw ArgumentError('Invalid staff ID');
    if(_tenant != null || SchoolAdminClient.atomicDirectoryWrites){
      await _adminRequest('directoryUpdateStaff',{'id':id,'fields':input.toFirestoreFields()});
      return;
    }
    await _collection('staff').doc(id).update({
      ...input.toFirestoreFields(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    DatabaseUsage.instance.record('Staff management',writes:1);
  }

  Future<void> setStaffActive(String id, bool active) async {
    if(_tenant != null || SchoolAdminClient.atomicDirectoryWrites){
      await _adminRequest('directorySetStaffActive',{'id':id,'active':active});
      return;
    }
    await _collection('staff').doc(id).update({
      'active': active,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    DatabaseUsage.instance.record('Staff management',writes:1);
  }

  String _classLabel(Map<String, dynamic> data) {
    final name = (data['name'] as String?) ?? '';
    final section = (data['section'] as String?) ?? '';
    return [name, section].where((value) => value.isNotEmpty).join(' – ');
  }

  /// Compatibility entrypoint: subjects must already exist in the class catalog.
  Future<void> assignTeacher({
    required String staffId,
    required String classId,
    required String subject,
  }) async {
    final id = classSubjectId(subject);
    if (id.isEmpty) throw ArgumentError('Choose a class subject.');
    final doc = await _collection('classes').doc(classId)
        .collection('subjects').doc(id).get();
    if (!doc.exists) {
      throw StateError('First create this subject under Classes → Subjects.');
    }
    await assignTeacherSubjects(
      staffId: staffId,
      subjects: [ClassSubject.fromSnapshot(doc)],
    );
  }

  /// Assign up to six subjects across any classes in one atomic transaction.
  /// All subject identities are checked against active class catalogs on server.
  Future<void> assignTeacherSubjects({
    required String staffId,
    required List<ClassSubject> subjects,
  }) async {
    if (staffId.isEmpty || staffId.contains('/') ||
        subjects.isEmpty || subjects.length > 6) {
      throw ArgumentError('Select 1–6 class subjects per save.');
    }
    final unique = <String>{};
    for (final subject in subjects) {
      if (!subject.active || subject.classId.isEmpty ||
          subject.classId.contains('/') || subject.id.isEmpty ||
          subject.id.contains('/') || subject.name.trim().isEmpty ||
          subject.id != classSubjectId(subject.name) ||
          !unique.add('${subject.classId}/${subject.id}')) {
        throw ArgumentError('Select different active subjects from the class catalog.');
      }
    }
    if (_tenant != null) {
      await _adminRequest('directoryAssignTeacherSubjects', {'staffId':staffId,'subjects':[for(final s in subjects) {'classId':s.classId,'id':s.id,'name':s.name}]});
      return;
    }
    final classIds = subjects.map((item) => item.classId).toSet();
    await _db.runTransaction((tx) async {
      final staffRef = _collection('staff').doc(staffId);
      final staffSnapshot = await tx.get(staffRef);
      if (staffSnapshot.data()?['active'] != true ||
          staffSnapshot.data()?['roleType'] != 'teacher') {
        throw StateError('Select an active teacher.');
      }

      final classes = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      final links = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      for (final classId in classIds) {
        classes[classId] = await tx.get(_collection('classes').doc(classId));
        links[classId] = await tx.get(_collection('teacher_class_links')
            .doc('${staffId}__${classId}'));
      }

      final assignments = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      for (final subject in subjects) {
        final catalog = await tx.get(_collection('classes').doc(subject.classId)
            .collection('subjects').doc(subject.id));
        if (catalog.data()?['active'] != true ||
            catalog.data()?['name'] != subject.name) {
          throw StateError('A selected class subject has changed or is archived.');
        }
        final id = teacherAssignmentId(staffId, subject.classId, subject.name);
        assignments[id] = await tx.get(
          _collection('teacher_assignments').doc(id));
      }

      for (final classId in classIds) {
        if (classes[classId]?.data()?['active'] != true) {
          throw StateError('Only active classes can receive teachers.');
        }
      }
      for (final subject in subjects) {
        final id = teacherAssignmentId(staffId, subject.classId, subject.name);
        if (assignments[id]!.data()?['active'] == true) {
          throw StateError('${subject.name} is already assigned to this teacher in this class.');
        }
      }

      // Commit all the chosen subject links and each affected class index.
      for (final classId in classIds) {
        final ids = (links[classId]?.data()?['assignmentIds']
            as List<dynamic>? ?? []).map((item) => item.toString()).toSet();
        for (final subject in subjects.where((s) => s.classId == classId)) {
          ids.add(teacherAssignmentId(staffId, classId, subject.name));
        }
        tx.set(_collection('teacher_class_links')
            .doc('${staffId}__${classId}'), {
          'staffId': staffId,
          'classId': classId,
          'className': _classLabel(classes[classId]!.data() ?? {}),
          'assignmentIds': ids.toList(),
          'active': true,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }

      for (final subject in subjects) {
        final id = teacherAssignmentId(staffId, subject.classId, subject.name);
        final doc = _collection('teacher_assignments').doc(id);
        final fields = <String, dynamic>{
          'subjectId': subject.id,
          'className': _classLabel(classes[subject.classId]!.data() ?? {}),
          'active': true,
          'updatedAt': FieldValue.serverTimestamp(),
        };
        if (assignments[id]!.exists) {
          tx.update(doc, fields);
        } else {
          tx.set(doc, {
            ...fields,
            'staffId': staffId,
            'classId': subject.classId,
            'subject': subject.name,
            'createdAt': FieldValue.serverTimestamp(),
          });
        }
      }
    });
  }

  Future<void> setAssignmentActive(String id, bool active) async {
    if (id.isEmpty || id.contains('/')) {
      throw ArgumentError('Invalid assignment.');
    }
    if (_tenant != null) {
      await _adminRequest('directorySetAssignmentActive', {'id':id,'active':active});
      return;
    }
    final assignmentRef = _collection('teacher_assignments').doc(id);
    await _db.runTransaction((transaction) async {
      final assignmentSnapshot = await transaction.get(assignmentRef);
      if (!assignmentSnapshot.exists) {
        throw StateError('Teacher assignment not found.');
      }
      final data = assignmentSnapshot.data() ?? <String, dynamic>{};
      final staffId = (data['staffId'] as String?) ?? '';
      final classId = (data['classId'] as String?) ?? '';
      if (staffId.isEmpty || classId.isEmpty) {
        throw StateError('Teacher assignment is incomplete.');
      }
      final staffRef = _collection('staff').doc(staffId);
      final classRef = _collection('classes').doc(classId);
      final classLinkRef = _collection('teacher_class_links')
          .doc('${staffId}__${classId}');
      final classLinkSnapshot = await transaction.get(classLinkRef);
      if (active) {
        final staff = await transaction.get(staffRef);
        final schoolClass = await transaction.get(classRef);
        if (!staff.exists || staff.data()?['active'] != true ||
            staff.data()?['roleType'] != 'teacher' ||
            !schoolClass.exists || schoolClass.data()?['active'] != true) {
          throw StateError('Only active teachers and classes can be restored.');
        }
      }
      final ids = (classLinkSnapshot.data()?['assignmentIds'] as List<dynamic>? ?? [])
          .map((value) => value.toString()).toSet();
      if (active) {
        ids.add(id);
      } else {
        ids.remove(id);
      }
      transaction.update(assignmentRef, {
        'active': active,
        'updatedAt': FieldValue.serverTimestamp(),
      });
      transaction.set(classLinkRef, {
        'staffId': staffId,
        'classId': classId,
        'assignmentIds': ids.toList(),
        'active': ids.isNotEmpty,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    });
  }
}
