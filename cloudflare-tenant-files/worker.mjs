const kinds=new Set(['birth_certificate','transfer_certificate','previous_school_certificate','medical_report','other']);
const types=new Set(['application/pdf','image/jpeg','image/png','image/webp']);
const json=(data,status=200)=>Response.json(data,{status,headers:{'Cache-Control':'private, no-store'}});
async function authorize(env,token,body){
 const res=await fetch('https://asia-south1-mavoschool-c37c3.cloudfunctions.net/tenantFileAuthorization',{method:'POST',redirect:'error',headers:{Authorization:token,'Content-Type':'application/json',...(['register','assetRegister','authorizationRegister'].includes(body.action)?{'X-Worker-Secret':env.TENANT_FILE_WORKER_SECRET}:{})},body:JSON.stringify(body)});
 if(!res.ok)throw new Response(await res.text(),{status:res.status,headers:{'Content-Type':'application/json','Cache-Control':'private, no-store'}});
 return res.json();
}
function signature(bytes,type){
 const b=new Uint8Array(bytes),ascii=(start,n)=>String.fromCharCode(...b.slice(start,start+n));
 return type==='image/webp'?ascii(0,4)==='RIFF'&&ascii(8,4)==='WEBP':type==='application/pdf'?ascii(0,5)==='%PDF-':type==='image/jpeg'?b[0]===255&&b[1]===216&&b[2]===255:type==='image/png'&&b[0]===137&&ascii(1,3)==='PNG'&&b[4]===13&&b[5]===10&&b[6]===26&&b[7]===10;
}
async function boundedBody(request,max){
 if(!request.body)throw json({error:'Empty file'},400);
 const reader=request.body.getReader(),chunks=[];let size=0;
 try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>max){await reader.cancel();throw json({error:'File too large'},413);}chunks.push(value);}}finally{reader.releaseLock();}
 if(!size)throw json({error:'Empty file'},400);
 const out=new Uint8Array(size);let offset=0;for(const c of chunks){out.set(c,offset);offset+=c.length;}return out;
}
export default {async fetch(request,env){
 try{
  const url=new URL(request.url),schoolId=url.searchParams.get('schoolId'),token=request.headers.get('Authorization');
  if(!token||!/^Bearer [^\s]+$/.test(token))return json({error:'Sign in required'},401);
  if(!schoolId||!/^[A-Za-z0-9_-]{1,128}$/.test(schoolId))return json({error:'Invalid school'},400);
  if(['/v1/teacher-documents/contract','/v1/teacher-documents/logo'].includes(url.pathname)&&request.method==='GET'){
   const contract=url.pathname.endsWith('/contract'),version=url.searchParams.get('version');
   if(!/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(version??''))return json({error:'Invalid document version'},400);
   const record=await authorize(env,token,{action:contract?'teacherOwnContract':'teacherLetterLogo',schoolId,version});
   const type=contract?'application/pdf':'image/png',max=contract?5242880:1048576,min=contract?5:33;
   if(contract?!/^EMP-\d{4}-\d{4}$/.test(record.assetId??''):record.assetId!=='school')return json({error:'Employment asset unavailable'},409);
   const path='schools/'+schoolId+'/'+(contract?'staff-contracts/'+record.assetId+'/':'branding/logo/')+version;
   if(record.path!==path||record.version!==version||record.contentType!==type||!Number.isInteger(record.bytes)||record.bytes<min||record.bytes>max)return json({error:'Employment asset unavailable'},409);
   const object=await env.FILES.get(path);
   if(!object)return json({error:'File not found'},404);
   if(object.size!==record.bytes)return json({error:'File changed. Refresh.'},409);
   return new Response(object.body,{headers:{'Content-Type':type,'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'}});
  }
  if(url.pathname==='/v1/branding/concession-logo'&&request.method==='GET'){
   const studentId=url.searchParams.get('studentId'),noticeId=url.searchParams.get('noticeId'),logoVersion=url.searchParams.get('version');
   if(!/^ST-\d{4}-\d{4}$/.test(studentId??'')||!/^[A-Za-z0-9_-]{1,250}$/.test(noticeId??'')||!/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(logoVersion??''))return json({error:'Invalid concession logo request'},400);
   const record=await authorize(env,token,{action:'financeConcessionLogo',schoolId,studentId,noticeId,logoVersion});
   if(record.path!=='schools/'+schoolId+'/branding/logo/'+logoVersion||record.contentType!=='image/png'||!Number.isInteger(record.bytes)||record.bytes<33||record.bytes>1048576)return json({error:'School logo unavailable'},409);
   const object=await env.FILES.get(record.path);
   if(!object)return json({error:'File not found'},404);
   if(object.size!==record.bytes)return json({error:'School logo changed. Reopen the letter.'},409);
   return new Response(object.body,{headers:{'Content-Type':'image/png','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'}});
  }
  if(url.pathname==='/v1/authorization-images'&&request.method==='GET')return json(await authorize(env,token,{action:'authorizationList',schoolId}));
  const auth=/^\/v1\/authorization-images\/(signature|badge)\/([1-4])$/.exec(url.pathname);
  if(auth&&['GET','PUT','DELETE'].includes(request.method)){
   const kind=auth[1],slot=Number(auth[2]),version=url.searchParams.get('version')??'';
   if(kind==='badge'&&slot>3)return json({error:'Invalid slot'},400);
   if(request.method==='DELETE'){
    await authorize(env,token,{action:'authorizationRemove',schoolId,kind,slot,version});
    return new Response(null,{status:204,headers:{'Cache-Control':'private, no-store'}});
   }
   if(request.method==='GET'){
    const item=await authorize(env,token,{action:'authorizationRead',schoolId,kind,slot,version});
    const object=await env.FILES.get(item.path);
    if(!object)return json({error:'File not found'},404);
    return new Response(object.body,{headers:{'Content-Type':'image/png','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'}});
   }
   if(request.headers.get('Content-Type')!=='image/png')return json({error:'Choose PNG'},400);
   const name=url.searchParams.get('name')??'',role=url.searchParams.get('role')??'';
   const current=await authorize(env,token,{action:'authorizationPrepare',schoolId,kind,slot});
   const expectedVersion=url.searchParams.get('expectedVersion')??'';
   if(expectedVersion!==current.version)return json({error:'Authorization image changed. Refresh.'},409);
   const bytes=await boundedBody(request,10485760);
   if(!signature(bytes,'image/png')||bytes.length<33||String.fromCharCode(...bytes.slice(12,16))!=='IHDR')return json({error:'Invalid PNG'},400);
   const view=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength),width=view.getUint32(16),height=view.getUint32(20);
   if(!width||!height||width>4096||height>4096)return json({error:'Invalid PNG dimensions'},400);
   const next=crypto.randomUUID(),path='schools/'+schoolId+'/authorization-images/'+kind+'/'+slot+'/'+next;
   await env.FILES.put(path,bytes,{httpMetadata:{contentType:'image/png'}});
   return json(await authorize(env,token,{action:'authorizationRegister',schoolId,kind,slot,version:next,expectedVersion,path,name,role,bytes:bytes.length,contentType:'image/png'}),201);
  }
  const asset=/^\/v1\/(?:staff-contracts\/(EMP-\d{4}-\d{4})|branding\/logo)$/.exec(url.pathname);
  if(asset&&['PUT','GET'].includes(request.method)){
   const kind=asset[1]?'contract':'logo',assetId=asset[1]??'school',type=kind==='contract'?'application/pdf':'image/png';
   if(request.method==='GET'){
    const record=await authorize(env,token,{action:'assetRead',schoolId,kind,assetId});
    const object=await env.FILES.get(record.path);
    if(!object)return json({error:'File not found'},404);
    return new Response(object.body,{headers:{'Content-Type':record.contentType,'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'}});
   }
   if(request.headers.get('Content-Type')!==type)return json({error:'Unsupported file'},400);
   const current=await authorize(env,token,{action:'assetAuthorize',schoolId,kind,assetId});
   const bytes=await boundedBody(request,kind==='contract'?5242880:1048576);
   if(!signature(bytes,type))return json({error:'Invalid file format'},400);
   if(kind==='logo'){
    if(bytes.length<33||String.fromCharCode(...bytes.slice(12,16))!=='IHDR')return json({error:'Invalid PNG'},400);
    const view=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength),width=view.getUint32(16),height=view.getUint32(20);
    if(!width||!height||width>2048||height>2048)return json({error:'Logo dimensions must not exceed 2048 pixels'},400);
   }
   const path='schools/'+schoolId+'/'+(kind==='contract'?'staff-contracts/'+assetId+'/':'branding/logo/')+crypto.randomUUID();
   await env.FILES.put(path,bytes,{httpMetadata:{contentType:type}});
   const item=await authorize(env,token,{action:'assetRegister',schoolId,kind,assetId,path,contentType:type,bytes:bytes.length,expectedPath:current.path});
   return json(item,201);
  }
  const match=/^\/v1\/students\/(ST-\d{4}-\d{4})\/(photo|documents\/([a-z_]+))$/.exec(url.pathname);
  if(request.method==='PUT'&&match){
   const studentId=match[1],kind=match[3]||'photo',type=request.headers.get('Content-Type');
   if(!(kind==='photo'||kinds.has(kind))||!types.has(type)||(kind==='photo'&&type!=='image/webp'))return json({error:'Unsupported file'},400);
   await authorize(env,token,{action:'authorize',schoolId,studentId});
   const bytes=await boundedBody(request,kind==='photo'?102400:5242880);
   if(!signature(bytes,type))return json({error:'Invalid file format'},400);
   const path='schools/'+schoolId+'/'+(kind==='photo'?'student-photos/'+studentId+'/':'student-documents/'+studentId+'/'+kind+'/')+crypto.randomUUID();
   await env.FILES.put(path,bytes,{httpMetadata:{contentType:type}});
   try{await authorize(env,token,{action:'register',schoolId,studentId,path,kind,contentType:type,bytes:bytes.length});}
   catch(e){/* Retain object if registry commit outcome is uncertain; reconcile later. */throw e;}
   return json({path,bytes:bytes.length,contentType:type},201);
  }
  if(request.method==='GET'&&url.pathname==='/v1/files'){
   const path=url.searchParams.get('path')||'',parts=path.split('/');
   if(parts[0]!=='schools'||parts[1]!==schoolId||!['student-photos','student-documents'].includes(parts[2]))return json({error:'File not found'},404);
   const record=await authorize(env,token,{action:'read',schoolId,studentId:parts[3],path});
   const object=await env.FILES.get(record.path);
   if(!object)return json({error:'File not found'},404);
   return new Response(object.body,{headers:{'Content-Type':record.contentType,'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'}});
  }
  return json({error:'Operation not enabled'},405);
 }catch(e){return e instanceof Response?e:json({error:'Storage unavailable'},503);}
}};
