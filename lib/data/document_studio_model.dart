import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Page coordinates are PDF points, independent of screen zoom.
const studioPortraitWidth=595.28, studioPortraitHeight=841.89;
const studioMaxPayload=650000, studioMaxPages=12, studioMaxElements=100;
const studioKinds=['text','image','rectangle','ellipse','line','table'];
const studioGoogleFonts=['Arimo','Tinos','Cousine','Roboto','Open Sans','Lato','Montserrat','Poppins','Inter','Nunito','Raleway','Source Sans 3','Ubuntu','Work Sans','Fira Sans','Merriweather','Lora','Playfair Display','Libre Baskerville','Crimson Text','EB Garamond','Cormorant Garamond','Bitter','PT Serif','Cinzel','Oswald','Bebas Neue','Abril Fatface','Alex Brush','Dancing Script','Pacifico','Sacramento','Satisfy','Parisienne','Caveat','Marck Script','Noto Sans Arabic'];
const studioFonts=['sans-serif','serif','monospace','PaperNastaliq','PaperMath','Allura','Great Vibes','Cinzel Decorative',...studioGoogleFonts];
String studioFontLabel(String font)=>switch(font){'Arimo'=>'Arial (Arimo)','Tinos'=>'Times New Roman (Tinos)','Cousine'=>'Courier New (Cousine)','PaperNastaliq'=>'Urdu Nastaliq','PaperMath'=>'Math symbols',_=>font};
const studioBullets=['none','disc','circle','square','number','letter','roman'];
const studioColors=[0xff172332,0xff000000,0xffffffff,0xff183853,0xff2563eb,0xff0f766e,0xffb91c1c,0xffd97706,0xff7048a6,0xffe2e8f0,0x00000000];

double studioNumber(Object? v,double fallback,double min,double max)=>
  v is num&&v.isFinite?v.toDouble().clamp(min,max).toDouble():fallback;
String _choice(Object? v,List<String> options,String fallback)=>options.contains(v)?v as String:fallback;
int _color(Object? v,int fallback)=>v is int&&v>=0&&v<=0xffffffff?v:fallback;
String _text(Object? v,int max){if(v is! String)return '';if(v.length>max)throw const FormatException('Document text exceeds the supported limit.');return v;}

