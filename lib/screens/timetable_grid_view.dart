import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/academic_timetable_repository.dart';
import '../data/syllabus_repository.dart';
import '../data/timetable_matrix.dart';

/// The same matrix is used by the embedded and full-screen views.
class TimetableGridView extends StatefulWidget {
  const TimetableGridView({super.key,required this.periods,required this.schedule,required this.teacherNames,this.classNames=const {},this.onPeriod});
  final List<SyllabusData> periods;
  final TimetableSchedule schedule;
  final Map<String,String> teacherNames,classNames;
  final ValueChanged<SyllabusData>? onPeriod;
  @override State<TimetableGridView> createState()=>_TimetableGridViewState();
}

class _TimetableGridViewState extends State<TimetableGridView>{
  final _horizontal=ScrollController(),_vertical=ScrollController();
  int? _day;
  @override void dispose(){_horizontal.dispose();_vertical.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final days=TimetableMatrix.days(widget.periods,widget.schedule);
    if(days.isEmpty)return const Center(child:Text('No published periods.'));
    final day=days.contains(_day)?_day!:days.first;
    final grid=TimetableMatrix(widget.periods,widget.schedule,day:day,classNames:widget.classNames);
    final theme=Theme.of(context),color=theme.colorScheme;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Padding(padding:const EdgeInsets.fromLTRB(10,8,10,6),child:Row(children:[
        Expanded(child:Wrap(spacing:5,runSpacing:4,children:[
          for(final d in days)ChoiceChip(label:Text(TimetableMatrix.dayLabel(d),style:const TextStyle(fontSize:12)),selected:day==d,onSelected:(_)=>setState(()=>_day=d)),
        ])),
        const Tooltip(message:'Swipe or drag horizontally for more periods',child:Icon(Icons.swap_horiz,size:19)),
      ])),
      if(grid.slots.isEmpty)const Expanded(child:Center(child:Text('No teaching periods for this day.')))
      else Expanded(child:LayoutBuilder(builder:(context,constraints){
        final narrow=constraints.maxWidth<600;
        final scale=MediaQuery.textScalerOf(context).scale(1).clamp(1.0,1.8).toDouble();
        final classWidth=(narrow?110.0:150.0)*scale,slotWidth=(narrow?146.0:168.0)*scale,rowHeight=84.0*scale,headerHeight=54.0*scale;
        Widget heading(String title,String subtitle,double width)=>Container(width:width,height:headerHeight,padding:const EdgeInsets.all(8),alignment:Alignment.centerLeft,
          decoration:BoxDecoration(color:color.surfaceContainerHighest,border:Border(bottom:BorderSide(color:color.outlineVariant),right:BorderSide(color:color.outlineVariant))),
          child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(title,maxLines:1,overflow:TextOverflow.ellipsis,style:theme.textTheme.labelMedium?.copyWith(fontWeight:FontWeight.w700)),
            Text(subtitle,maxLines:1,overflow:TextOverflow.ellipsis,style:theme.textTheme.labelSmall?.copyWith(color:color.onSurfaceVariant)),
          ]));
        Widget cell(String id,TimetableInterval slot,int index){
          final entries=grid.cell(id,slot);
          final row=entries.firstOrNull;
          final subject=row==null?'':syllabusText(row['subject']);
          final staffId=row==null?'':syllabusText(row['staffId']);
          final teacher=widget.teacherNames[staffId]??staffId;
          final notFriday=row!=null&&day==0&&widget.schedule.days.contains(5)&&!widget.schedule.actualDays(row).contains(5);
          final card=Container(margin:const EdgeInsets.all(5),padding:const EdgeInsets.symmetric(horizontal:8,vertical:6),
            decoration:BoxDecoration(color:entries.isEmpty?color.surfaceContainerLowest:color.primaryContainer.withValues(alpha:.45),
              border:Border.all(color:entries.length>1?color.error:color.outlineVariant),borderRadius:BorderRadius.circular(9)),
            child:entries.isEmpty?Center(child:Text('—',style:theme.textTheme.bodySmall?.copyWith(color:color.onSurfaceVariant))):
              Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(subject,maxLines:1,overflow:TextOverflow.ellipsis,style:theme.textTheme.labelMedium?.copyWith(fontWeight:FontWeight.w700)),
                const SizedBox(height:3),
                Text(teacher,maxLines:1,overflow:TextOverflow.ellipsis,style:theme.textTheme.bodySmall?.copyWith(color:color.onSurfaceVariant)),
                if(entries.length>1)Text('+ '+(entries.length-1).toString()+' overlapping',maxLines:1,style:theme.textTheme.labelSmall?.copyWith(color:color.error))
                else if(notFriday)Text('Not on Friday',maxLines:1,style:theme.textTheme.labelSmall?.copyWith(color:color.onSurfaceVariant)),
              ]));
          return Container(width:slotWidth,height:rowHeight,decoration:BoxDecoration(
            color:index.isEven?color.surface:color.surfaceContainerLow,border:Border(bottom:BorderSide(color:color.outlineVariant),right:BorderSide(color:color.outlineVariant))),
            child:row==null?card:Tooltip(message:entries.map((p)=>syllabusText(p['subject'])+' · '+(widget.teacherNames[syllabusText(p['staffId'])]??syllabusText(p['staffId']))).join('\n'),
              child:InkWell(onTap:(){
                if(entries.length==1&&widget.onPeriod!=null){widget.onPeriod!(row);return;}
                showDialog<void>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,title:Text(TimetableMatrix.slotLabel(slot)),content:Column(mainAxisSize:MainAxisSize.min,children:[
                  for(final p in entries)ListTile(dense:true,title:Text(syllabusText(p['subject'])),subtitle:Text(widget.teacherNames[syllabusText(p['staffId'])]??syllabusText(p['staffId'])),
                    onTap:widget.onPeriod==null?null:(){Navigator.pop(ctx);widget.onPeriod!(p);}),
                ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
              },child:card)));
        }
        // Class column stays fixed when swiping horizontally. Both panes share
        // a single vertical scroll, keeping every class and period aligned.
        return Scrollbar(controller:_vertical,child:SingleChildScrollView(controller:_vertical,child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          SizedBox(width:classWidth,child:Column(children:[
            heading('Class','Section',classWidth),
            for(var i=0;i<grid.classes.length;i++)Container(width:classWidth,height:rowHeight,alignment:Alignment.centerLeft,padding:const EdgeInsets.all(9),
              decoration:BoxDecoration(color:i.isEven?color.surfaceContainerLow:color.surfaceContainer,border:Border(bottom:BorderSide(color:color.outlineVariant),right:BorderSide(color:color.outlineVariant))),
              child:Text(grid.classes[i].value,maxLines:3,overflow:TextOverflow.ellipsis,style:theme.textTheme.labelMedium?.copyWith(fontWeight:FontWeight.w700))),
          ])),
          Expanded(child:Scrollbar(controller:_horizontal,thumbVisibility:true,notificationPredicate:(n)=>n.metrics.axis==Axis.horizontal,
            child:ScrollConfiguration(behavior:ScrollConfiguration.of(context).copyWith(scrollbars:false,dragDevices:{PointerDeviceKind.touch,PointerDeviceKind.mouse,PointerDeviceKind.trackpad,PointerDeviceKind.stylus}),child:SingleChildScrollView(controller:_horizontal,scrollDirection:Axis.horizontal,child:Column(children:[
              Row(children:[for(var i=0;i<grid.slots.length;i++)heading(TimetableMatrix.slotLabel(grid.slots[i]),'Slot '+(i+1).toString(),slotWidth)]),
              for(var i=0;i<grid.classes.length;i++)Row(children:[for(final slot in grid.slots)cell(grid.classes[i].key,slot,i)]),
              const SizedBox(height:10),
            ]))))),
        ])));
      })),
      Padding(padding:const EdgeInsets.all(8),child:Text('—  No published period in this time range',style:theme.textTheme.labelSmall?.copyWith(color:color.onSurfaceVariant))),
    ]);
  }
}

