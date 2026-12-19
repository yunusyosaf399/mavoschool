import assert from 'node:assert/strict';
import { test } from 'node:test';
import { authorizeStudent, authorizeParentFile, authorizeStudentPhoto, authorizationImages } from '../src/index.js';

const env = { FIREBASE_PROJECT_ID: 'suffah-high-school' };
const token = 'fake-test-id-token';
const studentId = 'ST-2026-0005';

async function withMockFetch(fakeFetch, callback) {
  const original = globalThis.fetch;
  globalThis.fetch = fakeFetch;
  try {
    await callback();
  } finally {
    globalThis.fetch = original;
  }
}

test('Firestore request uses manual redirects, preserving the bearer token', async () => {
  let outgoing;
  await withMockFetch(async (url, options) => {
    outgoing = { url: String(url), ...options };
    return Response.json({ fields: { status: { stringValue: 'draft' } } });
  }, async () => {
    const student = await authorizeStudent(env, token, studentId);
    assert.equal(student.fields.status.stringValue, 'draft');
  });
  assert.match(outgoing.url, /\/documents\/students\/ST-2026-0005$/);
  assert.equal(outgoing.redirect, 'manual');
  assert.equal(outgoing.headers.Authorization, 'Bearer ' + token);
});

test('Firestore redirect is refused without following its Location', async () => {
  let requests = 0;
  await withMockFetch(async () => {
    requests += 1;
    return new Response(null, { status: 302, headers: {
      Location: 'https://unexpected.example/files',
    } });
  }, async () => {
    await assert.rejects(
      () => authorizeStudent(env, token, studentId),
      (error) => error.status === 502 && error.code === 'FIRESTORE_REDIRECT_BLOCKED',
    );
  });
  assert.equal(requests, 1);
});

test('network failure remains distinct from permission rejection', async () => {
  await withMockFetch(async () => {
    throw new TypeError('Network unavailable in mock');
  }, async () => {
    await assert.rejects(
      () => authorizeStudent(env, token, studentId),
      (error) => error.status === 502 && error.code === 'FIRESTORE_REQUEST_FAILED',
    );
  });
});

test('403 is reported as student access denied', async () => {
  await withMockFetch(async () => new Response(null, { status: 403 }), async () => {
    await assert.rejects(
      () => authorizeStudent(env, token, studentId),
      (error) => error.status === 403 && error.code === 'STUDENT_ACCESS_DENIED',
    );
  });
});

test('missing student draft is clearly reported', async () => {
  await withMockFetch(async () => new Response(null, { status: 404 }), async () => {
    await assert.rejects(
      () => authorizeStudent(env, token, studentId),
      (error) => error.status === 404 && error.code === 'STUDENT_NOT_FOUND',
    );
  });
});


test('parent authorization uses Firestore rules and checks the exact referenced file',async()=>{
  const path='student-documents/ST-2026-0005/other/11111111-1111-1111-1111-111111111111.pdf';
  await withMockFetch(async(url,options)=>{
    assert.match(String(url),/\/documents\/parent_documents\/ST-2026-0005$/);
    assert.equal(options.redirect,'manual');
    assert.equal(options.headers.Authorization,'Bearer '+token);
    return Response.json({fields:{attachments:{mapValue:{fields:{one:{mapValue:{fields:{path:{stringValue:path}}}}}}}}});
  },()=>authorizeParentFile(env,token,path));
  await withMockFetch(async()=>Response.json({fields:{}}),async()=>{
    await assert.rejects(()=>authorizeParentFile(env,token,path),e=>e.status===403);
  });
  await withMockFetch(async()=>new Response(null,{status:403}),async()=>{
    await assert.rejects(()=>authorizeParentFile(env,token,path),e=>e.status===403);
  });
  await withMockFetch(async()=>new Response(null,{status:302,headers:{Location:'https://unexpected.example'}}),async()=>{
    await assert.rejects(()=>authorizeParentFile(env,token,path),e=>e.status===502);
  });
});

test('photo-only authorization falls back to scoped directory and rejects other student files',async()=>{
  const path='student-photos/ST-2026-0005/11111111-1111-1111-1111-111111111111.webp';
  await withMockFetch(async(url)=>String(url).includes('/documents/students/')?
    new Response(null,{status:403}):Response.json({fields:{photoPath:{stringValue:path}}}),
    async()=>assert.equal(await authorizeStudentPhoto(env,token,studentId),path));
  await withMockFetch(async()=>Response.json({fields:{photoPath:{stringValue:path.replace(studentId,'ST-2026-0006')}}}),
    async()=>assert.rejects(()=>authorizeStudentPhoto(env,token,studentId),e=>e.status===403));
  await withMockFetch(async()=>new Response(null,{status:403}),
    async()=>assert.rejects(()=>authorizeStudentPhoto(env,token,studentId),e=>e.status===403));
});


