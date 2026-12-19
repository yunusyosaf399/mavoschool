import { createRemoteJWKSet, jwtVerify, decodeJwt } from 'jose';

// Student files are deliberately PRIVATE. Never expose an R2 public URL or key.
const firebaseKeys = createRemoteJWKSet(
  new URL('https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com'),
);
const studentPattern = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const documentKinds = new Set([
  'birth_certificate', 'transfer_certificate',
  'previous_school_certificate', 'medical_report', 'other',
]);
const documentMimeTypes = {
  'application/pdf': 'pdf',
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
};
const maxPhotoBytes = 100 * 1024;
const maxDocumentBytes = 5 * 1024 * 1024;
const maxAuthorizationImageBytes = 10 * 1024 * 1024;

class ApiError extends Error {
  constructor(status, message, code = 'REQUEST_REJECTED') {
    super(message);
    this.status = status;
    this.code = code;
  }
}

// Never log Firebase bearer tokens, student names, file content, or document
// metadata. Only stage names and bounded error descriptions are logged.
function logFailure(stage, cause) {
  console.error('[student-files]', stage, {
    errorType: typeof cause?.name === 'string' ? cause.name.slice(0, 60) : 'UnknownError',
    message: typeof cause?.message === 'string' ? cause.message.slice(0, 220) : 'No error message',
  });
}

