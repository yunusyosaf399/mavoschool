import {fail,OWNER} from './policy.js';

// The current device is already read inside the registration transaction.
// A recent identical registration needs no additional document write.
export function noticeRegistrationCurrent(old,uid,now=Date.now()){
  const d=old?.data,age=now-Date.parse(d?.updatedAt);
  return d?.uid===uid&&d.callChannel==='school_calls'&&d.callFullscreen===false&&d.notificationVersion===1&&age>=0&&age<12*3600000;
}

export async function registerParentNoticeDevice(db,uid,b){
  const token=b.token;
  if(typeof token!=='string'||!/^[A-Za-z0-9_.:-]{20,512}$/.test(token))fail(400,'Invalid notification device.');
  return db.transaction(async tx=>{
    const account=await db.get('users/'+uid,tx);
    const u=account?.data;
    if(u?.role!=='parent'||u.active!==true||u.removed===true)fail(403,'Active parent account required.');
    // Owner/principal and messaging-enabled parents still register through the
    // existing client rules. This fallback does not enable message/call access.
    if(u.permissions?.messages!==false)fail(409,'Use the standard device registration.');
    const path='push_devices/'+token,old=await db.get(path,tx);
    if(noticeRegistrationCurrent(old,uid))return {writes:[],result:{registered:true}};
    return {writes:[db.write(path,{uid,callChannel:'school_calls',callFullscreen:false,notificationVersion:1},old?.version,null,['updatedAt'])],result:{registered:true}};
  });
}

export async function registerSchoolNoticeDevice(db,uid,b){
  const token=b.token;
  if(typeof token!=='string'||!/^[A-Za-z0-9_.:-]{21,512}$/.test(token))fail(400,'Invalid notification device.');
  return db.transaction(async tx=>{
    const u=(await db.get('users/'+uid,tx))?.data;
    const roles=['owner','parent','principal','teacher','examiner','accountant','clerk','canteen_seller','inventory_manager','it_admin'];
    if(!u||u.active!==true||u.removed===true||!roles.includes(u.role)||(u.role==='owner')!==(uid===OWNER))fail(403,'Active school account required.');
    if(u.role==='it_admin'&&!['development','production'].includes((await db.get('school_admin_control/mode',tx))?.data?.mode))fail(403,'IT access is disabled.');
    if(u.permissions?.messages!==false)fail(409,'Use the standard device registration.');
    const path='push_devices/'+token,old=await db.get(path,tx);
    if(noticeRegistrationCurrent(old,uid))return {writes:[],result:{registered:true}};
    return {writes:[db.write(path,{uid,callChannel:'school_calls',callFullscreen:false,notificationVersion:1},old?.version,null,['updatedAt'])],result:{registered:true}};
  });
}
