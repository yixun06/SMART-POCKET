"use strict";

// ABSOLUTE DEMO GATE: no production credentials, deployment or cloud calls.
const project = "demo-smart-pocket";
const {onCall, HttpsError} = require("firebase-functions/v2/https");
const {initializeApp} = require("firebase-admin/app");
const {getFirestore, Timestamp, FieldValue} = require("firebase-admin/firestore");
const {createHash} = require("node:crypto");
let db;
function demoDB(){
if (process.env.FUNCTIONS_EMULATOR !== "true" ||
    process.env.GCLOUD_PROJECT !== project ||
    process.env.FIRESTORE_EMULATOR_HOST !== "127.0.0.1:8080" ||
    process.env.FIREBASE_AUTH_EMULATOR_HOST !== "127.0.0.1:9099") {
  throw new Error("Emulator-only contract proof");
}

  if(!db)db=getFirestore(initializeApp({projectId:project}));
  return db;
}
const cap = 100_000_000_000;

function fail(code = "invalid-argument", name = "invalid") { throw new HttpsError(code, name); }
function isID(x) { return typeof x==="string" && Buffer.byteLength(x)>0 && Buffer.byteLength(x)<=512 && !x.includes("/") && x!=="." && x!==".."; }
function exact(obj, keys) { return obj!==null && typeof obj==="object" && !Array.isArray(obj) &&
  Object.keys(obj).length===keys.length && keys.every(k=>Object.hasOwn(obj,k)); }
