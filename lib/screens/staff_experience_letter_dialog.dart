import 'package:flutter/material.dart';
import '../data/staff_experience_letter.dart';
import '../data/staff_repository.dart';

class StaffExperienceLetterDialog extends StatefulWidget {
  const StaffExperienceLetterDialog({super.key,required this.staff});
  final StaffMember staff;
  @override State<StaffExperienceLetterDialog> createState()=>_StaffExperienceLetterDialogState();
}
class _StaffExperienceLetterDialogState extends State<StaffExperienceLetterDialog>{
  final _today=experienceSchoolToday();
  late final _designation=TextEditingController(text:widget.staff.designation);
  final _reference=TextEditingController(),_paragraph=TextEditingController();
  DateTime? _from,_to;
  ExperiencePerformance _performance=ExperiencePerformance.factual;
  bool _verified=false;
  String? _error;
  @override void initState(){
    super.initState();
    final d=DateTime.tryParse(widget.staff.joinDate);
    if(d!=null&&d.year>=1950&&!d.isAfter(_today))_from=DateTime(d.year,d.month,d.day);
  }
  @override void dispose(){_designation.dispose();_reference.dispose();_paragraph.dispose();super.dispose();}
  void _changed()=>setState((){_verified=false;_error=null;});
  Future<void> _date(bool start)async{
    final selected=await showDatePicker(context:context,initialDate:(start?_from:_to)??_today,firstDate:DateTime(1950),lastDate:_today);
    if(selected==null||!mounted)return;
    setState((){if(start){_from=selected;}else{_to=selected;}_verified=false;_error=null;});
  }
  void _choose(ExperiencePerformance mode){
    setState((){
      _performance=mode;_paragraph.text=mode.paragraph;_verified=false;_error=null;
    });
  }
  void _generate(){
    try{
      if(_from==null||_to==null)throw ArgumentError('Select the verified start and end dates.');
      final l=StaffExperienceLetter(name:widget.staff.fullName,designation:_designation.text,from:_from!,to:_to!,issued:_today,
        performance:_performance,paragraph:_paragraph.text,reference:_reference.text,confirmed:_verified);
      Navigator.pop(context,l);
    }catch(e){setState(()=>_error=e is ArgumentError?e.message.toString():'Review the certificate details.');}
  }
  @override Widget build(BuildContext context){
    final theme=Theme.of(context);
    return AlertDialog(title:const Text('Prepare experience certificate'),
      content:SingleChildScrollView(child:SizedBox(width:560,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
        Text(widget.staff.fullName,style:theme.textTheme.titleMedium),
        Text(widget.staff.staffNo+' · '+(widget.staff.active?'Active staff':'Former / inactive staff'),style:theme.textTheme.bodySmall),
        const SizedBox(height:12),
        TextField(controller:_designation,maxLength:150,onChanged:(_)=>_changed(),decoration:const InputDecoration(labelText:'Verified designation',isDense:true)),
        Row(children:[
          Expanded(child:OutlinedButton(onPressed:()=>_date(true),child:Text(_from==null?'Service start':experienceDate(_from!)))),
          const SizedBox(width:8),
          Expanded(child:OutlinedButton(onPressed:()=>_date(false),child:Text(_to==null?'Service end / through':experienceDate(_to!)))),
        ]),
        const Text('Joining date is a suggestion only. Confirm the actual period of service; for current staff choose the verified through-date.'),
        const SizedBox(height:10),
        TextField(controller:_reference,maxLength:80,onChanged:(_)=>_changed(),decoration:const InputDecoration(labelText:'Letter reference (optional)',isDense:true)),
        DropdownButtonFormField<ExperiencePerformance>(initialValue:_performance,isExpanded:true,decoration:const InputDecoration(labelText:'Performance / wording'),
          items:[for(final v in ExperiencePerformance.values)DropdownMenuItem(value:v,child:Text(v.label))],
          onChanged:(v){if(v!=null)_choose(v);}),
        const SizedBox(height:10),
        if(_performance!=ExperiencePerformance.factual)TextField(controller:_paragraph,maxLength:1600,minLines:4,maxLines:8,onChanged:(_)=>_changed(),
          decoration:const InputDecoration(labelText:'Editable performance paragraph',alignLabelWithHint:true,hintText:'Write a verified description of the employee’s work.')),
        const SizedBox(height:8),
        Text('The letter starts with “This is to certify that…” and includes the verified service dates, your paragraph (if any), and a formal closing.',style:theme.textTheme.bodySmall),
        CheckboxListTile(contentPadding:EdgeInsets.zero,value:_verified,onChanged:(v)=>setState(()=>_verified=v??false),
          title:const Text('I have verified the service dates and all statements in this letter.')),
        if(_error!=null)Text(_error!,style:TextStyle(color:theme.colorScheme.error)),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
        FilledButton(onPressed:_verified?_generate:null,child:const Text('Preview certificate'))]);
  }
}
