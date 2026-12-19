import 'dart:async';
import 'package:flutter/material.dart';

/// All pages stay mounted, so rotating the view never recreates data sources.
class DashboardSlideDeck extends StatefulWidget {
  const DashboardSlideDeck({super.key,required this.pages,required this.height,
    required this.autoplay,required this.interval,this.label='Dashboard pages',this.compactControls=false});
  final bool compactControls;
  final List<Widget> pages;
  final double height;
  final bool autoplay;
  final Duration interval;
  final String label;
  @override
  State<DashboardSlideDeck> createState()=>_DashboardSlideDeckState();
}
class _DashboardSlideDeckState extends State<DashboardSlideDeck> with SingleTickerProviderStateMixin {
  late final AnimationController _motion=AnimationController(vsync:this,duration:const Duration(milliseconds:1100),value:1);
  Timer? _timer;
  int _current=0,_previous=0,_direction=1;
  bool _hover=false;
  @override
  void initState(){super.initState();_schedule();}
  @override
  void didUpdateWidget(covariant DashboardSlideDeck old){
    super.didUpdateWidget(old);
    if(_current>=widget.pages.length){_current=0;_previous=0;_motion.value=1;}
    if(old.autoplay!=widget.autoplay||old.interval!=widget.interval||old.pages.length!=widget.pages.length)_schedule();
  }
  void _schedule(){
    _timer?.cancel();
    if(widget.autoplay&&widget.pages.length>1){
      _timer=Timer.periodic(widget.interval,(_){
        final lifecycle=WidgetsBinding.instance.lifecycleState;
        if(mounted&&!_hover&&TickerMode.of(context)&&(ModalRoute.of(context)?.isCurrent??true)
          &&(lifecycle==null||lifecycle==AppLifecycleState.resumed))_advance(1);
      });
    }
  }
  void _advance(int direction){
    if(widget.pages.length<2||_motion.isAnimating)return;
    setState((){
      _previous=_current;_current=(_current+direction)%widget.pages.length;_direction=direction;
    });
    if(MediaQuery.disableAnimationsOf(context)){_motion.value=1;}else{_motion.forward(from:0);}
  }
  void _manual(int direction){_advance(direction);_schedule();}
  @override
  void dispose(){_timer?.cancel();_motion.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    if(widget.pages.isEmpty)return const SizedBox.shrink();
    return MouseRegion(onEnter:(_){_hover=true;},onExit:(_){_hover=false;},child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        SizedBox(height:widget.height,child:ClipRect(child:AnimatedBuilder(animation:_motion,builder:(context,_){
          final t=Curves.easeInOutCubic.transform(_motion.value);
          return Stack(fit:StackFit.expand,children:[
            for(var i=0;i<widget.pages.length;i++)
              KeyedSubtree(key:ValueKey(i),child:Offstage(
                offstage:i!=_current&&(i!=_previous||t>=1),
                child:TickerMode(enabled:i==_current||(i==_previous&&t<1),child:IgnorePointer(
                  ignoring:i!=_current,child:ExcludeSemantics(excluding:i!=_current,
                    child:FractionalTranslation(translation:Offset(i==_current?(1-t)*_direction:-t*_direction,0),
                      child:widget.pages[i])))))),
          ]);
        }))),
        if(widget.pages.length>1)Row(mainAxisAlignment:MainAxisAlignment.center,children:[
          IconButton(tooltip:'Previous ${widget.label}',onPressed:()=>_manual(-1),visualDensity:widget.compactControls?VisualDensity.compact:null,
            constraints:widget.compactControls?const BoxConstraints(minWidth:32,minHeight:30):null,
            padding:widget.compactControls?EdgeInsets.zero:null,icon:const Icon(Icons.chevron_left,size:19)),
          Text('${_current+1} / ${widget.pages.length}',style:Theme.of(context).textTheme.labelSmall),
          IconButton(tooltip:'Next ${widget.label}',onPressed:()=>_manual(1),visualDensity:widget.compactControls?VisualDensity.compact:null,
            constraints:widget.compactControls?const BoxConstraints(minWidth:32,minHeight:30):null,
            padding:widget.compactControls?EdgeInsets.zero:null,icon:const Icon(Icons.chevron_right,size:19)),
        ]),
      ],
    ));
  }
}

/// Same width and height for every graph, even on a two-card slide.
/// The narrow-screen layout stacks the three cards vertically.
class DashboardGraphPage extends StatelessWidget {
  const DashboardGraphPage({super.key,required this.cards,required this.columns,required this.cardHeight});
  final List<Widget> cards;
  final int columns;
  final double cardHeight;
  static const gap=12.0;
  @override
  Widget build(BuildContext context)=>LayoutBuilder(builder:(context,c){
    final width=(c.maxWidth-(columns-1)*gap)/columns;
    return Align(alignment:Alignment.topCenter,child:Wrap(alignment:WrapAlignment.center,spacing:gap,runSpacing:gap,children:[
      for(final card in cards)SizedBox(width:width,height:cardHeight,child:Card(
        margin:EdgeInsets.zero,clipBehavior:Clip.antiAlias,
        child:Theme(data:Theme.of(context).copyWith(cardTheme:const CardThemeData(
          color:Colors.transparent,elevation:0,margin:EdgeInsets.zero,shape:RoundedRectangleBorder())),
          child:SingleChildScrollView(primary:false,padding:const EdgeInsets.all(2),child:card)),
      )),
    ]));
  });
}
