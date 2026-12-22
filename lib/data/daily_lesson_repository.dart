import 'package:cloud_firestore/cloud_firestore.dart';
import 'syllabus_repository.dart';

String? dailyLessonProblem(SyllabusData data,SyllabusData year){
  final date=syllabusText(data['date']),parsed=DateTime.tryParse(date);
  if(parsed==null||syllabusDate(parsed)!=date||date.compareTo(syllabusText(year['start']))<0||date.compareTo(syllabusText(year['end']))>0)return 'Choose a date within the academic year.';
  final periods=data['periods'];
  if(periods is! int||periods<1||periods>20)return 'Choose 1–20 periods.';
  if(syllabusText(data['topicId']).isEmpty||syllabusText(data['topic']).isEmpty)return 'Choose a syllabus topic.';
  final objective=syllabusText(data['objective']).trim();
  if(objective.isEmpty||objective.length>1000)return 'Enter a learning objective (up to 1000 characters).';
  if(syllabusText(data['activities']).length>2000||syllabusText(data['homework']).length>1000)return 'Activities or homework instructions are too long.';
  return null;
}
class DailyLessonRepository{
  DailyLessonRepository(this.repo);
  final SyllabusRepository repo;
  CollectionReference<SyllabusData> plans(DocumentReference<SyllabusData> plan)=>plan.collection('daily_lesson_plans');
  Future<void> create(DocumentReference<SyllabusData> plan,SyllabusData year,SyllabusData data)async{
    final problem=dailyLessonProblem(data,year);
    if(problem!=null)throw ArgumentError(problem);
    if(repo.tenant!=null){await repo.createDailyLesson(plan,data);return;}
    await plans(plan).add({...data,'status':'planned','createdBy':repo.uid,
      'createdAt':FieldValue.serverTimestamp(),'updatedAt':FieldValue.serverTimestamp()}).timeout(const Duration(seconds:20));
  }
  Future<void> finish(DocumentReference<SyllabusData> plan,SyllabusRecord row,{required bool completed,String notes=''})async{
    if(repo.tenant!=null){await repo.finishDailyLesson(plan,row,completed:completed,notes:notes);return;}
    final uid=repo.uid;
    if(notes.length>2000)throw ArgumentError('Notes exceed 2000 characters.');
    await repo.db.runTransaction((tx)async{
      final current=await tx.get(row.reference);
      final data=current.data();
      if(repo.uid!=uid||data==null||data['status']!='planned'||data['updatedAt']!=row.data()?['updatedAt'])throw StateError('Lesson plan changed. Refresh.');
      if(completed){
        final local=DateTime.now().toUtc().add(const Duration(hours:5));
        if(syllabusText(data['date']).compareTo(syllabusDate(local))>0)throw StateError('Future lessons cannot be marked taught.');
        final log=plan.collection('lessons').doc(row.id);
        final old=await tx.get(log);
        if(old.exists)throw StateError('Teaching log already exists.');
        tx.set(log,{for(final k in ['date','topicId','topic','periods'])k:data[k],
          'notes':notes.trim(),'createdBy':uid,'createdAt':FieldValue.serverTimestamp()});
      }
      tx.update(row.reference,{'status':completed?'completed':'cancelled','finishedBy':uid,'updatedAt':FieldValue.serverTimestamp()});
    }).timeout(const Duration(seconds:30));
  }
}
