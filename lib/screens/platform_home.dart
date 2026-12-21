import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'platform_school_management.dart';
import 'tenant_school_home.dart';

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
      if (data == null) return _LinkedSchoolGate(user: widget.user);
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
      const Text('Super administrator • School management'),
      const SizedBox(height: 16),
      const _Records(title: 'Registered schools', collection: 'schools', icon: Icons.school_outlined),
      const _Records(title: 'School applications', collection: 'school_applications', icon: Icons.assignment_outlined),
      const SizedBox(height: 16),
      ListTile(leading: const Icon(Icons.manage_accounts), title: const Text('Registration and activation'), subtitle: const Text('Register, review and manage schools'), onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlatformSchoolManagement()))),
      const Text('Upcoming management modules'),
      for (final name in ['Subscriptions', 'Payments and transactions', 'Modules and usage limits', 'Team and audit logs'])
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

class _ApplicationPage extends StatefulWidget {
  const _ApplicationPage({required this.user});
  final User user;
  @override
  State<_ApplicationPage> createState() => _ApplicationPageState();
}
class _ApplicationPageState extends State<_ApplicationPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(), contact = TextEditingController(), address = TextEditingController();
  bool busy = false;
  String message = '';
  late final ref = FirebaseFirestore.instance.collection('school_applications').doc(widget.user.uid);
  late final stream = ref.snapshots(includeMetadataChanges: true);
  @override
  void dispose() { name.dispose(); contact.dispose(); address.dispose(); super.dispose(); }
  Future<void> act(Future<void> Function() action) async {
    if (busy) return;
    setState(() { busy = true; message = ''; });
    try { await action(); } catch (_) {
      if (mounted) setState(() => message = 'Operation could not be confirmed. Check your connection and retry.');
    } finally { if (mounted) setState(() => busy = false); }
  }
  Widget field(TextEditingController c, String label, int max) => TextFormField(
    controller: c, maxLength: max, enabled: !busy,
    decoration: InputDecoration(labelText: label),
    validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null);
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('School registration'), actions: [
      IconButton(onPressed: busy ? null : () => FirebaseAuth.instance.signOut(), icon: const Icon(Icons.logout))
    ]),
    body: StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        final doc = snap.data;
        if (snap.hasError) return const Center(child: Text('Registration access unavailable.'));
        if (doc == null || doc.metadata.isFromCache || doc.metadata.hasPendingWrites) {
          return const Center(child: Text('Waiting for server confirmation…'));
        }
        final data = doc.data();
        if (data != null && data['status'] == 'approved') return TenantSchoolHome(user: widget.user);
        return ListView(padding: const EdgeInsets.all(24), children: [
          if (data != null) ...[
            Text((data['name'] ?? '').toString()),
            Text('Application status: ${data['status']}'),
            const Text('Operational school access is not available yet.'),
          ] else ...[
            const Text('Verify your email before submitting a school application.'),
            TextButton(onPressed: busy ? null : () => act(() async {
              await widget.user.sendEmailVerification();
              if (mounted) setState(() => message = 'Verification email sent.');
            }), child: const Text('Send verification email')),
            Form(key: form, child: Column(children: [
              field(name, 'Official school name', 200),
              field(contact, 'Owner name and contact', 200),
              field(address, 'School address', 1000),
            ])),
            FilledButton(onPressed: busy ? null : () {
              if (!form.currentState!.validate()) return;
              act(() async {
                await widget.user.reload();
                final user = FirebaseAuth.instance.currentUser;
                if (user == null || user.uid != widget.user.uid || !user.emailVerified) {
                  if (mounted) setState(() => message = 'Verify your email first.');
                  return;
                }
                await user.getIdToken(true);
                await ref.set({'name':name.text.trim(),'contact':contact.text.trim(),
                  'address':address.text.trim(),'status':'pending_review',
                  'createdAt':FieldValue.serverTimestamp()});
              });
            }, child: const Text('Submit application')),
          ],
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty) Text(message),
        ]);
      },
    ),
  );
}

class _LinkedSchoolGate extends StatefulWidget {
  const _LinkedSchoolGate({required this.user});
  final User user;
  @override
  State<_LinkedSchoolGate> createState() => _LinkedSchoolGateState();
}
class _LinkedSchoolGateState extends State<_LinkedSchoolGate> {
  late final stream = FirebaseFirestore.instance.collection('school_links').doc(widget.user.uid).snapshots(includeMetadataChanges: true);
  @override
  Widget build(BuildContext context) => StreamBuilder<DocumentSnapshot<Map<String,dynamic>>>(
    stream: stream,
    builder: (context, snap) {
      final doc = snap.data;
      if (snap.hasError || doc == null || doc.metadata.isFromCache || doc.metadata.hasPendingWrites) {
        return Scaffold(body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Waiting for school account verification'),
          TextButton(onPressed: () => FirebaseAuth.instance.signOut(), child: const Text('Sign out')),
        ])));
      }
      final id = doc.data()?['schoolId'];
      if (id is String && id.isNotEmpty) return TenantSchoolHome(user: widget.user, schoolId: id);
      return _ApplicationPage(user: widget.user);
    },
  );
}
