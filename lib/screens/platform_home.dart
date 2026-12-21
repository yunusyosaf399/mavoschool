import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

class PlatformHome extends StatefulWidget {
  const PlatformHome({super.key, required this.user});
  final User user;
  @override
  State<PlatformHome> createState() => _PlatformHomeState();
}

class _PlatformHomeState extends State<PlatformHome> {
  late Stream<DocumentSnapshot<Map<String, dynamic>>> access;
  @override
  void initState() {
    super.initState();
    access = _stream();
  }
  Stream<DocumentSnapshot<Map<String, dynamic>>> _stream() =>
      FirebaseFirestore.instance.collection('platform_admins')
          .doc(widget.user.uid).snapshots(includeMetadataChanges: true);
  Widget _status(String message, {bool retry = false}) => Scaffold(
    appBar: AppBar(title: const Text('MavoSchool')),
    body: Center(child: Padding(padding: const EdgeInsets.all(24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(message, textAlign: TextAlign.center),
        if (retry) TextButton(onPressed: () => setState(() => access = _stream()), child: const Text('Retry')),
        TextButton(onPressed: () => FirebaseAuth.instance.signOut(), child: const Text('Sign out')),
      ]))));
  @override
  Widget build(BuildContext context) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: access,
    builder: (context, snapshot) {
      if (snapshot.hasError) return _status('Platform access could not be verified. Contact support or retry.', retry: true);
      final doc = snapshot.data;
      if (doc == null || doc.metadata.isFromCache || doc.metadata.hasPendingWrites) {
        return _status('Connecting to verify platform access…', retry: true);
      }
      final data = doc.data();
      if (data == null) return _status('School onboarding is not available yet. Contact MavoSchool to register.');
      if (data['active'] != true || data['role'] != 'super_admin') {
        return _status('Platform administrator access is unavailable.');
      }
      return const _PlatformDashboard();
    });
}

class _PlatformDashboard extends StatelessWidget {
  const _PlatformDashboard();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('MavoSchool Admin'), actions: [
      IconButton(tooltip: 'Sign out', onPressed: () => FirebaseAuth.instance.signOut(), icon: const Icon(Icons.logout)),
    ]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      Text('Platform overview', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      const Text('Super administrator • Read-only foundation'),
      const SizedBox(height: 16),
      const _Records(title: 'Registered schools', collection: 'schools', icon: Icons.school_outlined),
      const _Records(title: 'School applications', collection: 'school_applications', icon: Icons.assignment_outlined),
      const SizedBox(height: 16),
      const Text('Upcoming management modules'),
      for (final name in ['Registration and activation', 'Subscriptions', 'Payments and transactions', 'Modules and usage limits', 'Team and audit logs'])
        ListTile(leading: const Icon(Icons.lock_outline), title: Text(name), subtitle: const Text('Not implemented yet')),
    ]),
  );
}

class _Records extends StatefulWidget {
  const _Records({required this.title, required this.collection, required this.icon});
  final String title, collection;
  final IconData icon;
  @override
  State<_Records> createState() => _RecordsState();
}
class _RecordsState extends State<_Records> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> records =
      FirebaseFirestore.instance.collection(widget.collection).limit(50).snapshots(includeMetadataChanges: true);
  @override
  Widget build(BuildContext context) => Card(child: Padding(
    padding: const EdgeInsets.all(16),
    child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: records,
      builder: (context, snapshot) {
        final data = snapshot.data;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ListTile(contentPadding: EdgeInsets.zero, leading: Icon(widget.icon), title: Text(widget.title)),
          if (snapshot.hasError) const Text('Unable to load records.')
          else if (data == null || data.metadata.isFromCache || data.metadata.hasPendingWrites) const Text('Waiting for server verification…')
          else ...[
            Text(data.docs.length == 50 ? 'Showing first 50 records' : '${data.docs.length} records'),
            for (final doc in data.docs) ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text((doc.data()['name'] ?? doc.id).toString()),
              subtitle: Text((doc.data()['status'] ?? 'Unknown status').toString())),
          ],
        ]);
      },
    ),
  ));
}
