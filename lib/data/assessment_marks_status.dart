/// Classwork locks individual saved scores, not the entire assignment.
/// Tests lock their register after submission or release.
class AssessmentMarksStatus {
  const AssessmentMarksStatus(this.label,{this.saved=false,this.locked=false});
  final String label;
  final bool saved,locked;
}
AssessmentMarksStatus assessmentMarksStatus({required bool classwork,Object? resultStatus,int? count}){
  if(!classwork){
    if(resultStatus=='submitted')return const AssessmentMarksStatus('Marks submitted & locked',saved:true,locked:true);
    if(resultStatus=='released')return const AssessmentMarksStatus('Marks released & locked',saved:true,locked:true);
  }
  if(count==null||count<0)return const AssessmentMarksStatus('Marks status unavailable');
  if(count==0)return const AssessmentMarksStatus('No marks saved');
  final label=count==1?'1 mark':'$count marks';
  return classwork
    ?AssessmentMarksStatus('$label saved & locked',saved:true,locked:true)
    :AssessmentMarksStatus('$label saved · draft, not submitted',saved:true);
}
