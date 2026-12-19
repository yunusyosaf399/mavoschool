/// Fixed component names make saved policies portable and auditable.
const gradeComponents=<String,String>{
  'term':'Selected term examination','first':'First Term','mid':'Mid Term','final':'Final Term',
  'tests':'Class tests','homework':'Homework','assignment':'Assignments','attendance':'Attendance','activities':'Other activities',
};
const gradeLabels=['A+','A','B','C','D','F'];
const defaultGradeThresholds=[90,80,70,60,50,0];
const defaultGradeWeights={'term':100,'first':0,'mid':0,'final':0,'tests':0,'homework':0,'assignment':0,'attendance':0,'activities':0};
Map<String,dynamic> gradeMap(dynamic v)=>v is Map?Map<String,dynamic>.from(v):<String,dynamic>{};
String gradeText(dynamic v)=>v?.toString()??'';
String gradeNumber(num v)=>v.toStringAsFixed(2);
class GradePolicy{
  const GradePolicy({required this.name,required this.weights,required this.thresholds});
  final String name;
  final Map<String,int> weights;
  final List<int> thresholds;
  factory GradePolicy.fromData(Map<String,dynamic> data){
    final raw=gradeMap(data['weights']),bands=data['thresholds'];
    final policy=GradePolicy(name:gradeText(data['name']),
      weights:{for(final k in gradeComponents.keys)k:raw[k] is int?raw[k] as int:-1},
      thresholds:bands is List?bands.whereType<int>().toList():[]);
    final error=policy.problem;if(error!=null)throw FormatException(error);
    return policy;
  }
  Map<String,dynamic> toData()=>{'name':name,'weights':weights,'thresholds':thresholds};
  String? get problem{
    if(name.trim().isEmpty||name.length>80)return 'Enter a policy name (up to 80 characters).';
    if(weights.keys.toSet().difference(gradeComponents.keys.toSet()).isNotEmpty||weights.length!=gradeComponents.length||
      weights.values.any((v)=>v<0||v>100)||weights.values.fold<int>(0,(n,v)=>n+v)!=100)return 'Weights must be whole percentages totaling 100%.';
    if((weights['term']??0)>0&&['first','mid','final'].any((k)=>(weights[k]??0)>0))return 'Use selected term OR named term weights, not both.';
    if(thresholds.length!=6||thresholds.last!=0||thresholds.any((v)=>v<0||v>100))return 'Enter six grade thresholds; F must start at zero.';
    for(var i=1;i<thresholds.length;i++){if(thresholds[i]>=thresholds[i-1])return 'Grade thresholds must strictly descend.';}
    return null;
  }
  String grade(double percent){
    for(var i=0;i<thresholds.length;i++){if(percent>=thresholds[i])return gradeLabels[i];}
    return 'F';
  }
}
class GradeScore{
  const GradeScore(this.obtained,this.maximum);
  final double obtained,maximum;
  bool get valid=>obtained.isFinite&&maximum.isFinite&&maximum>0&&obtained>=0&&obtained<=maximum;
  double get percent=>obtained/maximum*100;
  Map<String,dynamic> toData()=>{'obtained':obtained,'maximum':maximum};
  static GradeScore? parse(dynamic data){
    final m=gradeMap(data),a=m['obtained'],b=m['maximum'];
    if(a is! num||b is! num)return null;
    final s=GradeScore(a.toDouble(),b.toDouble());return s.valid?s:null;
  }
}
/// Missing weighted evidence must not become zero or be silently reweighted.
double? calculateWeightedGrade(GradePolicy policy,Map<String,GradeScore> scores){
  if(policy.problem!=null)throw ArgumentError(policy.problem);
  double total=0;
  for(final e in policy.weights.entries){
    if(e.value==0)continue;
    final score=scores[e.key];
    if(score==null||!score.valid)return null;
    total+=score.percent*e.value/100;
  }
  return (total*100).round()/100;
}
String dmcDocumentId(String cycle,String klass,String student){
  if([cycle,klass,student].any((s)=>s.isEmpty||s.contains('/')||s.contains('__')))throw ArgumentError('Unsupported examination, class or student identifier.');
  return cycle+'__'+klass+'__'+student;
}
String dmcSerial(String cycle,String klass,String student)=>'DMC/'+cycle+'/'+klass+'/'+student;