function minor(value) {
  if(typeof value!=="number" || !Number.isFinite(value) || Math.abs(value*100-Math.round(value*100)) >= 0.00001 || Math.abs(value*100)>cap)fail();
  return Math.round(value*100);
}
function posting(value) {
  if(!exact(value,["kind","amount","account","target","category","eventMillis","note","allocations"])||
      !Number.isSafeInteger(value.amount)||value.amount<=0||value.amount>cap||
      !isID(value.account)||!isID(value.category)||!Number.isSafeInteger(value.eventMillis)||
      value.eventMillis<=0||value.eventMillis>253402300799999||typeof value.note!=="string"||
      Buffer.byteLength(value.note)>512||value.allocations===null||typeof value.allocations!=="object"||Array.isArray(value.allocations))fail();
  const split=Object.entries(value.allocations);
  let effect=new Map();
  if(value.kind==="transfer"){
    if(!isID(value.target)||value.target===value.account||value.category!=="transfer"||split.length)fail();
    effect.set(value.account,-value.amount);effect.set(value.target,value.amount);
  } else {
    if(!["expense","income"].includes(value.kind)||value.target!==null||split.length>10)fail();
    const allocations=split.length?split:[[value.account,value.amount]];
    if(!allocations.some(([k])=>k===value.account)||allocations.some(([k,v])=>!isID(k)||!Number.isSafeInteger(v)||v<=0||v>cap)||
       allocations.reduce((n,[,v])=>n+v,0)!==value.amount)fail();
    for(const [k,v] of allocations)effect.set(k,value.kind==="income"?v:-v);
  }
  return effect;
}
function validate(body, uid) {
  if(!exact(body,["owner","operation","transaction","expected","desired"])||body.owner!==uid)fail("permission-denied","ownerMismatch");
  if(!isID(body.operation)||!isID(body.transaction)||(!body.expected&&!body.desired))fail();
  if(body.expected!==null){
    if(!exact(body.expected,["revision","posting"])||!isID(body.expected.revision))fail();
    posting(body.expected.posting);
  }
  if(body.desired!==null)posting(body.desired);
}
function encodeCommand(r) {
  const output=[];
  function field(x){if(x===null){output.push(Buffer.from("-1:"));return;}const b=Buffer.from(String(x),"utf8");output.push(Buffer.from(b.length+":"),b);}
  function post(p){if(p===null){field(null);return;}for(const k of ["kind","amount","account","target","category","eventMillis","note"])field(p[k]);
    const keys=Object.keys(p.allocations).sort((a,b)=>Buffer.compare(Buffer.from(a),Buffer.from(b)));field(keys.length);
    for(const k of keys){field(k);field(p.allocations[k]);}}
  field("v1");field(r.owner);field(r.operation);field(r.transaction);field(r.expected?.revision??null);
  post(r.expected?.posting??null);post(r.desired);
  return Buffer.concat(output);
}
function recordFrom(snap, r) {
  if(!snap.exists)return null;
  const d=snap.data();
  if(d._id!==r.transaction||d.user_id!==r.owner||!isID(d.command_revision)||typeof d.note!=="string"||
      !(d.datetime instanceof Timestamp)||d.datetime.nanoseconds%1000000!==0)fail("failed-precondition","legacyOrStale");
  function split(raw){if(raw==null)return {};if(typeof raw!=="object"||Array.isArray(raw))fail();return Object.fromEntries(Object.entries(raw).map(([k,v])=>[k,minor(v)]));}
  const a=split(d.splits), b=split(d.split_details);
  if(Object.keys(a).length!==Object.keys(b).length||Object.entries(a).some(([k,v])=>b[k]!==v))fail("failed-precondition","splitConflict");
  const p={kind:d.type,amount:minor(d.amount),account:d.account_id,target:d.to_account_id??null,category:d.category_id,
    eventMillis:d.datetime.toMillis(),note:d.note,allocations:a};
  posting(p);return {revision:d.command_revision,posting:p};
}
function recordEquals(a,b,r) {
  if(a===null||b===null)return a===b;
  const make=expected=>({owner:r.owner,operation:r.operation,transaction:r.transaction,expected,desired:null});
  return encodeCommand(make(a)).equals(encodeCommand(make(b)));
}
exports.submitLedgerCommand = onCall({region:"us-central1", maxInstances:1, minInstances:0},async request=>{
  const database=demoDB();
  if(!request.auth?.uid || !isID(request.auth.uid)) fail("unauthenticated","authRequired");
  const uid=request.auth.uid, r=request.data;
  if(!r||Buffer.byteLength(JSON.stringify(r))>24_000)fail();
  validate(r,uid);
  const digest=createHash("sha256").update(encodeCommand(r)).digest("hex");
  const root=database.collection("users").doc(uid), accounts=root.collection("accounts");
  const row=root.collection("transactions").doc(r.transaction);
  const receipt=root.collection("ledger_command_receipts").doc(r.operation);
  return await database.runTransaction(async tx=>{
    const rec=await tx.get(receipt);
    if(rec.exists){
      const d=rec.data();
      if(d.owner!==uid||d.transaction_id!==r.transaction||d.digest!==digest)fail("failed-precondition","operationConflict");
      return {replay:true};
    }
    const existing=await tx.get(row), current=recordFrom(existing,r);
    if(!recordEquals(current,r.expected,r))fail("failed-precondition","staleRevision");
    const old=current?posting(current.posting):new Map(), next=r.desired?posting(r.desired):new Map();
    if(r.desired&&r.desired.kind!=="transfer"){
      const d=(await tx.get(root.collection("categories").doc(r.desired.category))).data();
      if(!d||d.user_id!==uid||d.type!==r.desired.kind)fail("failed-precondition","categoryMismatch");
    }
    const updates=new Map();
    for(const id of new Set([...old.keys(),...next.keys()])){
      const snap=await tx.get(accounts.doc(id));
      const d=snap.data();
      if(!d||d.user_id!==uid||d.type==="investment")fail("failed-precondition","accountMismatch");
      const balance=minor(d.balance)+(next.get(id)||0)-(old.get(id)||0);
      if(balance<0||balance>cap)fail("failed-precondition","invalidBalance");
      updates.set(id,balance);
    }
    // All SDK reads above, writes below. No partial write on any failure.
    for(const [id,value] of updates)tx.update(accounts.doc(id),{balance:value/100,updated_at:FieldValue.serverTimestamp()});
    if(r.desired){
      const p=r.desired,splits=Object.fromEntries(Object.entries(p.allocations).map(([k,v])=>[k,v/100]));
      const doc={_id:r.transaction,user_id:uid,command_revision:r.operation,account_id:p.account,
        category_id:p.category,type:p.kind,amount:p.amount/100,note:p.note,datetime:Timestamp.fromMillis(p.eventMillis),updated_at:FieldValue.serverTimestamp()};
      if(existing.exists){
        doc.to_account_id=p.target??FieldValue.delete();
        doc.splits=Object.keys(splits).length?splits:FieldValue.delete();
        doc.split_details=Object.keys(splits).length?splits:FieldValue.delete();
        tx.update(row,doc);
      }else{
        if(p.target!==null)doc.to_account_id=p.target;
        if(Object.keys(splits).length){doc.splits=splits;doc.split_details=splits;}
        doc.created_at=FieldValue.serverTimestamp();doc.source="manual";tx.create(row,doc);
      }
    }else tx.delete(row);
    tx.create(receipt,{version:1,owner:uid,transaction_id:r.transaction,digest,created_at:FieldValue.serverTimestamp()});
    return {replay:false};
  });
});
