import 'package:flutter/material.dart';

/// Responsive split based on available module width rather than the screen
/// width, so it also behaves correctly inside a persistent desktop sidebar.
class SchoolResponsivePair extends StatelessWidget {
  const SchoolResponsivePair({super.key,required this.first,required this.second,
    this.breakpoint=420,this.firstFlex=1,this.secondFlex=1,this.spacing=10});
  final Widget first,second;
  final double breakpoint,spacing;
  final int firstFlex,secondFlex;
  @override Widget build(BuildContext context)=>LayoutBuilder(builder:(context,constraints){
    final scale=MediaQuery.textScalerOf(context).scale(14)/14;
    final stacked=constraints.maxWidth<breakpoint*scale;
    // Keep identical widget ancestry through resizing so text fields,
    // keyboard focus and dropdown state survive a desktop window resize.
    return Flex(direction:stacked?Axis.vertical:Axis.horizontal,
      mainAxisSize:stacked?MainAxisSize.min:MainAxisSize.max,
      crossAxisAlignment:stacked?CrossAxisAlignment.stretch:CrossAxisAlignment.center,
      children:[
        Flexible(flex:stacked?0:firstFlex,fit:FlexFit.tight,child:first),
        SizedBox(width:stacked?0:spacing,height:stacked?spacing:0),
        Flexible(flex:stacked?0:secondFlex,fit:FlexFit.tight,child:second),
      ]);
  });
}

/// Keep wide tables accessible on touch screens and with a desktop mouse.
/// Each table owns its controller rather than using the page's vertical one.
class SchoolHorizontalTable extends StatefulWidget {
  const SchoolHorizontalTable({super.key,required this.child});
  final Widget child;
  @override State<SchoolHorizontalTable> createState()=>_SchoolHorizontalTableState();
}
class _SchoolHorizontalTableState extends State<SchoolHorizontalTable>{
  final _scroll=ScrollController();
  @override void dispose(){_scroll.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scrollbar(
    controller:_scroll,thumbVisibility:true,
    notificationPredicate:(notification)=>notification.metrics.axis==Axis.horizontal,
    child:SingleChildScrollView(controller:_scroll,scrollDirection:Axis.horizontal,
      padding:const EdgeInsets.only(bottom:10),child:widget.child));
}
