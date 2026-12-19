/// Shared bounded math layout model, used by both Flutter and the PDF renderer.
class PaperMathNode {
  const PaperMathNode(this.kind,{this.text='',this.children=const []});
  final String kind,text;
  final List<PaperMathNode> children;
  double get width {
    switch(kind){
      case 'row':return children.fold<double>(0,(sum,n)=>sum+n.width);
      case 'frac':return (children[0].width>children[1].width?children[0].width:children[1].width)*.85+.8;
      case 'sqrt':return .9+children[0].width;
      case 'indexedroot':return 1.5+children[0].width+children[1].width*.5;
      case 'limits':return children.map((c)=>c.width).reduce((a,b)=>a>b?a:b)+1;
      case 'under':return (children[0].width>children[1].width?children[0].width:children[1].width)+1;
      case 'binom':return (children[0].width>children[1].width?children[0].width:children[1].width)+2;
      case 'bracket':case 'accent':return children[0].width+1.5;
      case 'matrix':return children.map((r)=>r.children.fold<double>(0,(s,c)=>s+c.width+1)).reduce((a,b)=>a>b?a:b)+2;
      case 'scripts':return children[0].width+(children[1].width>children[2].width?children[1].width:children[2].width)*.7;
      case 'sup':case 'sub':return children[0].width+children[1].width*.7;
      default:return text.runes.length*.72;
    }
  }
}
const paperBrackets=<String,(String,String)>{
  'abs':('|','|'),'norm':('‖','‖'),'paren':('(',')'),'brack':('[',']'),'brace':('{','}'),
  'floor':('⌊','⌋'),'ceil':('⌈','⌉'),'pmatrix':('(',')'),'bmatrix':('[',']'),'vmatrix':('|','|'),'matrix':('',''),
};
const paperAccents=<String,String>{'vec':'→','hat':'ˆ','bar':'¯','overline':'¯','dot':'˙','ddot':'¨'};
class PaperMathPart {
  const PaperMathPart(this.text,[this.math]);
  final String text;
  final PaperMathNode? math;
}
const _symbols=<String,String>{
  'times':'×','cdot':'·','div':'÷','pm':'±','mp':'∓','le':'≤','leq':'≤',
  'ge':'≥','geq':'≥','ne':'≠','neq':'≠','approx':'≈','infty':'∞',
  'pi':'π','theta':'θ','alpha':'α','beta':'β','gamma':'γ','delta':'δ',
  'lambda':'λ','mu':'μ','sigma':'σ','phi':'φ','omega':'ω','Delta':'Δ',
  'sum':'∑','int':'∫','sin':'sin','cos':'cos','tan':'tan','log':'log','ln':'ln',
  'lim':'lim','rightarrow':'→','circ':'°','angle':'∠','perp':'⊥',
  'in':'∈','cup':'∪','cap':'∩','ldots':'…','quad':'  ','qquad':'    ',
  'prod':'∏','coprod':'∐','iint':'∬','iiint':'∭','oint':'∮','partial':'∂','nabla':'∇',
  'notin':'∉','subset':'⊂','subseteq':'⊆','supset':'⊃','supseteq':'⊇','emptyset':'∅',
  'forall':'∀','exists':'∃','neg':'¬','land':'∧','lor':'∨','implies':'⇒','iff':'⇔',
  'equiv':'≡','cong':'≅','sim':'∼','propto':'∝','parallel':'∥','therefore':'∴','because':'∵',
  'leftarrow':'←','leftrightarrow':'↔','uparrow':'↑','downarrow':'↓','Rightarrow':'⇒','Leftarrow':'⇐',
  'epsilon':'ε','zeta':'ζ','eta':'η','iota':'ι','kappa':'κ','nu':'ν','xi':'ξ','omicron':'ο',
  'rho':'ρ','tau':'τ','upsilon':'υ','chi':'χ','psi':'ψ','Gamma':'Γ','Theta':'Θ','Lambda':'Λ',
  'Xi':'Ξ','Pi':'Π','Sigma':'Σ','Phi':'Φ','Psi':'Ψ','Omega':'Ω','sec':'sec','csc':'csc','cot':'cot',
  'arcsin':'arcsin','arccos':'arccos','arctan':'arctan','exp':'exp','min':'min','max':'max',
  'gcd':'gcd','lcm':'lcm','prime':'′','degree':'°','ell':'ℓ','hbar':'ℏ',
};
class _Parser {
  _Parser(this.source);
  final String source;
  int pos=0;
  bool get end=>pos>=source.length;
  String get current=>end?'':source[pos];
  void spaces(){while(!end&&current.trim().isEmpty){pos++;}}
  PaperMathNode sequence([int depth=0]){
    if(depth>12)throw const FormatException('Equation nesting is too deep.');
    final nodes=<PaperMathNode>[];
    while(!end&&current!='}'){
      if(current.trim().isEmpty){pos++;continue;}
      var node=atom(depth);
      PaperMathNode? upper,lower;
      while(!end&&(current=='^'||current=='_')){
        final op=current;pos++;
        final script=argument(depth+1);
        if(op=='^'){if(upper!=null)throw const FormatException('Duplicate superscript.');upper=script;}
        else{if(lower!=null)throw const FormatException('Duplicate subscript.');lower=script;}
      }
      if(upper!=null&&lower!=null)node=PaperMathNode('scripts',children:[node,upper,lower]);
      else if(upper!=null)node=PaperMathNode('sup',children:[node,upper]);
      else if(lower!=null)node=PaperMathNode('sub',children:[node,lower]);
      nodes.add(node);
    }
    return PaperMathNode('row',children:nodes);
  }
  PaperMathNode argument(int depth){
    spaces();
    if(end||current=='}')throw const FormatException('Missing equation argument.');
    return atom(depth);
  }
  String rawGroup(){
    spaces();
    if(current!='{')throw const FormatException('Expected a braced group.');
    pos++;
    final start=pos;
    var depth=1;
    while(!end){
      final ch=current;pos++;
      if(ch=='{')depth++;
      if(ch=='}'&&--depth==0)return source.substring(start,pos-1);
    }
    throw const FormatException('Missing closing brace.');
  }
  List<String> splitTop(String value,String separator){
    final result=<String>[];
    var depth=0,start=0;
    for(var i=0;i<value.length;i++){
      if(value[i]=='{')depth++;
      if(value[i]=='}')depth--;
      if(depth==0&&value[i]==separator){result.add(value.substring(start,i));start=i+1;}
    }
    result.add(value.substring(start));return result;
  }
  PaperMathNode matrix(String command,int depth){
    final values=splitTop(rawGroup(),';').map((r)=>splitTop(r,'&')).toList();
    if(values.isEmpty||values.length>5||values.first.isEmpty||values.first.length>5||
      values.any((r)=>r.length!=values.first.length))throw const FormatException('Use a rectangular matrix, up to 5 by 5.');
    final rows=<PaperMathNode>[];
    for(final row in values){
      final cells=<PaperMathNode>[];
      for(final cell in row){
        final parser=_Parser(cell),node=parser.sequence(depth+1);
        if(!parser.end||node.children.isEmpty)throw const FormatException('Every matrix cell must contain an expression.');
        cells.add(node);
      }
      rows.add(PaperMathNode('row',children:cells));
    }
    return PaperMathNode('matrix',text:command,children:rows);
  }
  PaperMathNode atom(int depth){
    if(depth>12||end)throw const FormatException('Incomplete or overly nested equation.');
    var ch=current;pos++;
    final unit=ch.codeUnitAt(0);
    if(unit>=0xd800&&unit<=0xdbff&&!end&&current.codeUnitAt(0)>=0xdc00&&current.codeUnitAt(0)<=0xdfff){ch+=current;pos++;}
    if(ch=='{'){
      final node=sequence(depth+1);
      if(current!='}'||node.children.isEmpty)throw const FormatException('Missing or empty equation group.');
      pos++;return node;
    }
    if(ch==String.fromCharCode(92)){
      final start=pos;
      while(!end&&RegExp(r'[A-Za-z]').hasMatch(current)){pos++;}
      final command=source.substring(start,pos);
      if(command=='frac'||command=='dfrac'||command=='tfrac'){
        return PaperMathNode('frac',children:[argument(depth+1),argument(depth+1)]);
      }
      if(const ['matrix','pmatrix','bmatrix','vmatrix'].contains(command))return matrix(command,depth);
      if(command=='limits')return PaperMathNode('limits',children:[argument(depth+1),argument(depth+1),argument(depth+1)]);
      if(command=='under')return PaperMathNode('under',children:[argument(depth+1),argument(depth+1)]);
      if(command=='root')return PaperMathNode('indexedroot',children:[argument(depth+1),argument(depth+1)]);
      if(command=='binom')return PaperMathNode('binom',children:[argument(depth+1),argument(depth+1)]);
      if(const ['abs','norm','paren','brack','brace','floor','ceil'].contains(command))return PaperMathNode('bracket',text:command,children:[argument(depth+1)]);
      if(const ['vec','hat','bar','overline','dot','ddot'].contains(command))return PaperMathNode('accent',text:command,children:[argument(depth+1)]);
      if(command=='sqrt'){
        spaces();
        if(current=='[')throw const FormatException('Indexed roots are not supported yet.');
        return PaperMathNode('sqrt',children:[argument(depth+1)]);
      }
      if(command=='left'||command=='right'||command=='mathrm'||command=='mathbf'||command=='text')return argument(depth+1);
      if(_symbols.containsKey(command))return PaperMathNode('text',text:_symbols[command]!);
      if(command.isEmpty&&!end&&r',;! {}%$'.contains(current)){
        final escaped=current;pos++;return PaperMathNode('text',text:escaped==','?' ':escaped);
      }
      throw FormatException('Unsupported equation command: '+command);
    }
    if(ch=='^'||ch=='_'||ch=='}')throw const FormatException('Equation needs a base or matching brace.');
    return PaperMathNode('text',text:ch=='*'?'×':ch);
  }
}
PaperMathNode parsePaperMath(String expression){
  if(expression.trim().isEmpty||expression.length>600)throw const FormatException('Use an equation of 1–600 characters.');
  final parser=_Parser(expression),node=parser.sequence();
  if(!parser.end)throw const FormatException('Unmatched equation brace.');
  if(node.width>44)throw const FormatException('Split long equations into shorter expressions.');
  return node;
}
List<PaperMathPart> paperMathParts(String text){
  final pattern=RegExp(r'\\\(([\s\S]*?)\\\)|\\\[([\s\S]*?)\\\]|\$\$([\s\S]*?)\$\$|\$([^$\n]+)\$');
  final parts=<PaperMathPart>[];
  var start=0;
  for(final match in pattern.allMatches(text)){
    if(match.start>start)parts.add(PaperMathPart(text.substring(start,match.start)));
    final expression=match.group(1)??match.group(2)??match.group(3)??match.group(4)!;
    parts.add(PaperMathPart(expression,parsePaperMath(expression)));
    start=match.end;
  }
  if(start==0&&RegExp(r'\\(?:frac|dfrac|tfrac|sqrt)\b').hasMatch(text)){
    return [PaperMathPart(text,parsePaperMath(text))];
  }
  if(start<text.length)parts.add(PaperMathPart(text.substring(start)));
  for(final part in parts.where((p)=>p.math==null)){
    if(part.text.contains(r'\(')||part.text.contains(r'\[')||part.text.contains(r'\)')||part.text.contains(r'\]')){
      throw const FormatException('Close the equation delimiter.');
    }
  }
  return parts;
}
class PaperInstructionSpan {
  const PaperInstructionSpan(this.text,this.bold);
  final String text;
  final bool bold;
}
class PaperInstructionLine {
  const PaperInstructionLine(this.bullet,this.spans);
  final bool bullet;
  final List<PaperInstructionSpan> spans;
}
List<PaperInstructionLine> paperInstructionLines(String value)=>[
  for(final raw in value.split('\n').map((s)=>s.trim()).where((s)=>s.isNotEmpty))_instruction(raw),
];
PaperInstructionLine _instruction(String raw){
  final bullet=raw.startsWith('- ')||raw.startsWith('• ');
  final line=bullet?raw.substring(2):raw;
  final spans=<PaperInstructionSpan>[];
  var offset=0;
  for(final match in RegExp(r'\*\*(.+?)\*\*').allMatches(line)){
    if(match.start>offset)spans.add(PaperInstructionSpan(line.substring(offset,match.start),false));
    spans.add(PaperInstructionSpan(match.group(1)!,true));offset=match.end;
  }
  if(offset<line.length)spans.add(PaperInstructionSpan(line.substring(offset),false));
  return PaperInstructionLine(bullet,spans);
}
