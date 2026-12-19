import {test} from 'node:test';
import assert from 'node:assert/strict';
import {pdfParameters,validatePdfOutput,providerDiagnostic,providerError} from '../src/index.js';
const url=new URL('https://example.com/v2/syllabus/pdf?yearId=y&classId=c&subjectId=s&language=source&term=First+Term');
const headers=new Headers({'content-type':'application/pdf','content-length':'12345'});
test('whole PDF is accepted without text layer or page range',()=>{
 const d=pdfParameters(url,headers);assert.equal(d.size,12345);assert.equal(d.first,undefined);
});
test('upload size and optional page range are bounded',()=>{
 assert.throws(()=>pdfParameters(url,new Headers({'content-type':'application/pdf','content-length':'50000001'})));
 assert.throws(()=>pdfParameters(url,new Headers({'content-type':'text/plain','content-length':'100'})));
 const ranged=new URL(url);ranged.searchParams.set('first','7');ranged.searchParams.set('last','4');
 assert.throws(()=>pdfParameters(ranged,headers));
 ranged.searchParams.set('last','20');assert.equal(pdfParameters(ranged,headers).last,20);
});
test('only validated syllabus rows are returned; no invented IDs/due dates',()=>{
 const raw={topics:[{chapter:'Numbers',topic:'Addition',periods:3,objective:'Add numbers',pageStart:4,pageEnd:5,due:'invented',id:'bad'}],warning:''};
 assert.deepEqual(validatePdfOutput(raw,{term:'First Term',first:4,last:5}),{topics:[{chapter:'Numbers',topic:'Addition',periods:3,objective:'Add numbers',pages:'PDF 4–5',term:'First Term',due:''}],warning:''});
 assert.throws(()=>validatePdfOutput(raw,{term:'',first:7,last:9}));
 assert.throws(()=>validatePdfOutput({...raw,topics:[{...raw.topics[0],periods:0}]},{term:''}));
});
test('unreadable book can return a warning and empty rows',()=>assert.deepEqual(validatePdfOutput({topics:[],warning:'Unclear scan'},{term:''}),{topics:[],warning:'Unclear scan'}));

test('invalid API keys and regional restrictions are not misreported as corrupt PDFs',()=>{
 assert.throws(()=>providerError(400,'upload initialization','INVALID_ARGUMENT: API key not valid'),/GEMINI_API_KEY.*upload initialization/);
 assert.throws(()=>providerError(400,'analysis','FAILED_PRECONDITION: User location is not supported'),/request region.*analysis/);
 assert.throws(()=>providerError(400,'analysis','INVALID_ARGUMENT: Invalid schema'),/analysis request.*Invalid schema/);
 assert.throws(()=>providerError(413,'upload'),/upload limit/);
});
test('provider diagnostic removes secrets and private upload URLs',()=>{
 const key='AIza'+'a'.repeat(35);
 const detail=providerDiagnostic({error:{status:'INVALID_ARGUMENT',message:'key '+key+' https://example.com/upload?token=private\nInvalid schema'}},key);
 assert.ok(detail.includes('Invalid schema'));
 assert.ok(!detail.includes(key));
 assert.ok(!detail.includes('token=private'));
});