function json(data, status = 200) {
  return Response.json(data, {
    status,
    headers: { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' },
  });
}

function studentFromPath(path) {
  const photo = /^student-photos\/([A-Za-z0-9_-]{1,64})\/[a-f0-9-]{36}\.webp$/.exec(path);
  if (photo) return photo[1];
  const document = /^student-documents\/([A-Za-z0-9_-]{1,64})\/([a-z_]+)\/[a-f0-9-]{36}\.(pdf|jpg|png|webp)$/.exec(path);
  if (document && documentKinds.has(document[2])) return document[1];
  throw new ApiError(400, 'Invalid or unsupported R2 file path.');
}

async function firebaseToken(request, projectId) {
  const header = request.headers.get('Authorization') || '';
  const match = /^Bearer ([^\s]+)$/.exec(header);
  if (!match) throw new ApiError(401, 'Sign in to your school account first.');
  try {
    const { payload } = await jwtVerify(match[1], firebaseKeys, {
      issuer: 'https://securetoken.google.com/' + projectId,
      audience: projectId,
      algorithms: ['RS256'],
    });
    const now = Math.floor(Date.now() / 1000);
    if (!payload.sub || payload.sub.length > 128 ||
        typeof payload.iat !== 'number' || payload.iat > now ||
        typeof payload.exp !== 'number' || payload.exp <= now ||
        typeof payload.auth_time !== 'number' || payload.auth_time > now) {
      throw new Error('Invalid Firebase ID token claims.');
    }
    return match[1];
  } catch (_) {
    throw new ApiError(401, 'School sign-in expired. Sign in again.');
  }
}

// Firestore REST with a Firebase ID token ENFORCES the same students/{id}
// security rule as the Flutter client. No service-account/admin bypass.
async function authorizeStudent(env, token, studentId, collection='students') {
  if (!studentPattern.test(studentId)) {
    throw new ApiError(400, 'Invalid student registration number.');
  }
  const url = 'https://firestore.googleapis.com/v1/projects/' +
    encodeURIComponent(env.FIREBASE_PROJECT_ID) +
    '/databases/(default)/documents/' + collection + '/' + encodeURIComponent(studentId);
  let response;
  try {
    response = await fetch(url, {
      headers: { Authorization: 'Bearer ' + token },
      // Cloudflare Workers does not support redirect: 'error'.
      // Manual mode blocks forwarding a Firebase bearer token to a redirect target.
      redirect: 'manual',
    });
  } catch (cause) {
    logFailure('firestore_request_failed', cause);
    throw new ApiError(502,
      'Could not contact Firestore to check student access. Try again.',
      'FIRESTORE_REQUEST_FAILED');
  }
  if (response.status >= 300 && response.status < 400) {
    console.error('[student-files] firestore_redirect_refused', { status: response.status });
    throw new ApiError(502,
      'Firestore permission endpoint redirected unexpectedly.',
      'FIRESTORE_REDIRECT_BLOCKED');
  }
  if (response.status === 401 || response.status === 403) {
    throw new ApiError(403, 'Your account may not access this student.', 'STUDENT_ACCESS_DENIED');
  }
  if (response.status === 404) {
    throw new ApiError(404, 'Student draft was not found. Save the student draft first.',
      'STUDENT_NOT_FOUND');
  }
  if (!response.ok) {
    console.error('[student-files] firestore_response_failed', { status: response.status });
    throw new ApiError(502, 'Student permission check failed. Please try again.',
      'FIRESTORE_RESPONSE_FAILED');
  }
  try {
    return await response.json();
  } catch (cause) {
    logFailure('firestore_invalid_response', cause);
    throw new ApiError(502, 'Student permission check returned an invalid response.',
      'FIRESTORE_INVALID_RESPONSE');
  }
}

async function limitedBody(request, limit) {
  const claimed = Number(request.headers.get('Content-Length'));
  if (Number.isFinite(claimed) && claimed > limit) {
    throw new ApiError(413, 'File exceeds the upload size limit.');
  }
  if (!request.body) throw new ApiError(400, 'Choose a file before uploading.');
  const reader = request.body.getReader();
  const chunks = [];
  let bytes = 0;
  try {
    while (true) {
      const next = await reader.read();
      if (next.done) break;
      bytes += next.value.byteLength;
      if (bytes > limit) {
        await reader.cancel();
        throw new ApiError(413, 'File exceeds the upload size limit.');
      }
      chunks.push(next.value);
    }
  } finally {
    reader.releaseLock();
  }
  if (!bytes) throw new ApiError(400, 'The selected file is empty.');
  const result = new Uint8Array(bytes);
  let offset = 0;
  for (const chunk of chunks) {
    result.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return result;
}

function isWebp(bytes) {
  return bytes.length >= 12 &&
    String.fromCharCode(...bytes.slice(0, 4)) === 'RIFF' &&
    String.fromCharCode(...bytes.slice(8, 12)) === 'WEBP';
}

function isValidDocument(bytes, type) {
  if (type === 'application/pdf') {
    return bytes.length >= 5 && String.fromCharCode(...bytes.slice(0, 5)) === '%PDF-';
  }
  if (type === 'image/jpeg') {
    return bytes.length >= 3 && bytes[0] === 0xff &&
      bytes[1] === 0xd8 && bytes[2] === 0xff;
  }
  if (type === 'image/png') {
    return bytes.length >= 8 &&
      [137, 80, 78, 71, 13, 10, 26, 10].every((b, i) => bytes[i] === b);
  }
  if (type === 'image/webp') return isWebp(bytes);
  return false;
}

function stillReferenced(student, path) {
  const fields = student.fields || {};
  if (fields.photoPath?.stringValue === path) return true;
  const files = fields.attachments?.mapValue?.fields || {};
  return Object.values(files).some((value) =>
    value?.mapValue?.fields?.path?.stringValue === path);
}

async function authorizeParentFile(env,token,path) {
  const childId=studentFromPath(path);
  // The caller's own Firebase ID token enforces the parent link,
  // document permission and current attachment equality in Firestore.
  const view=await authorizeStudent(env,token,childId,'parent_documents');
  if(!stillReferenced(view,path))throw new ApiError(403,'This file is not linked to your child.');
}

async function authorizeStudentPhoto(env,token,id) {
  let view;
  try {
    view=await authorizeStudent(env,token,id);
  } catch(e) {
    if(e.status!==403 && e.status!==404) throw e;
    view=await authorizeStudent(env,token,id,'student_photo_directory');
  }
  const path=view.fields?.photoPath?.stringValue || '';
  if(!path) throw new ApiError(404,'No profile photo.');
  if(!path.startsWith('student-photos/') || studentFromPath(path)!==id)
    throw new ApiError(403,'Invalid student photo.');
  return path;
}

// Only the pinned owner may replace a signed contract. The employee's own
// active, linked account is the read grant. Never reuse student-file routes.
export async function authorizeStaffContract(env, token, uid, staffId, writing) {
  if (!studentPattern.test(staffId)) throw new ApiError(400,'Invalid employee reference.');
  if (uid === 'tQt6vca2zuagZipvknBwcmSRcrc2') {
    await authorizeStudent(env,token,staffId,'staff');
    return;
  }
  if (writing) throw new ApiError(403,'Only the school owner may upload signed contracts.');
  const account=await authorizeStudent(env,token,uid,'users');
  const f=account.fields||{};
  const role=f.role?.stringValue;
  const roles=new Set(['teacher','principal','examiner','accountant','clerk','canteen_seller','inventory_manager']);
  if(f.active?.booleanValue!==true || f.removed?.booleanValue===true ||
     !roles.has(role) || f.staffId?.stringValue!==staffId ||
     (role==='teacher' && f.permissions?.mapValue?.fields?.teacher_profile?.booleanValue===false)) {
    throw new ApiError(403,'This contract does not belong to your active employee account.');
  }
}
async function staffContract(request,env,token,staffId) {
  const writing=request.method==='PUT';
  await authorizeStaffContract(env,token,decodeJwt(token).sub,staffId,writing);
  const path='staff-contracts/'+staffId+'/signed.pdf';
  if(writing){
    const type=(request.headers.get('Content-Type')||'').split(';')[0].trim().toLowerCase();
    const bytes=await limitedBody(request,maxDocumentBytes);
    if(type!=='application/pdf'||!isValidDocument(bytes,type))
      throw new ApiError(415,'Choose a signed contract in PDF format.');
    const stored=await env.STUDENT_FILES.put(path,bytes,{httpMetadata:{contentType:type}});
    if(!stored)throw new ApiError(502,'Contract upload was not confirmed.');
    return json({bytes:bytes.length},201);
  }
  const object=await env.STUDENT_FILES.get(path);
  if(!object)throw new ApiError(404,'No signed contract has been uploaded.');
  return new Response(object.body,{headers:{
    'Content-Type':'application/pdf','Content-Disposition':'attachment; filename="signed-contract.pdf"',
    'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff',
  }});
}

// Seven fixed private slots. Metadata describes the owner-approved signatory;
// it does not confer account privileges or represent a cryptographic signature.
const authorizationPrefix='school-authorization/';
const authorizationRoles=new Set(['Director','Principal','Accountant','Controller of Examination','Other authorized officer','School seal']);
function requireAuthorizationOwner(uid){
  if(uid!=='tQt6vca2zuagZipvknBwcmSRcrc2')throw new ApiError(403,'Only the school owner may manage or apply authorization images.');
}
export async function authorizationImages(request,env,uid,url){
  requireAuthorizationOwner(uid);
  const match=/^\/v1\/authorization-images\/(signature|badge)\/([1-4])$/.exec(url.pathname);
  const headers={'Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff'};
  if(url.pathname==='/v1/authorization-images'&&request.method==='GET'){
    const items=[];
    for(const kind of ['signature','badge'])for(let slot=1;slot<=(kind==='signature'?4:3);slot++){
      const object=await env.STUDENT_FILES.head(authorizationPrefix+kind+'/'+slot+'.png');
      if(object)items.push({kind,slot,name:object.customMetadata?.name||'',role:object.customMetadata?.role||'',version:object.version});
    }
    return json({items});
  }
  if(!match||(match[1]==='badge'&&match[2]==='4'))throw new ApiError(404,'Unknown authorization image slot.');
  const [,kind,slot]=match,key=authorizationPrefix+kind+'/'+slot+'.png';
  if(request.method==='PUT'){
    const name=(url.searchParams.get('name')||'').trim(),role=url.searchParams.get('role')||'';
    if(!name||name.length>80||/[\u0000-\u001f\u007f]/.test(name)||!authorizationRoles.has(role)||(kind==='signature'&&role==='School seal'))
      throw new ApiError(400,'Enter a valid authorized name and designation.');
    const type=request.headers.get('Content-Type')||'';
    const bytes=await limitedBody(request,maxAuthorizationImageBytes);
    if(type!=='image/png'||!isValidDocument(bytes,'image/png')||bytes.length<33||String.fromCharCode(...bytes.slice(12,16))!=='IHDR')
      throw new ApiError(415,'Use a PNG image no larger than 10 MB.');
    const view=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
    const width=view.getUint32(16),height=view.getUint32(20);
    if(width<1||height<1||width>1600||height>1600)throw new ApiError(400,'Image dimensions must not exceed 1600 pixels.');
    const stored=await env.STUDENT_FILES.put(key,bytes,{httpMetadata:{contentType:'image/png'},customMetadata:{name,role}});
    if(!stored)throw new ApiError(502,'Storage did not confirm the upload.');
    return json({kind,slot:Number(slot),name,role,version:stored.version},201);
  }
  if(request.method==='DELETE'){
    await env.STUDENT_FILES.delete(key);
    return new Response(null,{status:204,headers});
  }
  if(request.method==='GET'){
    const object=await env.STUDENT_FILES.get(key);
    if(!object)throw new ApiError(404,'Authorization image is unavailable.');
    if(url.searchParams.get('version')!==object.version)throw new ApiError(409,'Authorization image changed. Select it again.');
    return new Response(object.body,{headers:{...headers,'Content-Type':'image/png'}});
  }
  throw new ApiError(405,'Unsupported request.');
}

async function handle(request, env) {
  if (!env.STUDENT_FILES || !env.FIREBASE_PROJECT_ID) {
    throw new ApiError(503, 'R2 storage is not configured on this Worker.');
  }
  const url = new URL(request.url);
  if (request.method === 'GET' && url.pathname === '/health') {
    return json({ status: 'ok', release: 'r2-authorization-images-v8' });
  }
  const token = await firebaseToken(request, env.FIREBASE_PROJECT_ID);
  if(url.pathname==='/v1/authorization-images'||url.pathname.startsWith('/v1/authorization-images/'))return authorizationImages(request,env,decodeJwt(token).sub,url);
  const contract=/^\/v1\/staff-contracts\/([^/]+)$/.exec(url.pathname);
  if(contract && ['GET','PUT'].includes(request.method)) return staffContract(request,env,token,contract[1]);

  if(url.pathname==='/v1/student-photo' && request.method==='GET') {
    const path=await authorizeStudentPhoto(env,token,url.searchParams.get('studentId')||'');
    const object=await env.STUDENT_FILES.get(path);
    if(!object) throw new ApiError(404,'Photo not found.');
    return new Response(object.body,{headers:{
      'Content-Type':'image/webp','Cache-Control':'private, no-store',
      'X-Content-Type-Options':'nosniff',
    }});
  }

  // Parent reads use a separate endpoint. The original student read/write
  // authorization remains administrator-only, even before this Worker deploys.
  if(url.pathname==='/v1/parent-files' && request.method==='GET') {
    const path=url.searchParams.get('path')||'';
    await authorizeParentFile(env,token,path);
    const object=await env.STUDENT_FILES.get(path);
    if(!object) throw new ApiError(404,'File not found.');
    return new Response(object.body,{headers:{
      'Content-Type':object.httpMetadata?.contentType||'application/octet-stream',
      'Content-Disposition':'attachment','Cache-Control':'private, no-store','X-Content-Type-Options':'nosniff',
    }});
  }

  const upload = /^\/v1\/students\/([^/]+)\/(photo|documents\/([a-z_]+))$/.exec(url.pathname);
  if (request.method === 'PUT' && upload) {
    const studentId = upload[1];
    const isPhoto = upload[2] === 'photo';
    const kind = upload[3] || '';
    if (!isPhoto && !documentKinds.has(kind)) {
      throw new ApiError(400, 'Unsupported document category.');
    }
    await authorizeStudent(env, token, studentId);
    const type = (request.headers.get('Content-Type') || '').split(';')[0].trim().toLowerCase();
    const limit = isPhoto ? maxPhotoBytes : maxDocumentBytes;
    const bytes = await limitedBody(request, limit);
    if (isPhoto ? (type !== 'image/webp' || !isWebp(bytes))
                : (!documentMimeTypes[type] || !isValidDocument(bytes, type))) {
      throw new ApiError(415, 'File format does not match its content.');
    }
    const extension = isPhoto ? 'webp' : documentMimeTypes[type];
    const path = isPhoto
      ? 'student-photos/' + studentId + '/' + crypto.randomUUID() + '.webp'
      : 'student-documents/' + studentId + '/' + kind + '/' + crypto.randomUUID() + '.' + extension;
    try {
      const stored = await env.STUDENT_FILES.put(path, bytes, {
        httpMetadata: { contentType: type },
        customMetadata: { schoolStudentId: studentId },
      });
      if (!stored) {
        throw new Error('R2 put did not confirm a stored object.');
      }
    } catch (cause) {
      logFailure('r2_write_failed', cause);
      throw new ApiError(502,
        'Cloudflare R2 could not store the file. Contact the administrator.',
        'R2_WRITE_FAILED');
    }
    const proposedName = request.headers.get('X-File-Name') || (isPhoto ? 'profile.webp' : kind + '.' + extension);
    const name = proposedName.replace(/[^a-zA-Z0-9._ -]/g, '_').slice(0, 100);
    return json({ path, name, contentType: type, kind: isPhoto ? 'photo' : kind, bytes: bytes.length }, 201);
  }

  if (url.pathname === '/v1/files' && (request.method === 'GET' || request.method === 'DELETE')) {
    const path = url.searchParams.get('path') || '';
    const studentId = studentFromPath(path);
    const student = await authorizeStudent(env, token, studentId);
    if (request.method === 'DELETE') {
      // Prevent deletion of any object referenced by the current student profile.
      if (stillReferenced(student, path)) {
        throw new ApiError(409, 'Remove this file from the student record before deleting it.');
      }
      try {
        await env.STUDENT_FILES.delete(path);
      } catch (cause) {
        logFailure('r2_delete_failed', cause);
        throw new ApiError(502, 'Cloudflare R2 could not remove the file.', 'R2_DELETE_FAILED');
      }
      return new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });
    }
    let object;
    try {
      object = await env.STUDENT_FILES.get(path);
    } catch (cause) {
      logFailure('r2_read_failed', cause);
      throw new ApiError(502, 'Cloudflare R2 could not retrieve the file.', 'R2_READ_FAILED');
    }
    if (!object) throw new ApiError(404, 'File not found in Cloudflare R2.', 'R2_FILE_MISSING');
    return new Response(object.body, {
      headers: {
        'Content-Type': object.httpMetadata?.contentType || 'application/octet-stream',
        'Content-Disposition': 'attachment',
        'Cache-Control': 'private, no-store',
        'X-Content-Type-Options': 'nosniff',
      },
    });
  }
  throw new ApiError(404, 'Endpoint not found.');
}

export default {
  async fetch(request, env) {
    try {
      return await handle(request, env);
    } catch (error) {
      if (error instanceof ApiError) {
        return json({ error: error.message, code: error.code }, error.status);
      }
      logFailure('unexpected_runtime_failure', error);
      return json({
        error: 'Storage service temporarily unavailable. Check Cloudflare Worker logs.',
        code: 'WORKER_UNEXPECTED_FAILURE',
      }, 500);
    }
  },
};

// Exported for direct regression tests; no additional public HTTP endpoint.
export { authorizeStudent, authorizeParentFile, authorizeStudentPhoto };
