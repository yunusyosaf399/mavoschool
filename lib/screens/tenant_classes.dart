import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../services/tenant_database.dart';

class TenantClasses extends StatefulWidget {
  const TenantClasses({super.key, required this.schoolId});
  final String schoolId;
  @override
  State<TenantClasses> createState() => _TenantClassesState();
}
class _TenantClassesState extends State<TenantClasses> {
  late final db = TenantDatabase(widget.schoolId);
  late final records = db.classes.orderBy('name').limit(100).snapshots(includeMetadataChanges: true);
  bool busy = false;
  Future<void> add() async {
    String name = '';
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Add class'),
      content: TextField(maxLength: 100, decoration: const InputDecoration(labelText: 'Class name'), onChanged: (v) => name = v.trim()),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('Save')),
      ],
    ));
    if (accepted != true || !mounted || name.isEmpty || busy) return;
    setState(() => busy = true);
    try {
      final ref = db.classes.doc();
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final school = await tx.get(db.school);
        if (school.data()?['status'] != 'active') throw StateError('School inactive');
        tx.set(ref, {'name':name,'createdAt':FieldValue.serverTimestamp()});
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Class saved')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Unable to save class. Verify access and connection.')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Classes')),
    body: StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
      stream: records,
      builder: (context,snap) {
        final data = snap.data;
        if (snap.hasError) return const Center(child: Text('Class access unavailable'));
        if (data == null || data.metadata.isFromCache || data.metadata.hasPendingWrites) return const Center(child: Text('Waiting for server verification'));
        return Column(children: [
          if (busy) const LinearProgressIndicator(),
          ListTile(title: Text(data.docs.length == 100 ? 'First 100 classes' : '${data.docs.length} classes'), trailing: FilledButton(onPressed: busy ? null : add, child: const Text('Add class'))),
          Expanded(child: ListView(children: [
            for (final doc in data.docs) ListTile(title: Text(doc.data()['name'].toString())),
          ])),
        ]);
      },
    ),
  );
}
