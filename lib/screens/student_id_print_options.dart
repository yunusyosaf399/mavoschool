import 'package:flutter/material.dart';
import '../data/student_documents_repository.dart';
import '../data/student_id_cards.dart';

typedef StudentIdSelection=({List<StudentDocumentFolder> students,StudentIdOptions options});
class StudentIdPrintOptions extends StatefulWidget {
  const StudentIdPrintOptions({super.key,required this.students});
  final List<StudentDocumentFolder> students;
  @override State<StudentIdPrintOptions> createState()=>_StudentIdPrintOptionsState();
}
class _StudentIdPrintOptionsState extends State<StudentIdPrintOptions>{
  final issued=DateTime.now();
  late DateTime expiry=DateTime(issued.year+1,issued.month,issued.day);
  late StudentIdLayout layout=widget.students.length==1?StudentIdLayout.individual:StudentIdLayout.a4Duplex;
  StudentIdFlip flip=StudentIdFlip.longEdge;
  late final selected=<String>{if(widget.students.length<=60)for(final s in widget.students)s.id};
  final principal=TextEditingController(),hours=TextEditingController();
  String search='';
  @override void dispose(){principal.dispose();hours.dispose();super.dispose();}
  String date(DateTime value)=>value.toIso8601String().substring(0,10);
  @override Widget build(BuildContext context){
    final rows=widget.students.where((s)=>s.matches(search)).toList();
    return AlertDialog(scrollable:true,title:const Text('Student ID cards'),content:SizedBox(width:490,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      DropdownButtonFormField<StudentIdLayout>(initialValue:layout,isExpanded:true,decoration:const InputDecoration(labelText:'Print layout'),
        items:const [DropdownMenuItem(value:StudentIdLayout.individual,child:Text('Individual card · 54 × 85.6 mm')),DropdownMenuItem(value:StudentIdLayout.a4Duplex,child:Text('A4 · 6 cards per sheet'))],
        onChanged:(v){if(v!=null)setState(()=>layout=v);}),
      const SizedBox(height:8),
      DropdownButtonFormField<StudentIdFlip>(initialValue:flip,isExpanded:true,decoration:const InputDecoration(labelText:'Duplex flip'),
        items:const [DropdownMenuItem(value:StudentIdFlip.longEdge,child:Text('Long edge (recommended)')),DropdownMenuItem(value:StudentIdFlip.shortEdge,child:Text('Short edge'))],onChanged:(v){if(v!=null)setState(()=>flip=v);}),
      const SizedBox(height:8),OutlinedButton.icon(icon:const Icon(Icons.calendar_month),label:Text('Valid until: ${date(expiry)}'),onPressed:()async{
        final v=await showDatePicker(context:context,initialDate:expiry,firstDate:DateTime(issued.year,issued.month,issued.day),lastDate:DateTime(issued.year+10,12,31));
        if(v!=null&&mounted)setState(()=>expiry=v);
      }),
      const SizedBox(height:8),TextField(controller:principal,maxLength:80,decoration:const InputDecoration(labelText:'Principal name (optional)',helperText:'Printed script name; sign the card by hand.')),
      TextField(controller:hours,maxLength:40,decoration:const InputDecoration(labelText:'School hours (optional)',hintText:'e.g. 8:00 AM – 2:00 PM')),
      if(widget.students.length>1)...[
        Text('${selected.length} selected · maximum 60 per job'),
        if(widget.students.length>60)const Text('Select up to 60 students from the filtered list at a time.'),
        TextField(decoration:const InputDecoration(hintText:'Find student',prefixIcon:Icon(Icons.search)),onChanged:(v)=>setState(()=>search=v)),
        Row(children:[
          TextButton(onPressed:()=>setState((){for(final s in rows){if(selected.length>=60)break;selected.add(s.id);}}),child:const Text('Select visible')),
          TextButton(onPressed:()=>setState(selected.clear),child:const Text('Clear')),
        ]),
        SizedBox(height:190,child:ListView.builder(itemCount:rows.length,itemBuilder:(context,i){
          final s=rows[i],checked=selected.contains(s.id);
          return CheckboxListTile(dense:true,controlAffinity:ListTileControlAffinity.leading,title:Text(s.name),subtitle:Text(s.registrationNo+' · '+s.classLabel),value:checked,onChanged:!checked&&selected.length>=60?null:(v)=>setState((){if(v==true){selected.add(s.id);}else{selected.remove(s.id);}}));
        })),
      ],
      const SizedBox(height:8),
      Text(layout==StudentIdLayout.a4Duplex?'Front sheet, then matching back sheet. Print A4 portrait at 100%, with the selected duplex flip. Blank slots stay blank.':'Two card-sized pages per student. Save PDF for a card printer; ordinary printers use A4.'),
      const Text('QR contains only the admission reference. It is not proof of identity.'),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(key:const Key('student_id_generate'),onPressed:selected.isEmpty?null:()=>Navigator.pop(context,(students:widget.students.where((s)=>selected.contains(s.id)).toList(),options:StudentIdOptions(issued:issued,validUntil:expiry,layout:layout,flip:flip,principalName:principal.text.trim(),schoolHours:hours.text.trim()))),child:const Text('Generate PDF'))]);
  }
}