test('authorization images are owner-only, bounded to seven slots and version checked',async()=>{
  const owner='tQt6vca2zuagZipvknBwcmSRcrc2',objects=new Map();
  const bucket={
    head:async key=>objects.get(key)||null,
    put:async(key,bytes,options)=>{
      const object={version:'v'+(objects.size+1)+'-'+(objects.get(key)?.version||''),customMetadata:options.customMetadata,body:bytes};
      objects.set(key,object);return object;
    },
    get:async key=>objects.get(key)||null,
    delete:async key=>objects.delete(key),
  };
  const root='https://worker.example/v1/authorization-images';
  const png=Uint8Array.from(Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2FoAAAAASUVORK5CYII=','base64'));
  const invoke=(uid,method,suffix='',body)=>{const url=new URL(root+suffix);
    return authorizationImages(new Request(url,{method,...(body?{body,headers:{'Content-Type':'image/png'}}:{})}),{STUDENT_FILES:bucket},uid,url);};
  for(const role of ['principal','teacher','parent','accountant','anonymous']){
    await assert.rejects(()=>invoke(role,'GET'),e=>e.status===403);
    await assert.rejects(()=>invoke(role,'PUT','/signature/1?name=Example&role=Director',png),e=>e.status===403);
    await assert.rejects(()=>invoke(role,'DELETE','/signature/1'),e=>e.status===403);
  }
  await assert.rejects(()=>invoke(owner,'PUT','/signature/5?name=Example&role=Director',png),e=>e.status===404);
  await assert.rejects(()=>invoke(owner,'PUT','/badge/4?name=Example&role=Director',png),e=>e.status===404);
  await assert.rejects(()=>invoke(owner,'PUT','/signature/1?name=Example&role=School%20seal',png),e=>e.status===400);
  await assert.rejects(()=>invoke(owner,'PUT','/signature/1?name=Example&role=Director',new Uint8Array([1,2,3])),e=>e.status===415);
  for(const kind of ['signature','badge'])for(let slot=1;slot<=(kind==='signature'?4:3);slot++){
    const response=await invoke(owner,'PUT','/'+kind+'/'+slot+'?name=Example&role='+encodeURIComponent(slot===4?'Controller of Examination':'Director'),png);
    assert.equal(response.status,201);
  }
  const list=await (await invoke(owner,'GET')).json();
  assert.equal(list.items.length,7);
  assert.equal(list.items.find(i=>i.kind==='signature'&&i.slot===4).role,'Controller of Examination');
  const first=list.items[0];
  const response=await invoke(owner,'GET','/signature/1?version='+encodeURIComponent(first.version));
  assert.equal(response.headers.get('Cache-Control'),'private, no-store');
  assert.deepEqual(new Uint8Array(await response.arrayBuffer()),png);
  await invoke(owner,'PUT','/signature/1?name=Replacement&role=Principal',png);
  await assert.rejects(()=>invoke(owner,'GET','/signature/1?version='+encodeURIComponent(first.version)),e=>e.status===409);
  assert.equal((await invoke(owner,'DELETE','/signature/1')).status,204);
  assert.equal((await (await invoke(owner,'GET')).json()).items.length,6);
});

test('signature and badge uploads accept 10 MiB and reject any larger request',async()=>{
  const owner='tQt6vca2zuagZipvknBwcmSRcrc2';
  let stored=0;
  const bucket={put:async(key,bytes)=>{stored=bytes.length;return {version:'test-version'};}};
  // Header-valid synthetic payload to exercise the streaming size boundary.
  const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2FoAAAAASUVORK5CYII=','base64');
  const payload=size=>{const bytes=new Uint8Array(size);bytes.set(png);return bytes;};
  const limit=10*1024*1024;
  for(const kind of ['signature','badge']){
    const url=new URL('https://worker.example/v1/authorization-images/'+kind+'/1?name=Example&role=Principal');
    const upload=size=>authorizationImages(new Request(url,{method:'PUT',headers:{'Content-Type':'image/png'},body:payload(size)}),{STUDENT_FILES:bucket},owner,url);
    assert.equal((await upload(limit)).status,201);
    assert.equal(stored,limit);
    await assert.rejects(()=>upload(limit+1),e=>e.status===413);
    assert.equal(stored,limit);
  }
});
