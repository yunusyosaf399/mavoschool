import {architectureContext,architectureVersion} from './architecture.js';
const MAX_PDF=50*1000*1000, MAX_PAGES=1000;
const google='https://generativelanguage.googleapis.com';
const schema={type:'OBJECT',properties:{
 topics:{type:'ARRAY',maxItems:'100',items:{type:'OBJECT',properties:{
  chapter:{type:'STRING'},topic:{type:'STRING'},periods:{type:'INTEGER',minimum:1,maximum:300},
  objective:{type:'STRING'},pageStart:{type:'INTEGER',minimum:1},pageEnd:{type:'INTEGER',minimum:1}
 },required:['chapter','topic','periods','objective','pageStart','pageEnd']}},
 warning:{type:'STRING',description:'Short warning about unreadable pages, incomplete coverage or wrong subject; empty if none.'}
},required:['topics','warning']};
const response=(status,body)=>Response.json(body,{status,headers:{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff'}});
function fail(status,message){const e=new Error(message);e.status=status;throw e;}
const validId=v=>typeof v==='string'&&v.length>=1&&v.length<=200&&!/[/\x00-\x1f]/.test(v)&&v!=='.'&&v!=='..';
function uidFromBearer(bearer){
 if(!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(bearer)||bearer.length>12000)fail(401,'Sign in again.');
 try{const p=bearer.split('.')[1];const uid=JSON.parse(atob(p.replace(/-/g,'+').replace(/_/g,'/'))).sub;if(!validId(uid))throw Error();return uid;}
 catch{fail(401,'Sign in again.');}
}
async function getDoc(env,bearer,parts){
 const url='https://firestore.googleapis.com/v1/projects/'+encodeURIComponent(env.FIREBASE_PROJECT_ID)+'/databases/(default)/documents/'+parts.map(encodeURIComponent).join('/');
 const r=await fetch(url,{headers:{Authorization:bearer},redirect:'manual'});
 if(r.status===401)fail(401,'Sign in again.');
 if(r.status===403)fail(403,'Academic management permission required.');
 if(r.status===404)return null;
 if(!r.ok)fail(503,'Academic records are temporarily unavailable.');
 return (await r.json()).fields||{};
}
async function authorizedContext(env,bearer,uid,d){
 // Firestore verifies the exact ID token including signature, audience and expiry.
 // The owner is a fixed verified UID; every other caller must have a current principal account.
 const [year,klass,subject]=await Promise.all([
  getDoc(env,bearer,['academic_years',d.yearId]),
  getDoc(env,bearer,['classes',d.classId]),
  getDoc(env,bearer,['classes',d.classId,'subjects',d.subjectId])
 ]);
 if(uid!==env.SCHOOL_OWNER_UID){
  const u=await getDoc(env,bearer,['users',uid]);
  if(u?.role?.stringValue!=='principal'||u.active?.booleanValue!==true||u.removed?.booleanValue===true||u.permissions?.mapValue?.fields?.principal_syllabus?.booleanValue===false)fail(403,'Owner or authorized principal required.');
 }
 if(!year||!klass||!subject||klass.active?.booleanValue!==true||subject.active?.booleanValue!==true||!['active','planning'].includes(year.status?.stringValue))fail(400,'Select an active class and subject in an editable academic year.');
 const terms=(year.terms?.arrayValue?.values||[]).map(t=>t.stringValue).filter(t=>typeof t==='string');
 if(d.term&&!terms.includes(d.term))fail(400,'Select a configured academic term.');
 const className=[klass.name?.stringValue,klass.section?.stringValue].filter(Boolean).join(' – ')||'Selected class';
 return {subject:subject.name?.stringValue||'',className,academicYear:year.title?.stringValue||'',academicStart:year.start?.stringValue||'',academicEnd:year.end?.stringValue||'',weeklyPeriods:Number(subject.weeklyPeriods?.integerValue)||null,terms,selectedTerm:d.term,language:d.language};
}

export function pdfParameters(url,headers){
 const q=url.searchParams;
 const d={classId:q.get('classId'),yearId:q.get('yearId'),subjectId:q.get('subjectId'),language:q.get('language'),term:q.get('term')??''};
 if(!['classId','yearId','subjectId'].every(k=>validId(d[k]))||!['source','English','Urdu'].includes(d.language)||d.term.length>80)fail(400,'Invalid academic context.');
 if(headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/pdf')fail(415,'Choose a PDF textbook.');
 const raw=headers.get('content-length'),size=Number(raw);
 if(!raw||!/^\d+$/.test(raw)||!Number.isSafeInteger(size)||size<5||size>MAX_PDF)fail(413,'Choose a PDF up to 50 MB with a known file size.');
 const start=q.get('first'),end=q.get('last');
 if(start!==null||end!==null){
  if(!/^\d+$/.test(start??'')||!/^\d+$/.test(end??''))fail(400,'Enter both PDF page numbers or leave both blank.');
  d.first=Number(start);d.last=Number(end);
  if(d.first<1||d.last<d.first||d.last>MAX_PAGES)fail(400,'PDF page range must be within 1–1000.');
 }
 return {...d,size};
}
function clean(v,max,required=false){
 if(typeof v!=='string'||v.trim().length>max||required&&!v.trim())fail(502,'Gemini returned invalid topic text. Try a smaller page range.');
 return v.trim();
}
export function validatePdfOutput(raw,d){
 let o;
 try{o=typeof raw==='string'?JSON.parse(raw):raw;}catch{fail(502,'Gemini did not return structured topics. Try a smaller page range.');}
 if(!o||!Array.isArray(o.topics)||o.topics.length>100)fail(502,'Invalid topic list returned by Gemini.');
 const topics=o.topics.map(t=>{
  if(!t||!Number.isInteger(t.periods)||t.periods<1||t.periods>300||
     !Number.isInteger(t.pageStart)||!Number.isInteger(t.pageEnd)||t.pageStart<(d.first??1)||t.pageEnd>(d.last??MAX_PAGES)||t.pageStart>t.pageEnd)fail(502,'Gemini returned invalid page references or teaching periods. Try again.');
  return {chapter:clean(t.chapter,500,true),topic:clean(t.topic,500,true),periods:t.periods,objective:clean(t.objective,500),
    pages:'PDF '+t.pageStart+(t.pageEnd===t.pageStart?'':'–'+t.pageEnd),term:d.term,due:''};
 });
 return {topics,warning:clean(o.warning,1000)};
}
// Keep provider diagnostics useful without exposing secrets or upload session URLs.
export function providerDiagnostic(payload,key){
 const e=payload?.error??payload;
 if(!e||typeof e!=='object')return '';
 let msg=typeof e.message==='string'?e.message:'';
 if(key)msg=msg.split(key).join('[redacted]');
 msg=msg.replace(/AIza[A-Za-z0-9_-]{20,}/g,'[redacted]')
   .replace(/https?:\/\/[^\s"'<>]+/gi,'[URL redacted]')
   .replace(/Bearer\s+[A-Za-z0-9._-]+/gi,'Bearer [redacted]')
   .replace(/[\u0000-\u001f\u007f]/g,' ').trim().slice(0,450);
 const status=typeof e.status==='string'&&/^[A-Z_]{1,50}$/.test(e.status)?e.status:'';
 return [status,msg].filter(Boolean).join(': ');
}
export function providerError(status,phase,detail=''){
 const suffix=' [Gemini '+phase+' · HTTP '+status+']'+(detail?' '+detail:'');
 if(status===429)fail(429,'Gemini quota or rate limit reached.'+suffix);
 if(status===401||status===403||/API_KEY_INVALID|API key not valid|API key expired/i.test(detail))fail(503,'Check the GEMINI_API_KEY secret and Gemini API permissions.'+suffix);
 if(/location is not supported|not available in your (country|region)|user location/i.test(detail))fail(503,'Gemini API is unavailable in the request region. Check Google AI Studio availability and project settings.'+suffix);
 if(status===404&&phase==='analysis')fail(503,'The configured Gemini model is unavailable. Check GEMINI_MODEL.'+suffix);
 if(status===413)fail(422,'PDF exceeds the provider upload limit.'+suffix);
 if(status===400)fail(422,(phase==='analysis'?'Gemini rejected the analysis request.':'Gemini rejected the '+phase+' request.')+suffix);
 fail(502,'Gemini request failed.'+suffix);
}
async function api(url,key,options={},phase='request'){
 let r;
 try{r=await fetch(url,{...options,headers:{...(key?{'x-goog-api-key':key}:{}),...options.headers},redirect:'manual',signal:options.signal??AbortSignal.timeout(150000)});}
 catch{fail(504,'Gemini '+phase+' timed out or is unreachable. Try again.');}
 if(!r.ok){
  let detail='';
  try{detail=providerDiagnostic(await r.json(),key);}catch{}
  providerError(r.status,phase,detail);
 }
 return r;
}
function googleUploadUrl(value){
 try{const u=new URL(value);if(u.protocol==='https:'&&u.hostname==='generativelanguage.googleapis.com'&&!u.username&&!u.password&&u.port==='')return u.toString();}catch{}
 fail(502,'Invalid Gemini upload session.');
}
async function generatePdf(request,env,ctx,d,academic){
 const key=typeof env.GEMINI_API_KEY==='string'?env.GEMINI_API_KEY.trim():'';
 if(!key)fail(503,'Gemini API key is not configured. Add GEMINI_API_KEY to the school AI Worker secrets.');
 const model=env.GEMINI_MODEL||'gemini-3.1-flash-lite';
 if(!/^gemini-[a-z0-9.-]+$/.test(model))fail(503,'Invalid Gemini model configuration.');
 if(!request.body)fail(400,'Missing PDF content.');
 let fileName=null;
 try{
  const init=await api(google+'/upload/v1beta/files',key,{method:'POST',headers:{
   'X-Goog-Upload-Protocol':'resumable','X-Goog-Upload-Command':'start',
   'X-Goog-Upload-Header-Content-Length':String(d.size),'X-Goog-Upload-Header-Content-Type':'application/pdf','Content-Type':'application/json'
  },body:JSON.stringify({file:{display_name:'school-textbook.pdf'}})},'upload initialization');
  const uploadUrl=googleUploadUrl(init.headers.get('x-goog-upload-url'));
  // Stream the original PDF; never buffer/base64 it or write to Cloudflare storage.
  const fixed=new FixedLengthStream(d.size);
  const sending=request.body.pipeTo(fixed.writable);
  const upload=api(uploadUrl,'',{method:'POST',headers:{
    'Content-Length':String(d.size),'X-Goog-Upload-Offset':'0','X-Goog-Upload-Command':'upload, finalize','Content-Type':'application/pdf'
  },body:fixed.readable},'upload');
  const [r]=await Promise.all([upload,sending]);
  let file=(await r.json()).file;
  if(typeof file?.name!=='string'||!/^files\/[a-zA-Z0-9_-]+$/.test(file.name))fail(502,'Gemini returned invalid file metadata.');
  fileName=file.name;
  for(let i=0;file.state==='PROCESSING'&&i<12;i++){
   await new Promise(resolve=>setTimeout(resolve,2000));
   file=await (await api(google+'/v1beta/'+fileName,key,{},'file processing')).json();
  }
  if(file.state!=='ACTIVE')fail(422,'Gemini file processing did not reach ACTIVE ('+(['PROCESSING','FAILED','STATE_UNSPECIFIED'].includes(file.state)?file.state:'unknown state')+'). '+providerDiagnostic(file.error,key));
  const uri=googleUploadUrl(file.uri);
  const scope=d.first?'Analyse only physical PDF pages '+d.first+' through '+d.last+'.':'Analyse the entire PDF from first to last page, including scanned images and diagrams.';
  const prompt=JSON.stringify({academic,request:scope+' Read pages visually when no text layer exists (OCR-style recognition). Extract the real chapter structure and up to 100 distinct teachable topics in book order, using concise objectives and estimated periods. Consolidate small subtopics to fit. Physical PDF page numbers start at 1 including the cover. Do not guess unreadable content; report missing or uncertain coverage in warning. If the subject does not match, return an empty topic list and explain. Do not reproduce book text verbatim.'});
  const result=await (await api(google+'/v1beta/models/'+model+':generateContent',key,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({
   systemInstruction:{parts:[{text:architectureContext}]},
   contents:[{role:'user',parts:[{fileData:{mimeType:'application/pdf',fileUri:uri}},{text:prompt}]}],
   generationConfig:{responseMimeType:'application/json',responseSchema:schema,maxOutputTokens:16384,temperature:0.2}
  })},'analysis')).json();
  const candidate=result.candidates?.[0];
  if(candidate?.finishReason!=='STOP'){const reason=candidate?.finishReason??result.promptFeedback?.blockReason??'UNKNOWN';fail(502,'Gemini did not complete the syllabus ('+(/^[A-Z_]{1,60}$/.test(reason)?reason:'UNKNOWN')+'). Try a smaller PDF or check provider restrictions.');}
  const raw=(candidate.content?.parts||[]).filter(p=>p.thought!==true&&typeof p.text==='string').map(p=>p.text).join('');
  return {...validatePdfOutput(raw,d),architectureVersion,provider:'Gemini',model};
 }finally{
  // Best-effort cleanup even on errors. If deletion fails, Gemini Files expires automatically.
  if(fileName){
   const remove=fetch(google+'/v1beta/'+fileName,{method:'DELETE',headers:{'x-goog-api-key':key},redirect:'manual',signal:AbortSignal.timeout(10000)}).then(r=>{if(!r.ok&&r.status!==404)console.warn('Gemini temporary file cleanup failed');}).catch(()=>console.warn('Gemini temporary file cleanup unavailable'));
   ctx.waitUntil(remove);
  }
 }
}
export default {
 async fetch(request,env,ctx){
  const url=new URL(request.url);
  if(url.pathname==='/v1/syllabus/generate')return response(410,{error:'Update the school app to use Gemini PDF generation.'});
  if(url.pathname!=='/v2/syllabus/pdf'||request.method!=='POST')return response(404,{error:'Not found'});
  try{
   const bearer=request.headers.get('Authorization')||'',uid=uidFromBearer(bearer);
   if(!(await env.AI_LIMIT.limit({key:request.headers.get('CF-Connecting-IP')||'unknown'})).success)fail(429,'Too many requests. Try again shortly.');
   const d=pdfParameters(url,request.headers);
   const academic=await authorizedContext(env,bearer,uid,d);
   if(!(await env.USER_LIMIT.limit({key:uid})).success)fail(429,'AI request limit reached. Wait a minute before retrying.');
   return response(200,await generatePdf(request,env,ctx,d,academic));
  }catch(e){return response(e.status||500,{error:e.status?e.message:'PDF analysis failed. Check the AI Worker deployment.'});}
 }
};