class StudioElement{
  StudioElement(Map<String,dynamic> input):data=Map.unmodifiable(input);
  final Map<String,dynamic> data;
  String get kind=>data['kind'] as String;
  String get text=>data['text'] as String? ?? '';
  String get image=>data['image'] as String? ?? '';
  double get x=>(data['x'] as num).toDouble();
  double get y=>(data['y'] as num).toDouble();
  double get width=>(data['w'] as num).toDouble();
  double get height=>(data['h'] as num).toDouble();
  StudioElement copy(Map<String,dynamic> changes)=>StudioElement({...data,...changes});
  StudioElement fit(double pageWidth,double pageHeight){
    final w=width.clamp(8.0,pageWidth).toDouble(),h=height.clamp(4.0,pageHeight).toDouble();
    return copy({'w':w,'h':h,'x':x.clamp(0.0,math.max(0.0,pageWidth-w)).toDouble(),
      'y':y.clamp(0.0,math.max(0.0,pageHeight-h)).toDouble()});
  }
  static StudioElement make(String kind,{double x=36,double y=48,double w=250,double h=75,String text='',String image=''})=>
    StudioElement({'kind':kind,'x':x,'y':y,'w':w,'h':h,'text':text,'image':image,
      'font':'sans-serif','size':14.0,'bold':false,'italic':false,'underline':false,
      'rtl':false,'align':'left','bullet':'none','color':0xff172332,'fill':0x00000000,
      'stroke':1.0,'opacity':1.0,'columns':3,'rows':3,'borderColor':0xff172332});
  factory StudioElement.decode(Map<String,dynamic> m,double w,double h){
    if(!studioKinds.contains(m['kind']))throw const FormatException('Unsupported element.');
    final image=_text(m['image'],300000);
    if(image.isNotEmpty){final bytes=base64Decode(image);if(bytes.isEmpty||bytes.length>220000)throw const FormatException('Image exceeds the supported size.');}
    return StudioElement({'kind':m['kind'],'x':studioNumber(m['x'],0,0,w),'y':studioNumber(m['y'],0,0,h),
      'w':studioNumber(m['w'],100,8,w),'h':studioNumber(m['h'],50,4,h),
      'text':_text(m['text'],16000),'image':image,
      'font':_choice(m['font'],studioFonts,'sans-serif'),'size':studioNumber(m['size'],14,6,144),
      'bold':m['bold']==true,'italic':m['italic']==true,'underline':m['underline']==true,'rtl':m['rtl']==true,
      'align':_choice(m['align'],['left','center','right','justify'],'left'),
      'bullet':_choice(m['bullet'],studioBullets,'none'),'color':_color(m['color'],0xff172332),
      'fill':_color(m['fill'],0x00000000),'stroke':studioNumber(m['stroke'],1,.25,20),
      'opacity':studioNumber(m['opacity'],1,0,1),'columns':studioNumber(m['columns'],3,1,12).round(),
      'rows':studioNumber(m['rows'],3,1,30).round(),
      'borderColor':_color(m['borderColor'],_color(m['color'],0xff172332)),
      if(m['kind']=='table'&&m['columnWeights'] is List)
        'columnWeights':studioTrackWeights(m['columnWeights'],studioNumber(m['columns'],3,1,12).round()),
      if(m['kind']=='table'&&m['rowWeights'] is List)
        'rowWeights':studioTrackWeights(m['rowWeights'],studioNumber(m['rows'],3,1,30).round()),
      if(m['kind']=='table'&&m['cells'] is List)'cells':_decodeCells(m['cells']),
      if(m['kind']=='table'&&m['cellStyles'] is Map)'cellStyles':_decodeCellStyles(m['cellStyles']),
    }).fit(w,h);
  }
}
/// Resize handles clockwise from top-left, keeping the opposite edge fixed.
StudioElement studioResize(StudioElement e,int handle,double dx,double dy,double pageWidth,double pageHeight){
  final left=const [0,6,7].contains(handle)?(e.x+dx).clamp(0.0,e.x+e.width-8).toDouble():e.x;
  final right=const [2,3,4].contains(handle)?(e.x+e.width+dx).clamp(e.x+8,pageWidth).toDouble():e.x+e.width;
  final top=const [0,1,2].contains(handle)?(e.y+dy).clamp(0.0,e.y+e.height-4).toDouble():e.y;
  final bottom=const [4,5,6].contains(handle)?(e.y+e.height+dy).clamp(e.y+4,pageHeight).toDouble():e.y+e.height;
  return e.copy({'x':left,'y':top,'w':right-left,'h':bottom-top}).fit(pageWidth,pageHeight);
}
/// Relative track weights survive whole-table resizing and orientation changes.
List<double> studioTrackWeights(Object? raw,int count){
  if(raw is! List||raw.length!=count||
    raw.any((v)=>v is! num||!v.isFinite||v<=0||v>1000000)){
    return List<double>.filled(count,1.0/count);
  }
  final values=raw.map((v)=>(v as num).toDouble()).toList();
  final total=values.fold<double>(0,(sum,v)=>sum+v);
  if(!total.isFinite||total<=0)return List<double>.filled(count,1.0/count);
  final result=values.map((v)=>v/total).toList();
  if(result.any((v)=>v<1e-8))return List<double>.filled(count,1.0/count);
  return result;
}
List<double> studioTableWeights(StudioElement e,bool columns)=>studioTrackWeights(
  e.data[columns?'columnWeights':'rowWeights'],e.data[columns?'columns':'rows'] as int);
