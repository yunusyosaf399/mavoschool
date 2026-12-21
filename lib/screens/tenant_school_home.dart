import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'tenant_classes.dart';
import 'tenant_people.dart';

class TenantSchoolHome extends StatefulWidget {
  const TenantSchoolHome({super.key, required this.user, this.schoolId});
  final User user;
  final String? schoolId;
  @override
  State<TenantSchoolHome> createState() => _TenantSchoolHomeState();
}

class _TenantSchoolHomeState extends State<TenantSchoolHome> {
  late final school = FirebaseFirestore.instance.collection('schools').doc(widget.schoolId ?? widget.user.uid);
  late final stream = school.snapshots(includeMetadataChanges: true);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My school'), actions: [
      IconButton(onPressed: () => FirebaseAuth.instance.signOut(), icon: const Icon(Icons.logout)),
    ]),
    body: StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        final doc = snap.data;
        if (snap.hasError) return const Center(child: Text('School access unavailable. Contact support.'));
        if (doc == null || doc.metadata.isFromCache || doc.metadata.hasPendingWrites) {
          return const Center(child: Text('Waiting for server verification'));
        }
        final data = doc.data();
        if (data == null || (widget.schoolId == null && data['applicantUid'] != widget.user.uid)) {
          return const Center(child: Text('No linked school. Contact support.'));
        }
        final active = data['status'] == 'active';
        return ListView(padding: const EdgeInsets.all(24), children: [
          Text((data['name'] ?? '').toString(), style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          Text('Status: ${data['status']}'),
          const SizedBox(height: 12),
          Text(active ? 'Your school is activated. Operational modules are being migrated to the isolated school database.' : 'Operational access is unavailable until your school is active. Contact platform support.'),
          const SizedBox(height: 16),
          ListTile(leading: const Icon(Icons.class_outlined), title: const Text('Classes'), enabled: active, onTap: active ? () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TenantClasses(schoolId: school.id))) : null),
          for (final students in [true,false]) ListTile(leading: Icon(students ? Icons.school_outlined : Icons.people_outline), title: Text(students ? 'Students' : 'Staff'), enabled: active, onTap: active ? () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TenantPeople(schoolId: school.id, students: students))) : null),
          for (final name in ['Attendance','Fees','Examinations','Documents'])
            ListTile(leading: const Icon(Icons.lock_outline),title: Text(name),subtitle: const Text('Tenant migration pending')),
        ]);
      },
    ),
  );
}
