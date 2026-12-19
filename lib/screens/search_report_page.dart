import 'package:flutter/material.dart';
import 'school_responsive_layout.dart';
import '../data/search_report_repository.dart';
import '../data/academic_print_documents.dart';
import '../data/school_errors.dart';
import '../data/finance_models.dart';
import 'school_print_wizard.dart';

typedef SearchReportLoader=Future<SearchReport> Function(SearchReportPeriod period);

class SearchReportPage extends StatefulWidget {
  const SearchReportPage({super.key,required this.title,required this.load,this.yearly=false});
  final String title;
  final SearchReportLoader load;
  final bool yearly;
  @override State<SearchReportPage> createState()=>_SearchReportPageState();
}
class _SearchReportPageState extends State<SearchReportPage>{
  late int _year=DateTime.now().year;
  late int _month=widget.yearly?0:DateTime.now().month;
  late Future<SearchReport> _future=widget.load(SearchReportPeriod(_year,_month));
  bool _printing=false;
  int _page=0;
  static const _size=40;
  void _reload()=>setState((){_page=0;_future=widget.load(SearchReportPeriod(_year,_month));});
  Future<void> _print(SearchReport report)async{
    if(_printing)return;
    setState(()=>_printing=true);
    try{
      final bytes=await AcademicPrintDocuments.searchReport(report);
      if(!mounted)return;
      await Navigator.push<void>(context,MaterialPageRoute(builder:(_)=>SchoolPrintWizard(bytes:bytes,name:report.title+' - '+report.subtitle)));
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(schoolErrorMessage(e))));}
    finally{if(mounted)setState(()=>_printing=false);}
  }
  @override Widget build(BuildContext context){
    final theme=Theme.of(context);
    return Scaffold(appBar:AppBar(title:Text(widget.title),actions:[IconButton(tooltip:'Refresh report',onPressed:_printing?null:_reload,icon:const Icon(Icons.refresh))]),
      body:SafeArea(child:Column(children:[
        Padding(padding:const EdgeInsets.fromLTRB(12,10,12,8),child:Row(children:[
          Expanded(child:DropdownButtonFormField<int>(initialValue:_year,isExpanded:true,decoration:const InputDecoration(labelText:'Calendar year',isDense:true),
            items:[for(var y=DateTime.now().year+1;y>=2000;y--)DropdownMenuItem(value:y,child:Text(y.toString()))],
            onChanged:_printing?null:(v){if(v!=null){_year=v;_reload();}})),
          const SizedBox(width:8),
          Expanded(child:DropdownButtonFormField<int>(initialValue:_month,isExpanded:true,decoration:const InputDecoration(labelText:'Period',isDense:true),
            items:[const DropdownMenuItem(value:0,child:Text('Full year')),for(var m=1;m<=12;m++)DropdownMenuItem(value:m,child:Text(financeMonthLabel(financeMonth(DateTime(_year,m)))))],
            onChanged:_printing?null:(v){if(v!=null){_month=v;_reload();}})),
        ])),
        Expanded(child:FutureBuilder<SearchReport>(future:_future,builder:(context,snapshot){
          if(snapshot.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
          if(snapshot.hasError)return Center(child:Padding(padding:const EdgeInsets.all(20),child:Column(mainAxisSize:MainAxisSize.min,children:[
            Text(schoolErrorMessage(snapshot.error!),textAlign:TextAlign.center),OutlinedButton(onPressed:_reload,child:const Text('Retry')),
          ])));
          final data=snapshot.data!;
          final totalPages=(data.rows.length/_size).ceil();
          final visible=data.rows.skip(_page*_size).take(_size);
          return ListView(padding:const EdgeInsets.all(12),children:[
            Text(data.title,style:theme.textTheme.titleLarge),Text(data.subtitle,style:theme.textTheme.bodySmall),
            const SizedBox(height:10),
            LayoutBuilder(builder:(context,c){
              final count=c.maxWidth>=800?4:c.maxWidth>=300?2:1;
              final width=(c.maxWidth-8*(count-1))/count;
              return Wrap(spacing:8,runSpacing:8,children:[for(final e in data.metrics.entries)SizedBox(width:width,child:Card(margin:EdgeInsets.zero,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(e.key,style:theme.textTheme.labelSmall),const SizedBox(height:4),Text(e.value,style:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w700)),
              ]))))]);
            }),
            if(data.note.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:10),child:Text(data.note,style:theme.textTheme.bodySmall)),
            Row(children:[Expanded(child:Text(data.rows.length.toString()+' records',style:theme.textTheme.titleSmall)),
              if(data.printable&&data.rows.isNotEmpty)FilledButton.tonalIcon(onPressed:_printing?null:()=>_print(data),icon:const Icon(Icons.print_outlined,size:18),label:const Text('Print / PDF')),
            ]),
            if(_printing)const LinearProgressIndicator(),
            if(data.rows.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Text('No saved records for the selected period.'))
            else Card(clipBehavior:Clip.antiAlias,child:SchoolHorizontalTable(child:DataTable(
              headingRowHeight:40,dataRowMinHeight:38,dataRowMaxHeight:64,columnSpacing:18,
              columns:[for(final c in data.columns)DataColumn(label:Text(c,style:theme.textTheme.labelMedium))],
              rows:[for(final row in visible)DataRow(cells:[for(final c in row)DataCell(ConstrainedBox(constraints:const BoxConstraints(maxWidth:240),child:Text(c,style:theme.textTheme.bodySmall)))])],
            ))),
            if(totalPages>1)Row(mainAxisAlignment:MainAxisAlignment.end,children:[
              IconButton(tooltip:'Previous page',onPressed:_page>0?()=>setState(()=>_page--):null,icon:const Icon(Icons.chevron_left)),
              Text('Page '+(_page+1).toString()+' of '+totalPages.toString()),
              IconButton(tooltip:'Next page',onPressed:_page+1<totalPages?()=>setState(()=>_page++):null,icon:const Icon(Icons.chevron_right)),
            ]),
          ]);
        })),
      ])));
  }
}
