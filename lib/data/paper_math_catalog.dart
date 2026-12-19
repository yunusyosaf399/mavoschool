import 'paper_unicode_symbols.dart';

/// Offline equation palette: named structures and searchable Unicode glyphs.
class MathTool {
  const MathTool(this.group,this.name,this.glyph,this.pattern,[this.fields=const [],this.defaults=const []]);
  final String group,name,glyph,pattern;
  final List<String> fields,defaults;
  String expression(List<String> values){
    if(values.length!=fields.length)throw const FormatException('Complete all equation fields.');
    var out=pattern;
    for(var i=0;i<values.length;i++){
      if(values[i].trim().isEmpty)throw const FormatException('Equation fields cannot be empty.');
      out=out.replaceAll('@'+i.toString()+'@',values[i].trim());
    }
    return out;
  }
}
const mathRibbonGroups=['Structures','Calculus','Matrices','Functions','Greek','Operators','Relations','Sets & logic','Geometry','Arrows','Other','Unicode'];
const mathTools=<MathTool>[
  MathTool('Structures','Fraction','a⁄b',r'\frac{@0@}{@1@}',['Numerator','Denominator'],['a','b']),
  MathTool('Structures','Power superscript','x²',r'{@0@}^{@1@}',['Base','Exponent'],['x','2']),
  MathTool('Structures','Subscript','a₁',r'{@0@}_{@1@}',['Base','Subscript'],['a','1']),
  MathTool('Structures','Subscript and superscript','xᵢ²',r'{@0@}_{@1@}^{@2@}',['Base','Subscript','Exponent'],['x','i','2']),
  MathTool('Structures','Square root radical','√x',r'\sqrt{@0@}',['Radicand'],['x']),
  MathTool('Structures','Indexed nth root','ⁿ√x',r'\root{@0@}{@1@}',['Index','Radicand'],['3','x']),
  MathTool('Structures','Parentheses','(x)',r'\paren{@0@}',['Expression'],['x']),
  MathTool('Structures','Square brackets','[x]',r'\brack{@0@}',['Expression'],['x']),
  MathTool('Structures','Curly braces','{x}',r'\brace{@0@}',['Expression'],['x']),
  MathTool('Structures','Absolute value modulus','|x|',r'\abs{@0@}',['Expression'],['x']),
  MathTool('Structures','Norm','‖x‖',r'\norm{@0@}',['Expression'],['x']),
  MathTool('Structures','Floor','⌊x⌋',r'\floor{@0@}',['Expression'],['x']),
  MathTool('Structures','Ceiling','⌈x⌉',r'\ceil{@0@}',['Expression'],['x']),
  MathTool('Structures','Binomial coefficient combination','(ⁿₖ)',r'\binom{@0@}{@1@}',['Upper','Lower'],['n','k']),
  MathTool('Structures','Vector arrow','x⃗',r'\vec{@0@}',['Expression'],['v']),
  MathTool('Structures','Overline bar','x̄',r'\overline{@0@}',['Expression'],['x']),
  MathTool('Structures','Hat accent','x̂',r'\hat{@0@}',['Expression'],['x']),
  MathTool('Structures','Dot derivative accent','ẋ',r'\dot{@0@}',['Expression'],['x']),
  MathTool('Structures','Double dot accent','ẍ',r'\ddot{@0@}',['Expression'],['x']),
  MathTool('Calculus','Indefinite integral','∫',r'\int @0@\,d@1@',['Integrand','Variable'],['f(x)','x']),
  MathTool('Calculus','Definite integral with bounds','∫ᵇₐ',r'\limits{\int}{@0@}{@1@} @2@\,d@3@',['Lower limit','Upper limit','Integrand','Variable'],['a','b','f(x)','x']),
  MathTool('Calculus','Double integral','∬',r'\limits{\iint}{@0@}{@1@} @2@',['Lower bound','Upper bound','Integrand and differentials'],['D','∞','f(x,y) dx dy']),
  MathTool('Calculus','Triple integral','∭',r'\iiint @0@',['Integrand and differentials'],['f(x,y,z) dx dy dz']),
  MathTool('Calculus','Contour integral','∮',r'\oint @0@',['Integrand and differential'],['f(z) dz']),
  MathTool('Calculus','Summation sigma with limits','∑ⁿᵢ',r'\limits{\sum}{@0@}{@1@} @2@',['Lower limit','Upper limit','Summand'],['i=1','n','a_i']),
  MathTool('Calculus','Product pi with limits','∏ⁿᵢ',r'\limits{\prod}{@0@}{@1@} @2@',['Lower limit','Upper limit','Factor'],['i=1','n','a_i']),
  MathTool('Calculus','Limit tends to','lim',r'\under{\lim}{@0@ \rightarrow @1@} @2@',['Variable','Approaches','Expression'],['x','0','f(x)']),
  MathTool('Calculus','Derivative differential','dy⁄dx',r'\frac{d@0@}{d@1@}',['Dependent variable','Independent variable'],['y','x']),
  MathTool('Calculus','Nth derivative','dⁿy⁄dxⁿ',r'\frac{d^{@0@}@1@}{d@2@^{@0@}}',['Order','Dependent variable','Independent variable'],['2','y','x']),
  MathTool('Calculus','Partial derivative','∂y⁄∂x',r'\frac{\partial @0@}{\partial @1@}',['Function','Variable'],['f','x']),
  MathTool('Calculus','Higher partial derivative','∂²',r'\frac{\partial^{@0@}@1@}{\partial @2@^{@0@}}',['Order','Function','Variable'],['2','f','x']),
  MathTool('Calculus','Gradient nabla','∇',r'\nabla @0@',['Function'],['f']),
  MathTool('Functions','Sine','sin',r'\sin(@0@)',['Argument'],['x']),
  MathTool('Functions','Cosine','cos',r'\cos(@0@)',['Argument'],['x']),
  MathTool('Functions','Tangent','tan',r'\tan(@0@)',['Argument'],['x']),
  MathTool('Functions','Cosecant','csc',r'\csc(@0@)',['Argument'],['x']),
  MathTool('Functions','Secant','sec',r'\sec(@0@)',['Argument'],['x']),
  MathTool('Functions','Cotangent','cot',r'\cot(@0@)',['Argument'],['x']),
  MathTool('Functions','Inverse sine arcsine','sin⁻¹',r'\arcsin(@0@)',['Argument'],['x']),
  MathTool('Functions','Inverse cosine','cos⁻¹',r'\arccos(@0@)',['Argument'],['x']),
  MathTool('Functions','Inverse tangent','tan⁻¹',r'\arctan(@0@)',['Argument'],['x']),
  MathTool('Functions','Logarithm base','logₐ',r'\log_{@0@}(@1@)',['Base','Argument'],['10','x']),
  MathTool('Functions','Natural logarithm','ln',r'\ln(@0@)',['Argument'],['x']),
  MathTool('Functions','Exponential','eˣ',r'e^{@0@}',['Exponent'],['x']),
  MathTool('Functions','Greatest common divisor','gcd',r'\gcd(@0@,@1@)',['First','Second'],['a','b']),
  MathTool('Functions','Least common multiple','lcm',r'\lcm(@0@,@1@)',['First','Second'],['a','b']),
  MathTool('Functions','Minimum','min',r'\min(@0@)',['Expression'],['x,y']),
  MathTool('Functions','Maximum','max',r'\max(@0@)',['Expression'],['x,y']),
  MathTool('Matrices','Matrix parentheses','(▦)','pmatrix'),
  MathTool('Matrices','Matrix square brackets','[▦]','bmatrix'),
  MathTool('Matrices','Determinant','|▦|','vmatrix'),
  MathTool('Matrices','Unbracketed array','▦','matrix'),
];
const mathSymbols=<String,List<(String,String)>>{
  'Greek':[
    ('Alpha','α'),('Beta','β'),('Gamma','γ'),('Delta','δ'),('Epsilon','ε'),('Variant epsilon','ϵ'),('Zeta','ζ'),('Eta','η'),
    ('Theta','θ'),('Variant theta','ϑ'),('Iota','ι'),('Kappa','κ'),('Lambda','λ'),('Mu','μ'),('Nu','ν'),('Xi','ξ'),('Omicron','ο'),
    ('Pi','π'),('Variant pi','ϖ'),('Rho','ρ'),('Variant rho','ϱ'),('Sigma','σ'),('Final sigma','ς'),('Tau','τ'),('Upsilon','υ'),
    ('Phi','φ'),('Variant phi','ϕ'),('Chi','χ'),('Psi','ψ'),('Omega','ω'),
    ('Capital Alpha','Α'),('Capital Beta','Β'),('Capital Gamma','Γ'),('Capital Delta','Δ'),('Capital Epsilon','Ε'),('Capital Zeta','Ζ'),
    ('Capital Eta','Η'),('Capital Theta','Θ'),('Capital Iota','Ι'),('Capital Kappa','Κ'),('Capital Lambda','Λ'),('Capital Mu','Μ'),
    ('Capital Nu','Ν'),('Capital Xi','Ξ'),('Capital Omicron','Ο'),('Capital Pi','Π'),('Capital Rho','Ρ'),('Capital Sigma','Σ'),
    ('Capital Tau','Τ'),('Capital Upsilon','Υ'),('Capital Phi','Φ'),('Capital Chi','Χ'),('Capital Psi','Ψ'),('Capital Omega','Ω'),
  ],
  'Operators':[
    ('Plus addition','+'),('Minus subtraction','−'),('Times multiplication cross','×'),('Division divide','÷'),('Dot product','⋅'),
    ('Plus or minus','±'),('Minus or plus','∓'),('Asterisk operator','∗'),('Bullet operator','∙'),('Composition circle','∘'),
    ('Summation','∑'),('Product','∏'),('Coproduct','∐'),('Square root','√'),('Cube root','∛'),('Fourth root','∜'),('Infinity','∞'),
    ('Integral','∫'),('Double integral','∬'),('Triple integral','∭'),('Contour integral','∮'),('Surface integral','∯'),('Volume integral','∰'),
    ('Partial differential','∂'),('Nabla del gradient','∇'),('Factorial','!'),('Percent','%'),('Per mille','‰'),('Ratio','∶'),
    ('Proportion','∷'),('Direct sum','⊕'),('Direct product','⊗'),('Circled minus','⊖'),('Circled dot','⊙'),('Square plus','⊞'),
  ],
  'Relations':[
    ('Equal','='),('Not equal','≠'),('Less than','<'),('Greater than','>'),('Less than or equal','≤'),('Greater than or equal','≥'),
    ('Much less than','≪'),('Much greater than','≫'),('Approximately equal','≈'),('Not approximately equal','≉'),
    ('Identical equivalent','≡'),('Not identical','≢'),('Congruent','≅'),('Not congruent','≇'),('Similar tilde','∼'),
    ('Asymptotically equal','≃'),('Proportional to','∝'),('Defined as','≔'),('Equal by definition','≜'),('Precedes','≺'),
    ('Succeeds','≻'),('Precedes or equal','≼'),('Succeeds or equal','≽'),('Parallel','∥'),('Not parallel','∦'),
    ('Perpendicular orthogonal','⊥'),('Divides','∣'),('Does not divide','∤'),
  ],
  'Sets & logic':[
    ('Element of belongs to','∈'),('Not an element of','∉'),('Contains as member','∋'),('Union','∪'),('Intersection','∩'),
    ('Subset','⊂'),('Subset or equal','⊆'),('Not subset','⊄'),('Proper subset','⊊'),('Superset','⊃'),('Superset or equal','⊇'),
    ('Not superset','⊅'),('Proper superset','⊋'),('Empty set null','∅'),('Set difference','∖'),('Disjoint union','⊔'),
    ('For all universal quantifier','∀'),('Exists existential quantifier','∃'),('Does not exist','∄'),('Negation not','¬'),
    ('Logical and conjunction','∧'),('Logical or disjunction','∨'),('Exclusive or','⊻'),('Implies','⇒'),('If and only if','⇔'),
    ('Therefore','∴'),('Because','∵'),('True top','⊤'),('False bottom','⊥'),('Turnstile','⊢'),('Models entails','⊨'),
    ('Natural numbers','ℕ'),('Integer numbers','ℤ'),('Rational numbers','ℚ'),('Real numbers','ℝ'),('Complex numbers','ℂ'),('Prime numbers','ℙ'),
  ],
  'Geometry':[
    ('Angle','∠'),('Measured angle','∡'),('Spherical angle','∢'),('Right angle','∟'),('Degree','°'),('Prime minute','′'),('Double prime second','″'),
    ('Triangle','△'),('Right triangle','⊿'),('Square','□'),('Rectangle','▭'),('Circle','○'),('Arc','⌢'),('Diameter','⌀'),
    ('Perpendicular','⊥'),('Parallel','∥'),('Congruent','≅'),('Similar','∼'),
  ],
  'Arrows':[
    ('Right arrow tends to','→'),('Left arrow','←'),('Up arrow','↑'),('Down arrow','↓'),('Left right arrow','↔'),('Up down arrow','↕'),
    ('Double right arrow implication','⇒'),('Double left arrow','⇐'),('Double left right arrow','⇔'),('Double up arrow','⇑'),('Double down arrow','⇓'),
    ('Maps to','↦'),('Hook right arrow','↪'),('Hook left arrow','↩'),('North east arrow','↗'),('South east arrow','↘'),
    ('North west arrow','↖'),('South west arrow','↙'),('Reversible reaction arrows','⇌'),('Right harpoon up','⇀'),('Left harpoon up','↼'),
  ],
  'Other':[
    ('Horizontal ellipsis','…'),('Centered ellipsis','⋯'),('Vertical ellipsis','⋮'),('Diagonal ellipsis','⋱'),('Reverse diagonal ellipsis','⋰'),
    ('Planck constant h bar','ℏ'),('Script ell','ℓ'),('Euler constant script e','ℯ'),('Imaginary unit','ⅈ'),('Aleph','ℵ'),('Beth','ℶ'),
    ('Complement','∁'),('Check mark','✓'),('Double vertical line norm','‖'),('Left ceiling','⌈'),('Right ceiling','⌉'),
    ('Left floor','⌊'),('Right floor','⌋'),('Left angle bracket','⟨'),('Right angle bracket','⟩'),('Horizontal bar','―'),
    ('Square bracket left','['),('Square bracket right',']'),('Left parenthesis','('),('Right parenthesis',')'),
  ],
};
Iterable<MathTool> searchMathTools(String group,String query)sync*{
  final q=query.trim().toLowerCase();
  for(final tool in mathTools){
    if(q.isEmpty?tool.group==group:(tool.name+' '+tool.glyph+' '+tool.group).toLowerCase().contains(q))yield tool;
  }
  for(final entry in mathSymbols.entries){
    for(final item in entry.value){
      if(q.isEmpty?entry.key==group:(item.$1+' '+item.$2+' '+entry.key).toLowerCase().contains(q)){
        yield MathTool(entry.key,item.$1,item.$2,item.$2);
      }
    }
  }
  // Common names are listed first; official Unicode names and code points
  // make uncommon symbols discoverable without a network lookup.
  if(q.isNotEmpty||group=='Unicode'){
    for(final item in paperUnicodeSymbols){
      final key=item.$1.toLowerCase()+' '+item.$2+' u+'+item.$3.toLowerCase();
      if(q.isEmpty||key.contains(q))yield MathTool('Unicode',item.$1,item.$2,item.$2);
    }
  }
}
