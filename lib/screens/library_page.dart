import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';
import '../data/school_admin_client.dart';
import '../data/school_errors.dart';

typedef _Row=Map<String,dynamic>;
List<_Row> _rows(dynamic v)=>v is List?v.whereType<Map>().map((r)=>Map<String,dynamic>.from(r)).toList():[];
String _s(dynamic v)=>v?.toString()??'';
String _date(DateTime d)=>d.toIso8601String().substring(0,10);
const _states={'all':'All copies','available':'Available','borrowed':'Borrowed','overdue':'Overdue','lost':'Lost','damaged':'Damaged','retired':'Retired'};

class LibraryPage extends StatefulWidget{
 const LibraryPage({super.key,required this.role});
 final String role;
 @override State<LibraryPage> createState()=>_LibraryPageState();
}
class _LibraryPageState extends State<LibraryPage>{
 final _client=SchoolAdminClient();
 final _uid=FirebaseAuth.instance.currentUser?.uid;
 List<_Row> _books=[];
 String _today='',_search='',_filter='all',_error='';
 bool _busy=false,_loaded=false;
 _Row? _retry;
 bool get _same=>mounted&&_uid!=null&&FirebaseAuth.instance.currentUser?.uid==_uid;
 bool get _owner=>widget.role=='owner';
 @override void initState(){super.initState();if(['owner','principal'].contains(widget.role))_run(_load);}
 Future<void> _load()async{
  final r=await _client.request('libraryList');
  if(_same)setState((){_books=_rows(r['rows']);_today=_s(r['today']);_loaded=true;});
 }
 Future<void> _run(Future<void> Function() f)async{
  if(_busy||!_same)return;
  setState((){_busy=true;_error='';});
  try{await f();}catch(e){if(_same)setState(()=>_error=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>_busy=false);}
 }
 Future<void> _send(String action,_Row fields)async{
  if(_busy||!_same||_retry!=null)return;
  _retry={'action':action,'operationId':const Uuid().v4(),...fields};
  await _retryAction();
 }
 Future<void> _retryAction()=>_run(()async{
  final args=_retry;
  if(args==null)return;
  await _client.request(_s(args['action']),args);
  if(_same)setState(()=>_retry=null);
  await _load();
 });
 bool _overdue(_Row b)=>b['status']=='borrowed'&&_s(b['dueDate']).isNotEmpty&&_s(b['dueDate']).compareTo(_today)<0;
 bool _match(_Row b)=>(_filter=='all'||(_filter=='overdue'?_overdue(b):b['status']==_filter))&&['id','title','author','isbn','category','shelf','studentName','studentId'].map((k)=>_s(b[k])).join(' ').toLowerCase().contains(_search);
 Future<void> _register()async{
  final r=await showDialog<_Row>(context:context,builder:(_)=>const _LibraryInput(title:'Register a physical book',fields:{'title':'Book title','author':'Author','isbn':'ISBN (optional)','category':'Category','shelf':'Shelf / location'},requiredKeys:{'title'}));
  if(r!=null&&_same)await _send('libraryRegister',r);
 }
 Future<void> _borrow(_Row b)async{
  final r=await showDialog<_Row>(context:context,builder:(_)=>_BorrowDialog(client:_client,today:_today,title:_s(b['title'])));
  if(r!=null&&_same)await _send('libraryBorrow',{'bookId':b['id'],...r});
 }
 Future<void> _noteAction(_Row b,String action,String title,{String? condition})async{
  final r=await showDialog<_Row>(context:context,builder:(_)=>_LibraryInput(title:title,fields:const {'note':'Reason / supporting evidence'},requiredKeys:const {'note'}));
  if(r!=null&&_same)await _send(action,{'bookId':b['id'],'loanId':b['currentLoanId'],if(condition!=null)'condition':condition,...r});
 }
 Future<void> _returnBook(_Row b)async{
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Confirm physical return'),content:Text('Confirm that ${b['title']} (${b['id']}) has been returned in usable condition.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Record return'))]));
  if(ok==true&&_same)await _send('libraryReturn',{'bookId':b['id'],'loanId':b['currentLoanId']});
 }
 Future<void> _history({_Row? book,String? studentId})async{
  final args=book!=null?{'bookId':book['id']}:{'studentId':studentId};
  await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>_LibraryHistory(client:_client,args:args,title:book==null?'Student loan history':_s(book['title']))));
 }
 Future<void> _studentHistory()async{
  final r=await showDialog<_Row>(context:context,builder:(_)=>const _LibraryInput(title:'Find borrower history',fields:{'studentId':'Exact admission / student ID'},requiredKeys:{'studentId'}));
  if(r!=null&&_same)await _history(studentId:_s(r['studentId']));
 }
 @override Widget build(BuildContext context){
  if(!_same||!['owner','principal'].contains(widget.role))return const Scaffold(body:Center(child:Text('Library access denied.')));
  final rows=_books.where(_match).toList(),locked=_busy||_retry!=null;
  return Scaffold(appBar:AppBar(title:const Text('Library management'),actions:[IconButton(tooltip:'Student loan history',onPressed:locked?null:_studentHistory,icon:const Icon(Icons.history)),IconButton(tooltip:'Refresh library',onPressed:_busy?null:()=>_run(_load),icon:const Icon(Icons.refresh))]),
   body:Column(children:[
    Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
     if(_busy)const LinearProgressIndicator(),
     if(_error.isNotEmpty)Text(_error,style:TextStyle(color:Theme.of(context).colorScheme.error)),
     if(_retry!=null)Wrap(spacing:8,children:[const Text('Operation not confirmed. Retry with the same reference, or refresh and review before discarding.'),TextButton(onPressed:_busy?null:_retryAction,child:const Text('Retry operation')),TextButton(onPressed:_busy?null:()=>_run(()async{await _load();if(_same)setState(()=>_retry=null);}),child:const Text('Reload and discard retry'))]),
     SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[for(final e in _states.entries)Padding(padding:const EdgeInsets.only(right:6),child:ChoiceChip(label:Text('${e.value} · ${e.key=='all'?_books.length:e.key=='overdue'?_books.where(_overdue).length:_books.where((b)=>b['status']==e.key).length}'),selected:_filter==e.key,onSelected:(_)=>setState(()=>_filter=e.key)))])),
     const SizedBox(height:8),
     Row(children:[Expanded(child:TextField(decoration:const InputDecoration(isDense:true,prefixIcon:Icon(Icons.search),hintText:'Search book, accession, ISBN or borrower'),onChanged:(v)=>setState(()=>_search=v.trim().toLowerCase()))),const SizedBox(width:8),FilledButton.icon(onPressed:locked||!_loaded?null:_register,icon:const Icon(Icons.add),label:const Text('Register'))]),
     if(_loaded)Text('${rows.length} of ${_books.length} copies · Pakistan date $_today'),
    ])),
    const Divider(height:1),
    Expanded(child:!_loaded?Center(child:Text(_busy?'Loading library…':'Library not loaded. Refresh to retry.')):rows.isEmpty?const Center(child:Text('No matching books.')):ListView.builder(itemCount:rows.length,itemBuilder:(context,i){
     final b=rows[i],status=_s(b['status']),open=_s(b['currentLoanId']).isNotEmpty;
     return Card(child:ExpansionTile(key:ValueKey(b['id']),leading:const Icon(Icons.menu_book_outlined),title:Text(_s(b['title'])),subtitle:Text("${b['id']} · ${_states[status]??status}${_overdue(b)?' · OVERDUE':''}\n${_s(b['author'])} ${_s(b['shelf'])}"),children:[Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text("ISBN: ${b['isbn']} · Category: ${b['category']}"),
      if(open)Text("Borrower: ${b['studentName']} (${b['studentId']}) · Due ${b['dueDate']}"),
      Wrap(spacing:8,children:[
       TextButton(onPressed:locked?null:()=>_history(book:b),child:const Text('Loan history')),
       if(status=='available'&&!open)FilledButton(onPressed:locked?null:()=>_borrow(b),child:const Text('Borrow')),
       if(status=='borrowed'&&open)...[
        FilledButton(onPressed:locked?null:()=>_returnBook(b),child:const Text('Return')),
        OutlinedButton(onPressed:locked?null:()=>_noteAction(b,'libraryIncident','Report lost book',condition:'lost'),child:const Text('Lost')),
        OutlinedButton(onPressed:locked?null:()=>_noteAction(b,'libraryIncident','Report damaged book',condition:'damaged'),child:const Text('Damaged')),
       ],
       if(_owner&&open&&['lost','damaged'].contains(status))FilledButton(onPressed:locked?null:()=>_noteAction(b,'libraryResolve','Resolve incident (no automatic fee)'),child:const Text('Resolve')),
       if(_owner&&!open&&['lost','damaged'].contains(status))OutlinedButton(onPressed:locked?null:()=>_noteAction(b,'libraryRecover','Confirm recovered or repaired copy',condition:'available'),child:const Text('Restore available')),
       if(_owner&&!open&&['available','lost','damaged'].contains(status))TextButton(onPressed:locked?null:()=>_noteAction(b,'libraryRecover','Retire copy permanently',condition:'retired'),child:const Text('Retire')),
      ])
     ]))]));
    })),
   ]));
 }
}
class _LibraryInput extends StatefulWidget{
 const _LibraryInput({required this.title,required this.fields,required this.requiredKeys});
 final String title;final Map<String,String> fields;final Set<String> requiredKeys;
 @override State<_LibraryInput> createState()=>_LibraryInputState();
}
class _LibraryInputState extends State<_LibraryInput>{
 final _form=GlobalKey<FormState>();
 late final _controllers={for(final k in widget.fields.keys)k:TextEditingController()};
 @override void dispose(){for(final c in _controllers.values)c.dispose();super.dispose();}
 @override Widget build(BuildContext context)=>AlertDialog(scrollable:true,title:Text(widget.title),content:SizedBox(width:460,child:Form(key:_form,child:Column(mainAxisSize:MainAxisSize.min,children:[for(final e in widget.fields.entries)Padding(padding:const EdgeInsets.only(bottom:8),child:TextFormField(controller:_controllers[e.key],decoration:InputDecoration(labelText:e.value),validator:(v)=>widget.requiredKeys.contains(e.key)&&(v??'').trim().isEmpty?'Required':null))]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:(){if(_form.currentState!.validate())Navigator.pop(context,{for(final e in _controllers.entries)e.key:e.value.text.trim()});},child:const Text('Confirm'))]);
}
class _BorrowDialog extends StatefulWidget{
 const _BorrowDialog({required this.client,required this.today,required this.title});
 final SchoolAdminClient client;final String today,title;
 @override State<_BorrowDialog> createState()=>_BorrowDialogState();
}
class _BorrowDialogState extends State<_BorrowDialog>{
 final _id=TextEditingController();_Row? _student;bool _busy=false;String _error='';
 late DateTime _due=DateTime.parse(widget.today).add(const Duration(days:14));
 @override void dispose(){_id.dispose();super.dispose();}
 Future<void> _lookup()async{
  setState((){_busy=true;_student=null;_error='';});
  try{final r=await widget.client.request('libraryStudent',{'studentId':_id.text.trim()});if(mounted)setState(()=>_student=r);}
  catch(e){if(mounted)setState(()=>_error=schoolErrorMessage(e));}
  finally{if(mounted)setState(()=>_busy=false);}
 }
 @override Widget build(BuildContext context)=>AlertDialog(scrollable:true,title:Text('Borrow ${widget.title}'),content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
  TextField(controller:_id,enabled:!_busy,decoration:const InputDecoration(labelText:'Exact admission / student ID'),onChanged:(_)=>setState(()=>_student=null)),
  OutlinedButton(onPressed:_busy?null:_lookup,child:const Text('Find student')),
  if(_error.isNotEmpty)Text(_error),
  if(_student!=null)Text("${_student!['name']} · ${_student!['admissionNo']}\nOutstanding loans: ${_student!['outstandingCount']}${_student!['exitPending']==true?' · Exit pending':''}"),
  TextButton.icon(icon:const Icon(Icons.calendar_today),label:Text('Due date: ${_date(_due)}'),onPressed:_busy?null:()async{final start=DateTime.parse(widget.today);final d=await showDatePicker(context:context,initialDate:_due,firstDate:start,lastDate:start.add(const Duration(days:90)));if(d!=null&&mounted)setState(()=>_due=d);}),
 ])),actions:[TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('Cancel')),FilledButton(onPressed:_busy||_student==null||_student!['exitPending']==true?null:()=>Navigator.pop(context,{'studentId':_student!['studentId'],'dueDate':_date(_due)}),child:const Text('Issue book'))]);
}
class _LibraryHistory extends StatefulWidget{
 const _LibraryHistory({required this.client,required this.args,required this.title});
 final SchoolAdminClient client;final _Row args;final String title;
 @override State<_LibraryHistory> createState()=>_LibraryHistoryState();
}
class _LibraryHistoryState extends State<_LibraryHistory>{
 late final _future=widget.client.request('libraryHistory',widget.args);
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.title)),body:FutureBuilder(future:_future,builder:(context,s){
  if(s.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
  if(s.hasError)return Center(child:Text(schoolErrorMessage(s.error!)));
  final rows=_rows(s.data?['rows']);
  return rows.isEmpty?const Center(child:Text('No loan history.')):ListView.builder(itemCount:rows.length,itemBuilder:(context,i){final r=rows[i];return ListTile(title:Text("${r['title']} · ${r['bookId']}"),subtitle:Text("${r['studentName']} (${r['studentId']}) · ${r['status']}\nBorrowed ${r['borrowedDate']} · Due ${r['dueDate']}${_s(r['closedDate']).isEmpty?'':' · Closed ${r['closedDate']}'}\n${r['incidentNote']} ${r['resolutionNote']}"));});
 }));
}
