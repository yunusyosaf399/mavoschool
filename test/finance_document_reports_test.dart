import 'package:flutter_test/flutter_test.dart';
import 'package:suffah_high_school/data/school_print_identity.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:suffah_high_school/data/cashbook_session_cache.dart';
import 'package:suffah_high_school/data/finance_document_reports.dart';
import 'package:suffah_high_school/data/finance_models.dart';
import 'package:suffah_high_school/data/finance_repository.dart';
import 'package:suffah_high_school/data/student_documents_repository.dart';
void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 const credit=CashbookEntry(FinanceEntry(id:'r1',direction:'credit',category:'tuition',amountMinor:50000,postedMonth:'2026-12',
   sourceId:'b1',sourceType:'fee',displayName:'Ali Khan',createdBy:'admin',method:'Cash'),billMonth:'2026-11');
 const debit=CashbookEntry(FinanceEntry(id:'r2',direction:'debit',category:'salary',amountMinor:20000,postedMonth:'2026-12',
   sourceId:'s1',sourceType:'salary',displayName:'Teacher A',createdBy:'admin',method:'Bank Transfer'),staffId:'EMP-1');
 const bill=FinanceBill(id:'s1',amountMinor:40000,paidMinor:20000,month:'2026-12',category:'salary',title:'Salary',staffId:'EMP-1',basicMinor:40000);
 test('incremental merge is idempotent and recorder labels are searchable',(){
   final rows=mergeCashbookRows([credit],[credit,debit]);
   expect(rows.length,2);
   expect(CashbookTotals.of(rows).net,30000);
   expect(cashbookRecorderLabel('School Admin','principal'),'School Admin · Principal');
   expect(cashbookMatches(credit,'School Admin principal',recorder:'School Admin · Principal'),isTrue);
   expect(ledgerTime(DateTime.utc(2026,12,11,20,30,5)),'2026-12-12 · 01:30:05 AM PKT');
   expect(ledgerTime(DateTime.utc(2026,12,12,7)),'2026-12-12 · 12:00:00 PM PKT');
 });
 test('cashbook checkpoint round trip preserves search fields and exact cursor',(){
   final restored=CashbookEntry.fromCacheRow(credit.toCacheRow());
   expect(restored.toCacheRow(),credit.toCacheRow());
   expect(CashbookTotals.of([restored,debit]).net,30000);
   expect(cashbookMatches(restored,'Ali Nov 2026'),isTrue);
   final cursor=CashbookCursor(Timestamp(1797240000,123456789),'r1');
   final decoded=CashbookCursor.fromMap(cursor.toMap());
   expect(decoded.time.seconds,1797240000);
   expect(decoded.time.nanoseconds,123456789);
   expect(decoded.values,[Timestamp(1797240000,123456789),'r1']);
   expect(()=>CashbookCursor.fromMap({...cursor.toMap(),'nanos':1000000000}),throwsFormatException);
   expect(()=>CashbookEntry.fromCacheRow({...credit.toCacheRow(),'amountMinor':0}),throwsFormatException);
 });
 test('cashbook filters recalculate exact totals using matched entries only',(){
   final all=[credit,debit];
   expect(all.where((r)=>cashbookMatches(r,'Ali dec 2026 credit')).single.entry.id,'r1');
   expect(all.where((r)=>cashbookMatches(r,'salary bank 2026-12')).single.entry.id,'r2');
   expect(CashbookTotals.of(all).net,30000);
   const otherYear=CashbookEntry(FinanceEntry(id:'r3',direction:'credit',category:'tuition',amountMinor:100,postedMonth:'2026-12',
     sourceId:'b3',sourceType:'fee',displayName:'Ali',createdBy:'admin'),billMonth:'2025-11');
   expect(cashbookMatches(otherYear,'Nov 2026'),isFalse);
   expect(cashbookMatches(otherYear,'Nov 2025'),isTrue);
   expect(CashbookTotals.of(all.where((r)=>cashbookMatches(r,'Ali'))).net,50000);
   expect(CashbookTotals.of(all.where((r)=>cashbookMatches(r,'salary'))).net,-20000);
   expect(annualPrint(all,2025).rows.every((r)=>r[1]=='Rs 0.00'),isTrue);
 });
 test('financial clearance separates advances and does not falsely certify no dues',(){
   const s=StudentFinanceStatement(StudentDocumentFolder(id:'s',name:'Ali',registrationNo:'ST-1'),[
     FinanceBill(id:'b',amountMinor:10000,paidMinor:2000,month:'2026-12',category:'tuition',title:'Tuition')
   ],10000,500);
   expect(s.due,8500);expect(studentFinancePrint(s,reminder:false).note,contains('does not certify'));
 });
 test('cashbook PDF and office/staff salary slip generate',()async{
   final bytes=await FinanceReportPdf.build(cashbookPrint([credit,debit],''));
   expect(bytes.take(4),[37,80,68,70]);
   final salary=await FinanceReportPdf.salary(debit,bill);
   expect(salary.take(4),[37,80,68,70]);
   final separate=await FinanceReportPdf.salary(debit,bill,twoPerPage:false);
   expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(separate)).length,1);
   expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(salary)).length,1);
 });
 test('oldest unpaid salary allocations include previous year and preserve exact amounts',(){
   const older=FinanceBill(id:'older',amountMinor:10000,paidMinor:5000,month:'2025-12',category:'salary',title:'Salary',staffId:'EMP-1');
   final allocations=allocateEmployeeSalary([bill,older],15000);
   expect(allocations.map((r)=>r['billId']).toList(),['older','s1']);
   expect(allocations.map((r)=>r['amountMinor']).toList(),[5000,10000]);
   expect(()=>allocateEmployeeSalary([older,bill],25001),throwsArgumentError);
 });
 test('two employees with office and staff copies fit one portrait sheet',()async{
   const payment2=CashbookEntry(FinanceEntry(id:'receipt2',direction:'debit',category:'salary',amountMinor:10000,postedMonth:'2026-12',sourceId:'s2',sourceType:'salary',displayName:'Teacher B',createdBy:'admin'),staffId:'EMP-2');
   const bill2=FinanceBill(id:'s2',amountMinor:30000,paidMinor:10000,month:'2026-12',category:'salary',title:'Salary',staffId:'EMP-2');
   final a=SalaryReceipt(payments:[debit],bills:[bill]);
   final b=SalaryReceipt(payments:[payment2],bills:[bill2]);
   final registered=await FinanceReportPdf.salaryBatch([a,b],branding:const RegisteredPrintIdentity(name:'Registered School'));
   expect(registered.take(4),[37,80,68,70]);
   expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(registered)).length,1);
   final bytes=await FinanceReportPdf.salaryBatch([a,b]);
   expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(bytes)).length,1);
   final separate=await FinanceReportPdf.salaryBatch([a,b],twoPerPage:false);
   expect(RegExp(r'/Type\s*/Page\b').allMatches(String.fromCharCodes(separate)).length,2);
 });
}
