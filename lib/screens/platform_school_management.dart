import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class PlatformSchoolManagement extends StatefulWidget {
  const PlatformSchoolManagement({super.key});
  @override
  State<PlatformSchoolManagement> createState() => _PlatformSchoolManagementState();
}

class _PlatformSchoolManagementState extends State<PlatformSchoolManagement> {
  final db = FirebaseFirestore.instance;
  late final schools = db.collection('schools').limit(100).snapshots(includeMetadataChanges: true);
  late final applications = db.collection('school_applications').limit(100).snapshots(includeMetadataChanges: true);
  bool busy = false;
  String search = '';
  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved to server')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Operation failed: $e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> register() async {
    final fields = <String,String>{
      'name':'Official school name', 'contact':'Owner / principal name', 'address':'Full address',
      'email':'School email', 'phone':'Phone / WhatsApp', 'registrationNumber':'Registration number',
      'schoolType':'School type', 'board':'Education board', 'country':'Country',
      'province':'Province / state', 'district':'District', 'city':'City', 'website':'Website',
    };
    final values = <String,String>{};
    final key = GlobalKey<FormState>();
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Register school'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Form(key: key, child: Column(
        mainAxisSize: MainAxisSize.min, children: [
          for (final entry in fields.entries) TextFormField(
            decoration: InputDecoration(labelText: entry.value),
            maxLength: entry.key == 'address' ? 1000 : 200,
            onSaved: (v) => values[entry.key] = (v ?? '').trim(),
            validator: (v) => ['name','contact','address'].contains(entry.key) && (v ?? '').trim().isEmpty ? 'Required' : null,
          ),
        ],
      )))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Cancel')),
        FilledButton(onPressed: () { if (key.currentState!.validate()) { key.currentState!.save(); Navigator.pop(ctx,true); } }, child: const Text('Register')),
      ],
    ));
    if (accepted != true || !mounted) return;
    await run(() => db.collection('schools').doc().set({...values,'status':'awaiting_payment','createdAt':FieldValue.serverTimestamp(),'updatedAt':FieldValue.serverTimestamp()}));
  }

  Future<void> review(DocumentSnapshot<Map<String,dynamic>> doc, bool approve) async {
    await run(() => db.runTransaction((tx) async {
      final current = await tx.get(doc.reference);
      final data = current.data();
      if (data == null || data['status'] != 'pending_review') throw StateError('Application already reviewed');
      final school = db.collection('schools').doc(doc.id);
      if (approve) {
        final existing = await tx.get(school);
        final link = db.collection('school_links').doc(doc.id);
        final existingLink = await tx.get(link);
        if (existing.exists || existingLink.exists) throw StateError('School or account already registered');
        tx.set(school, {'name':data['name'],'contact':data['contact'],'address':data['address'],
          'applicantUid':doc.id,'status':'awaiting_payment','createdAt':FieldValue.serverTimestamp(),'updatedAt':FieldValue.serverTimestamp()});
        tx.set(link, {'schoolId':school.id,'createdAt':FieldValue.serverTimestamp()});
        tx.set(school.collection('members').doc(doc.id), {'role':'owner','active':true,'createdAt':FieldValue.serverTimestamp()});
      }
      tx.update(doc.reference, {'status':approve ? 'approved' : 'rejected','reviewedAt':FieldValue.serverTimestamp()});
    }));
  }

  Future<void> linkOwner(DocumentSnapshot<Map<String,dynamic>> doc) async {
    String uid = '';
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Link verified owner account'),
      content: TextField(decoration: const InputDecoration(labelText: 'Firebase Authentication UID', helperText: 'Verify the account identity in Firebase first'), onChanged: (v) => uid = v.trim()),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('Link'))],
    ));
    if (ok != true || !mounted || uid.isEmpty || uid.contains('/')) return;
    await run(() => db.runTransaction((tx) async {
      final link = db.collection('school_links').doc(uid);
      final member = doc.reference.collection('members').doc(uid);
      final existing = await tx.get(link);
      final existingMember = await tx.get(member);
      if (existing.exists || existingMember.exists) throw StateError('Account already linked');
      tx.set(link, {'schoolId':doc.id,'createdAt':FieldValue.serverTimestamp()});
      tx.set(member, {'role':'owner','active':true,'createdAt':FieldValue.serverTimestamp()});
    }));
  }

  Future<void> changeStatus(DocumentSnapshot<Map<String,dynamic>> doc, String status) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('Change status to $status?'),
      content: Text(status == 'active' ? 'Confirm that payment or an authorized waiver has been verified manually. This does not yet grant operational school access.' : 'Update the school lifecycle status.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx,false),child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx,true),child: const Text('Confirm'))],
    ));
    if (ok != true || !mounted) return;
    await run(() => db.runTransaction((tx) async {
      final current = await tx.get(doc.reference);
      if (current.data()?['status'] != doc.data()?['status']) throw StateError('Status changed; refresh and retry');
      tx.update(doc.reference, {'status':status,'updatedAt':FieldValue.serverTimestamp()});
    }));
  }

  Widget records(Stream<QuerySnapshot<Map<String,dynamic>>> stream, bool isApplication) =>
    StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(stream: stream,builder: (context,snap) {
      if (snap.hasError) return const Center(child: Text('Unable to load records'));
      final data = snap.data;
      if (data == null || data.metadata.isFromCache || data.metadata.hasPendingWrites) return const Center(child: Text('Waiting for server verification'));
      final docs = data.docs.where((d) => d.data().values.any((v) => v.toString().toLowerCase().contains(search))).toList();
      return ListView(children: [
        if (data.docs.length == 100) const ListTile(title: Text('Showing first 100 records')),
        if (docs.isEmpty) const ListTile(title: Text('No matching records')),
        for (final doc in docs) Card(child: ListTile(
          title: Text((doc.data()['name'] ?? doc.id).toString()),
          subtitle: Text("${doc.data()['status']} • ${doc.data()['contact'] ?? ''}\n${doc.data()['address'] ?? ''}"),
          trailing: isApplication ? (doc.data()['status'] == 'pending_review' ? PopupMenuButton<bool>(
            enabled: !busy,onSelected: (v) => review(doc,v),itemBuilder: (_) => const [
              PopupMenuItem(value:true,child: Text('Approve registration')),
              PopupMenuItem(value:false,child: Text('Reject application')),
            ]) : null) : PopupMenuButton<String>(
              enabled: !busy,onSelected: (v) => v == 'link_owner' ? linkOwner(doc) : changeStatus(doc,v),
              itemBuilder: (_) => [const PopupMenuItem(value:'link_owner',child: Text('Link owner account')), for (final status in ['awaiting_payment','active','suspended','blocked','archived'])
                if (status != doc.data()['status']) PopupMenuItem(value:status,child: Text(status))],
            ),
        )),
      ]);
    });

  @override
  Widget build(BuildContext context) => DefaultTabController(length:2,child: Scaffold(
    appBar: AppBar(title: const Text('School management'),bottom: const TabBar(tabs:[Tab(text:'Schools'),Tab(text:'Applications')])),
    floatingActionButton: FloatingActionButton.extended(onPressed: busy ? null : register,icon: const Icon(Icons.add),label: const Text('Register school')),
    body: Column(children: [
      if (busy) const LinearProgressIndicator(),
      Padding(padding: const EdgeInsets.all(12),child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search),labelText:'Search schools or applications'),onChanged:(v)=>setState(()=>search=v.trim().toLowerCase()))),
      Expanded(child: TabBarView(children:[records(schools,false),records(applications,true)])),
    ]),
  ));
}