/// Page-point offsets including both outer edges.
List<double> studioTableOffsets(StudioElement e,bool columns){
  final extent=columns?e.width:e.height;
  final weights=studioTableWeights(e,columns);
  var sum=0.0;
  final offsets=[0.0,for(final w in weights)(sum+=w)*extent];
  offsets[weights.length]=extent;
  return offsets;
}
/// Shift an internal divider, redistributing only its two adjacent tracks.
StudioElement studioResizeTableDivider(StudioElement e,bool columns,int index,double delta){
  if(e.kind!='table'||!delta.isFinite)return e;
  final weights=studioTableWeights(e,columns);
  if(index<=0||index>=weights.length)return e;
  final extent=columns?e.width:e.height;
  final left=weights[index-1],right=weights[index];
  final min=math.min(12.0/extent,math.min(left,right));
  final shift=(delta/extent).clamp(min-left,right-min).toDouble();
  if(shift.abs()<1e-12)return e;
  weights[index-1]=left+shift;weights[index]=right-shift;
  return e.copy({(columns?'columnWeights':'rowWeights'):weights});
}
/// Keep existing track proportions when changing the table's row/column count.
List<double> studioResizeTrackCount(List<double> previous,int count){
  if(previous.length==count)return List<double>.of(previous);
  final values=List<double>.generate(count,(i)=>i<previous.length?previous[i]:1.0/previous.length);
  return studioTrackWeights(values,count);
}
class StudioPage{
  StudioPage({this.background=0xffffffff,this.columns=false,List<StudioElement>? elements}):elements=elements??[];
  int background;
  bool columns;
  final List<StudioElement> elements;
  Map<String,dynamic> toMap()=>{'background':background,'columns':columns,'elements':elements.map((e)=>e.data).toList()};
}
class StudioDocument{
  StudioDocument({this.landscape=false,List<StudioPage>? pages}):pages=pages??[StudioPage()];
  bool landscape;
  final List<StudioPage> pages;
  double get width=>landscape?studioPortraitHeight:studioPortraitWidth;
  double get height=>landscape?studioPortraitWidth:studioPortraitHeight;
  String encode(){
    final payload=jsonEncode({'version':1,'landscape':landscape,'pages':pages.map((p)=>p.toMap()).toList()});
    if(utf8.encode(payload).length>studioMaxPayload)throw const FormatException('Document is too large to save. Reduce image sizes or remove unused images.');
    return payload;
  }
  factory StudioDocument.decode(String payload){
    if(utf8.encode(payload).length>studioMaxPayload)throw const FormatException('Document exceeds storage limit.');
    final m=jsonDecode(payload);
    if(m is! Map||m['version']!=1||m['pages'] is! List)throw const FormatException('Unsupported document format.');
    final raw=m['pages'] as List;
    if(raw.isEmpty||raw.length>studioMaxPages)throw const FormatException('Invalid page count.');
    final doc=StudioDocument(landscape:m['landscape']==true,pages:[]);
    for(final value in raw){
      final p=Map<String,dynamic>.from(value as Map),items=p['elements'] as List;
      if(items.length>studioMaxElements)throw const FormatException('Too many page elements.');
      doc.pages.add(StudioPage(background:_color(p['background'],0xffffffff),columns:p['columns']==true,
        elements:items.map((e)=>StudioElement.decode(Map<String,dynamic>.from(e as Map),doc.width,doc.height)).toList()));
    }
    return doc;
  }
  StudioDocument clone()=>StudioDocument.decode(encode());
}
String studioBullet(String type,int index){
  switch(type){
    case 'disc':return '• ';
    case 'circle':return '○ ';
    case 'square':return '▪ ';
    case 'number':return '${index+1}. ';
    case 'letter':return '${String.fromCharCode(97+index%26)}. ';
    case 'roman':
      var n=index+1;final b=StringBuffer();
      const values=[1000,900,500,400,100,90,50,40,10,9,5,4,1],names=['M','CM','D','CD','C','XC','L','XL','X','IX','V','IV','I'];
      for(var i=0;i<values.length;i++){while(n>=values[i]){b.write(names[i]);n-=values[i];}}
      return '${b.toString()}. ';
    default:return '';
  }
}
String studioCellLabel(int row,int column)=>'${String.fromCharCode(65+column)}${row+1}';
List<List<String>> _decodeCells(Object? raw){
  final rows=(raw as List).take(30);
  var length=0;
  return rows.map((row){
    if(row is! List)throw const FormatException('Invalid table cells.');
    return row.take(12).map((cell){
      final value=_text(cell,16000);
      length+=value.length;
      if(length>16000)throw const FormatException('Table content is too long.');
      return value;
    }).toList();
  }).toList();
}
Map<String,Map<String,int>> _decodeCellStyles(Object? raw){
  final result=<String,Map<String,int>>{};
  final address=RegExp(r'^[A-L](?:[1-9]|[12][0-9]|30)$');
  for(final entry in (raw as Map).entries){
    if(entry.key is! String||!address.hasMatch(entry.key as String)||entry.value is! Map)continue;
    final value=entry.value as Map;
    final style=<String,int>{};
    for(final key in ['color','fill']){
      final c=value[key];
      if(c is int&&c>=0&&c<=0xffffffff)style[key]=c;
    }
    if(style.isNotEmpty)result[entry.key as String]=style;
  }
  return result;
}
Map<String,Map<String,int>> studioCellStyles(StudioElement e)=>e.data['cellStyles'] is Map?_decodeCellStyles(e.data['cellStyles']):{};
List<List<String>> studioTable(StudioElement e){
  final rows=e.data['rows'] as int,cols=e.data['columns'] as int;
  final source=e.data['cells'] is List?_decodeCells(e.data['cells']):e.text.split('\n').map((r)=>r.split('\t')).toList();
  return List.generate(rows,(r)=>List.generate(cols,(c)=>r<source.length&&c<source[r].length?source[r][c]:''));
}
Uint8List studioImageBytes(StudioElement e)=>base64Decode(e.image);