class FullScreenTimetablePage extends StatefulWidget{
  const FullScreenTimetablePage({super.key,required this.periods,required this.schedule,required this.teacherNames,required this.year,this.classNames=const {}});
  final List<SyllabusData> periods;
  final TimetableSchedule schedule;
  final Map<String,String> teacherNames,classNames;
  final String year;
  @override State<FullScreenTimetablePage> createState()=>_FullScreenTimetablePageState();
}
class _FullScreenTimetablePageState extends State<FullScreenTimetablePage>{
  bool _requestedLandscape=false;
  bool get _mobile=>!kIsWeb&&(defaultTargetPlatform==TargetPlatform.android||defaultTargetPlatform==TargetPlatform.iOS);
  Future<void> _rotate()async{
    final next=MediaQuery.orientationOf(context)!=Orientation.landscape;
    _requestedLandscape=true;
    try{
      await SystemChrome.setPreferredOrientations(next?[DeviceOrientation.landscapeLeft,DeviceOrientation.landscapeRight]:[DeviceOrientation.portraitUp,DeviceOrientation.portraitDown]);
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Rotate your device using system rotation.')));}
  }
  @override void dispose(){
    if(_requestedLandscape)unawaited(SystemChrome.setPreferredOrientations(const []));
    super.dispose();
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Timetable preview'),actions:[
      if(_mobile)IconButton(tooltip:'Rotate screen',onPressed:_rotate,icon:const Icon(Icons.screen_rotation)),
      IconButton(tooltip:'Close full screen',onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.fullscreen_exit)),
    ]),
    body:SafeArea(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Container(padding:const EdgeInsets.symmetric(horizontal:12,vertical:8),color:Theme.of(context).colorScheme.surfaceContainerLow,child:Row(children:[
        Image.asset('assets/icon/app_icon.png',width:34,height:34),const SizedBox(width:10),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('The Suffah High School',style:Theme.of(context).textTheme.titleMedium),
          Text(widget.schedule.label+' · '+widget.year,style:Theme.of(context).textTheme.bodySmall),
        ])),
      ])),
      Expanded(child:TimetableGridView(periods:widget.periods,schedule:widget.schedule,teacherNames:widget.teacherNames,classNames:widget.classNames)),
    ])),
  );
}
