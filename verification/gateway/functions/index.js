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

const {allocateReviewed}=require("./reviewed_allocation");
const virtualPoolTags=Object.freeze({virtual_daily_use_wallet:"daily_use",virtual_savings_pool:"savings",virtual_investment_pool:"investment",
  lazy_daily_use_primary:"daily_use",lazy_savings_primary:"savings",lazy_investment_primary:"investment"});
function poolTagOf(id){return Object.hasOwn(virtualPoolTags,id)?virtualPoolTags[id]:null;}
function investmentAccount(a){return String(a.type??"").toLowerCase()==="investment"||String(a.kind??"").toLowerCase()==="investment";}
async function readLedgerScope(tx,root,uid){
  const snap=await tx.get(root.collection("accounts").limit(1001));
  if(snap.size>1000)fail("failed-precondition","boundedAccountReview");
  const real=new Map(), legacy=new Map();
  for(const doc of snap.docs){
    const d=doc.data(), id=doc.id;
    if(d.user_id!==uid||(d._id!=null&&d._id!==id))fail("failed-precondition","accountIdentityReview");
    const b=minor(d.balance);
    if(b<0)fail("failed-precondition","negativeBalanceReview");
    if(d.archived===true&&b!==0)fail("failed-precondition","archivedFundedReview");
    const pool=poolTagOf(id);
    if(pool){
      if(typeof d.tag!=="string"||d.tag.trim().toLowerCase()!==pool)
        fail("failed-precondition","legacyAccountReview");
      legacy.set(id,{d,b,doc});
    }else{
      if(id.startsWith("virtual_")||id.startsWith("lazy_")||d.is_virtual===true)
        fail("failed-precondition","legacyAccountReview");
      real.set(id,{d,b,doc});
    }
  }
  if(real.size>0&&[...legacy.values()].some(a=>a.b!==0))
    fail("failed-precondition","mixedLedgerReview");
  // With actual detailed accounts, a zero-balance virtual pool is only a
  // routing sentinel. Pure standalone legacy accounts remain actual entities
  // (including their old lazy_ or migrated virtual_ IDs); never merge/delete.
  const mode=real.size>0||legacy.size===0?"detailed":"reviewedStandalone";
  return {mode,entities:mode==="detailed"?real:legacy,ignoredRouting:mode==="detailed"?legacy:new Map()};
}
function accountEntity(scope,id,allowArchived=false){
  const row=scope.entities.get(id);
  if(!row)fail("failed-precondition","routingOrMissingAccount");
  if(row.d.archived===true&&!allowArchived)fail("failed-precondition","accountArchived");
  return row;
}
function permitsInvestment(post,id){
  return post==null||post.kind==="transfer"&&post.target===id;
}
function validatePostingAccount(row,id,old,next){
  if(!investmentAccount(row.d))return;
  // Existing UI excludes investment from ordinary source selection, but
  // allows transfer into investment. Inverting an already-valid transfer
  // as an explicit edit/delete is a correction, not a new redemption.
  if((old&&posting(old).has(id)&&!permitsInvestment(old,id))||
     (next&&posting(next).has(id)&&!permitsInvestment(next,id)))
    fail("failed-precondition","investmentSourceNotAllowed");
}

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
      if(!d||d.user_id!==uid||d.type!==r.desired.kind||(d.archived===true&&current?.posting.category!==r.desired.category))fail("failed-precondition","categoryMismatch");
    }
    const updates=new Map(),scope=await readLedgerScope(tx,root,uid);
    for(const id of new Set([...old.keys(),...next.keys()])){
      const row=accountEntity(scope,id);
      validatePostingAccount(row,id,current?.posting??null,r.desired);
      const balance=row.b+(next.get(id)||0)-(old.get(id)||0);
      if(balance<0||balance>cap)fail("failed-precondition","invalidBalance");
      updates.set(id,balance);
    }
    // All SDK reads above, writes below. No partial write on any failure.
    for(const [id,value] of updates)tx.update(accounts.doc(id),{balance:value/100,balance_revision:r.operation,updated_at:FieldValue.serverTimestamp()});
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

 // Maintenance and balance commands use a disjoint, domain-separated digest, but
 // the same immutable user operation receipt namespace. Existing operation IDs
 // cannot be reused across command families.
 function gateCommand(request, keys) {
   const database=demoDB(), uid=request.auth?.uid, r=request.data;
   if(!isID(uid)) fail("unauthenticated","authRequired");
   if(!exact(r,keys)||Buffer.byteLength(JSON.stringify(r))>24000||r.owner!==uid||!isID(r.operation))
     fail("invalid-argument","invalidCommand");
   return {database,uid,r,root:database.collection("users").doc(uid)};
 }
 function digestFor(family,values) {
   return createHash("sha256").update(JSON.stringify([family, ...values])).digest("hex");
 }
 async function checkedReceipt(tx,ref,uid,family,digest) {
   const receipt=await tx.get(ref);
   if(!receipt.exists)return null;
   const d=receipt.data();
   if(d.owner!==uid||d.family!==family||d.digest!==digest)fail("failed-precondition","operationConflict");
   return {replay:true,affected:d.affected??0};
 }
 function writeReceipt(tx,ref,uid,family,digest,affected=0) {
   tx.create(ref,{version:1,owner:uid,family,digest,affected,created_at:FieldValue.serverTimestamp()});
 }
 function ownRecord(snap,uid,kind) {
   const d=snap.data();
   if(!d||d.user_id!==uid||!["income","expense"].includes(d.type)||(kind&&d.type!==kind))
     fail("failed-precondition","recordMismatch");
   return d;
 }

 // Linked category records are never deleted. A small reassign is atomic; large
 // moves are refused before any writes until a separately reviewed maintenance
 // batch workflow has durable progress and no concurrent category writers.
 exports.submitCategoryCommand=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
   const {database,uid,root,r}=gateCommand(request,["owner","operation","category","action","target"]);
   if(!isID(r.category)||!["archive","deleteUnused","reassign"].includes(r.action)||
      (r.action==="reassign"?(!isID(r.target)||r.target===r.category):r.target!==null))fail();
   const digest=digestFor("category-v1",[uid,r.operation,r.category,r.action,r.target]);
   const receipt=root.collection("ledger_command_receipts").doc(r.operation), cats=root.collection("categories");
   return database.runTransaction(async tx=>{
     const replay=await checkedReceipt(tx,receipt,uid,"category-v1",digest);if(replay)return replay;
     const source=await tx.get(cats.doc(r.category)), old=ownRecord(source,uid);
     if(r.action==="archive"){
       tx.update(source.ref,{archived:true,mutation_revision:r.operation,updated_at:FieldValue.serverTimestamp()});
       writeReceipt(tx,receipt,uid,"category-v1",digest);
       return {replay:false,affected:0};
     }
     if(r.action==="reassign"){
       const target=ownRecord(await tx.get(cats.doc(r.target)),uid,old.type);
       if(target.archived===true)fail("failed-precondition","targetArchived");
     }
     const queries=[["transactions","category_id"],["shortcuts","category_id"],["recurring_plans","categoryId"],
                    ["recurring","category_id"],["recurring","categoryId"]];
     const hits=new Map();
     for(const [collection,field] of queries){
       const docs=await tx.get(root.collection(collection).where(field,"==",r.category).limit(101));
       for(const doc of docs.docs){
         const d=ownRecord(doc,uid,old.type), prior=hits.get(doc.ref.path);
         if(prior){prior.fields.push(field);continue;}
         hits.set(doc.ref.path,{doc,d,fields:[field],collection});
       }
       if(hits.size>100)fail("failed-precondition","boundedMaintenanceRequired");
     }
     if(r.action==="deleteUnused"){
       if(hits.size)fail("failed-precondition","categoryStillInUse");
       tx.delete(source.ref);
     }else{
       for(const {doc,d,fields,collection} of hits.values()){
         const patch={updated_at:FieldValue.serverTimestamp()};
         for(const field of fields)patch[field]=r.target;
         if(collection==="transactions"&&isID(d.command_revision))patch.command_revision=r.operation;
         if(collection==="shortcuts"&&isID(d.mutation_revision))patch.mutation_revision=r.operation;
         tx.update(doc.ref,patch);
       }
       tx.update(source.ref,{archived:true,mutation_revision:r.operation,updated_at:FieldValue.serverTimestamp()});
     }
     writeReceipt(tx,receipt,uid,"category-v1",digest,hits.size);
     return {replay:false,affected:hits.size};
   });
 });

 const minorNonnegative=x=>Number.isSafeInteger(x)&&x>=0&&x<=cap;
 const smallText=(x,n)=>typeof x==="string"&&Buffer.byteLength(x)<=n;
 function accountMeta(x){
   return exact(x,["name","provider","type","isLiquid","accountNumber","tag"])&&
     smallText(x.name,120)&&x.name.trim().length>0&&smallText(x.provider,120)&&
     ["cash","bank","ewallet","investment"].includes(x.type)&&typeof x.isLiquid==="boolean"&&
     smallText(x.accountNumber,80)&&typeof x.tag==="string"&&["daily_use","savings","investment"].includes(x.tag.trim().toLowerCase())&&(x.type!=="investment"||x.tag.trim().toLowerCase()==="investment");
 }
 // Opening creates a new account, never overwrites one. Adjustment and investment
 // valuation must carry the account's reviewed current balance and revision. All
 // trace records retain Flutter's adjustment format, including signed deltas;
 // explicit command_kind identifies the reason without changing that reader schema.
 exports.submitBalanceCommand=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
   const {database,uid,root,r}=gateCommand(request,["owner","operation","account","action","expected","target","metadata","note"]);
   if(!isID(r.account)||!["opening","adjustment","investment"].includes(r.action)||
      !minorNonnegative(r.target)||!smallText(r.note,512)||r.note.trim().length===0)fail();
   if(r.action==="opening"){
     if(r.expected!==null||!accountMeta(r.metadata)||r.account.startsWith("virtual_")||r.account.startsWith("lazy_"))fail();
   }else if(r.metadata!==null||!exact(r.expected,["minor","revision"])||!minorNonnegative(r.expected.minor)||
       !isID(r.expected.revision))fail();
   const m=r.metadata, digest=digestFor("balance-v1",[uid,r.operation,r.account,r.action,
      r.expected?.minor??null,r.expected?.revision??null,r.target,
      m?[m.name,m.provider,m.type,m.isLiquid,m.accountNumber,m.tag]:null,r.note]);
   const receipt=root.collection("ledger_command_receipts").doc(r.operation);
   const account=root.collection("accounts").doc(r.account);
   const traceID="balance_"+createHash("sha256").update(r.operation).digest("hex");
   const row=root.collection("transactions").doc(traceID);
   const pnl=root.collection("investment_pnl_logs").doc(traceID);
   return database.runTransaction(async tx=>{
     const replay=await checkedReceipt(tx,receipt,uid,"balance-v1",digest);if(replay)return replay;
     const a=await tx.get(account), trace=await tx.get(row), profit=await tx.get(pnl),scope=await readLedgerScope(tx,root,uid);
     if(trace.exists||profit.exists)fail("failed-precondition","traceConflict");
     let prior=0, investment=false, name;
     if(r.action==="opening"){
       if(a.exists)fail("failed-precondition","accountExists");
       if(scope.mode==="reviewedStandalone")fail("failed-precondition","standaloneMigrationReview");
       investment=m.type==="investment";name=m.name.trim();
     }else{
       const d=accountEntity(scope,r.account).d;
       if(!d||d.user_id!==uid||d.balance_revision!==r.expected.revision||minor(d.balance)!==r.expected.minor)
         fail("failed-precondition","staleBalance");
       prior=minor(d.balance);investment=d.type==="investment"||d.kind==="investment";name=d.name||"Investment";
       if((r.action==="investment")!==investment)fail("failed-precondition","wrongAccountKind");
     }
     const change=r.target-prior, now=FieldValue.serverTimestamp();
     if(r.action==="opening"){
       tx.create(account,{_id:r.account,user_id:uid,name,provider:m.provider.trim(),type:m.type,
         kind:investment?"investment":"standard",balance:r.target/100,balance_revision:r.operation,
         is_liquid:investment?false:m.isLiquid,account_number:m.accountNumber,tag:m.tag.trim().toLowerCase(),created_at:now,updated_at:now});
     }else tx.update(account,{balance:r.target/100,balance_revision:r.operation,updated_at:now});
     // Record the explicit opening even if zero, and explicit nonzero corrections.
     if(change!==0||r.action==="opening"){
       tx.create(row,{_id:traceID,user_id:uid,account_id:r.account,category_id:"adjustment",type:"adjustment",
         amount:change/100,note:r.note,source:"manual_correction",command_kind:r.action,
         command_revision:r.operation,splits:{[r.account]:change/100},split_details:{[r.account]:change/100},
         datetime:now,created_at:now,updated_at:now});
     }
     if(r.action==="investment"&&change!==0){
       tx.create(pnl,{_id:traceID,user_id:uid,account_id:r.account,account_name:name,
         old_balance:prior/100,new_balance:r.target/100,diff:Math.abs(change)/100,
         pnl_type:change>0?"profit":"loss",note:r.note,created_at:now,updated_at:now});
     }
     writeReceipt(tx,receipt,uid,"balance-v1",digest,change!==0?1:0);
     return {replay:false,affected:change!==0?1:0};
   });
 });
 function metadataExisting(snap,uid,expected) {
   if(expected===null){if(snap.exists)fail("failed-precondition","recordExists");return;}
   const d=snap.data();
   if(!d||d.user_id!==uid||d.mutation_revision!==expected)fail("failed-precondition","staleMetadata");
 }
 // Category metadata is not a generic map patch. A category's expense/income
 // type is immutable after creation, so historic transactions retain meaning.
 // Legacy records lacking a reviewed mutation revision cannot be overwritten.
 exports.submitCategoryMetadata=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
   const {database,uid,root,r}=gateCommand(request,["owner","operation","category","expected","desired"]);
   const p=r.desired;
   if(!isID(r.category)||!(r.expected===null||isID(r.expected))||
      !exact(p,["name","type","icon"])||!smallText(p.name,120)||!p.name.trim()||
      !["income","expense"].includes(p.type)||!(p.icon===null||smallText(p.icon,120)))fail();
   const digest=digestFor("category-metadata-v1",[uid,r.operation,r.category,r.expected,p.name,p.type,p.icon]);
   const ref=root.collection("categories").doc(r.category), receipt=root.collection("ledger_command_receipts").doc(r.operation);
   return database.runTransaction(async tx=>{
     const replay=await checkedReceipt(tx,receipt,uid,"category-metadata-v1",digest);if(replay)return replay;
     const snap=await tx.get(ref);metadataExisting(snap,uid,r.expected);
     if(snap.exists){const d=ownRecord(snap,uid,p.type);if(d.archived===true||d._id!==r.category)fail("failed-precondition","categoryReview");}
     const patch={name:p.name.trim(),type:p.type,icon:p.icon,mutation_revision:r.operation,updated_at:FieldValue.serverTimestamp()};
     if(snap.exists)tx.update(ref,patch);
     else tx.create(ref,{...patch,_id:r.category,user_id:uid,archived:false,created_at:FieldValue.serverTimestamp()});
     writeReceipt(tx,receipt,uid,"category-metadata-v1",digest,1);return {replay:false,affected:1};
   });
 });
 // Budget is independent of the ledger: strictly month/amount only, no account
 // or transaction writes. Existing legacy records without reviewed revisions
 // cannot be overwritten; the rollout must establish a baseline.
 exports.submitBudgetCommand=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
   const {database,uid,root,r}=gateCommand(request,["owner","operation","month","action","expected","amount"]);
   if(typeof r.month!=="string"||!/^[1-9][0-9]{3}-(0[1-9]|1[0-2])$/.test(r.month)||
     !["upsert","delete"].includes(r.action)||!(r.expected===null||isID(r.expected))||
     (r.action==="delete"?(r.amount!==null||r.expected===null):!minorNonnegative(r.amount)))fail();
   const digest=digestFor("budget-v1",[uid,r.operation,r.month,r.action,r.expected,r.amount]);
   const receipt=root.collection("ledger_command_receipts").doc(r.operation), ref=root.collection("budgets").doc(r.month);
   return database.runTransaction(async tx=>{
     const replay=await checkedReceipt(tx,receipt,uid,"budget-v1",digest);if(replay)return replay;
     const old=await tx.get(ref);metadataExisting(old,uid,r.expected);
     if(r.action==="delete")tx.delete(ref);
     else{
       const payload={_id:r.month,user_id:uid,month:r.month,amount:r.amount/100,
         mutation_revision:r.operation,updated_at:FieldValue.serverTimestamp()};
       if(!old.exists){payload.created_at=FieldValue.serverTimestamp();tx.create(ref,payload);}
       else tx.update(ref,payload);
     }
     writeReceipt(tx,receipt,uid,"budget-v1",digest,1);return {replay:false,affected:1};
   });
 });
 // Shortcuts describe a future action, they never post it. Validate references
 // on the server, preserve current Flutter field names, and do not accept generic
 // map patches or arbitrary balance/amount changes on ledger records.
 const shortcutKeys=["label","category","amount","type","useDefault","defaultAccount","poolTag","detailedAccount","reconfirm","icon"];
 function shortcutPayload(x) {
   return exact(x,shortcutKeys)&&smallText(x.label,120)&&x.label.trim().length>0&&isID(x.category)&&
     minorNonnegative(x.amount)&&x.amount>0&&["expense","income"].includes(x.type)&&
     typeof x.useDefault==="boolean"&&typeof x.reconfirm==="boolean"&&
     (x.defaultAccount===null||isID(x.defaultAccount))&&(x.detailedAccount===null||isID(x.detailedAccount))&&
     (x.poolTag===null||["daily_use","savings","investment"].includes(String(x.poolTag).trim().toLowerCase()))&&(x.icon===null||smallText(x.icon,80));
 }
 exports.submitShortcutCommand=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
   const {database,uid,root,r}=gateCommand(request,["owner","operation","shortcut","action","expected","desired"]);
   if(!isID(r.shortcut)||!["upsert","delete"].includes(r.action)||!(r.expected===null||isID(r.expected))||
      (r.action==="delete"?(r.desired!==null||r.expected===null):!shortcutPayload(r.desired)))fail();
   const x=r.desired,digest=digestFor("shortcut-v1",[uid,r.operation,r.shortcut,r.action,r.expected,
     x?shortcutKeys.map(k=>x[k]):null]);
   const receipt=root.collection("ledger_command_receipts").doc(r.operation), ref=root.collection("shortcuts").doc(r.shortcut);
   return database.runTransaction(async tx=>{
     const replay=await checkedReceipt(tx,receipt,uid,"shortcut-v1",digest);if(replay)return replay;
     const old=await tx.get(ref);metadataExisting(old,uid,r.expected);
     if(r.action==="delete")tx.delete(ref);
     else{
       const cat=ownRecord(await tx.get(root.collection("categories").doc(x.category)),uid,x.type);
       if(cat.archived===true)fail("failed-precondition","targetArchived");
       const scope=await readLedgerScope(tx,root,uid), routed=poolTagOf(x.defaultAccount),
         explicitPool=x.poolTag===null?null:x.poolTag.trim().toLowerCase();
       if(routed&&explicitPool&&routed!==explicitPool)fail("failed-precondition","shortcutPoolMismatch");
       for(const id of new Set([x.defaultAccount,x.detailedAccount].filter(Boolean))){
         if(poolTagOf(id)&&id===x.defaultAccount)continue; // routing only, no debit
         if(poolTagOf(id)&&scope.mode==="detailed"&&id===x.detailedAccount)continue; // legacy sentinel requires reconfirm
         const a=accountEntity(scope,id).d;
         if(a.archived===true||investmentAccount(a))fail("failed-precondition","shortcutAccountMismatch");
       }
       const body={_id:r.shortcut,user_id:uid,label:x.label.trim(),category_id:x.category,amount:x.amount/100,
         type:x.type,use_default_account:x.useDefault,default_account_id:x.defaultAccount,
         default_pool_tag:explicitPool??routed,detailed_default_account_id:x.detailedAccount,
         require_detailed_reconfirm:x.reconfirm||(scope.mode==="detailed"&&poolTagOf(x.detailedAccount)!==null),icon:x.icon,mutation_revision:r.operation,
         updated_at:FieldValue.serverTimestamp()};
       if(!old.exists){body.created_at=FieldValue.serverTimestamp();tx.create(ref,body);}
       else tx.update(ref,body);
     }
     writeReceipt(tx,receipt,uid,"shortcut-v1",digest,1);return {replay:false,affected:1};
   });
 });
const {malaysiaDay,midnight,advance}=require("./recurring_date");
function dayValid(day){try{midnight(day);return true;}catch(_){return false;}}
function planDay(value){
  if(!(value instanceof Timestamp))fail("failed-precondition","unreviewedSchedule");
  const day=malaysiaDay(value.toMillis());
  if(!dayValid(day)||value.toMillis()!==midnight(day)||value.nanoseconds!==0)
    fail("failed-precondition","unreviewedSchedule");
  return day;
}
function stableOccurrence(plan,day){
  return createHash("sha256").update(JSON.stringify(["recurring-v1",plan,day])).digest("hex");
}
function checkPlan(snap,uid,version){
  const d=snap.data();
  if(!d||d.user_id!==uid||d.gateway_recurrence_reviewed!==true)
    fail("failed-precondition","legacyPlanReview");
  if(d.version!==version||!Number.isSafeInteger(version)||version<1)
    fail("failed-precondition","scheduleChanged");
  if(d.last_completed_day!=null&&!dayValid(d.last_completed_day))fail("failed-precondition","unreviewedSchedule");
  if(d.legacy_reviewed_through_day!=null&&!dayValid(d.legacy_reviewed_through_day))fail("failed-precondition","unreviewedSchedule");
  return d;
}
function planPosting(d,day){
  const note=typeof d.note==="string"&&d.note.trim()?d.note:d.label;
  const p={kind:d.type,amount:minor(d.amount),account:d.accountId,target:d.type==="transfer"?d.toAccountId:null,
    category:d.type==="transfer"?"transfer":d.categoryId,eventMillis:midnight(day),note,allocations:{}};
  posting(p);return p;
}
async function olderExecutionGuard(tx,root,plan,day){
  // Old receipts used planId+date+version, and are separate from the old
  // ledger writes. Even a failed or partial execution may have posted.
  // Reviewed baseline is required, and same-day legacy records are never
  // automatically converted into a new receipt or re-executed.
  const docs=await tx.get(root.collection("recurring_executions").where("planId","==",plan)
      .where("date",">=",Timestamp.fromMillis(midnight(day)))
      .where("date","<",Timestamp.fromMillis(midnight(day)+86400000)).limit(101));
  if(docs.docs.some(d=>d.data().gateway_occurrence!==true)||docs.size>100)
    fail("failed-precondition","legacyExecutionReview");
}
// Server derives the logical occurrence from planId + Malaysia business date.
// Version is only the expected revision. No client-supplied clock or amount.
exports.submitRecurringOccurrence=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
  const {database,uid,root,r}=gateCommand(request,["owner","operation","plan","version","businessDay"]);
  if(!isID(r.plan)||!dayValid(r.businessDay)||!Number.isSafeInteger(r.version)||r.version<1)fail();
  const day=r.businessDay, key=stableOccurrence(r.plan,day), id="recurring_"+key;
  if(r.operation!==id)fail("invalid-argument","stableOccurrenceRequired");
  const receipt=root.collection("ledger_command_receipts").doc(id);
  const plan=root.collection("recurring_plans").doc(r.plan);
  const row=root.collection("transactions").doc(id), exec=root.collection("recurring_executions").doc(id);
  return database.runTransaction(async tx=>{
    const oldReceipt=await tx.get(receipt);
    if(oldReceipt.exists){
      const d=oldReceipt.data();
      if(d.owner!==uid||d.family!=="recurring-v1"||d.plan_id!==r.plan||d.business_day!==day)
        fail("failed-precondition","operationConflict");
      // A successful occurrence replays even after schedule version changed.
      return {replay:true,affected:1};
    }
    const snap=await tx.get(plan), d=checkPlan(snap,uid,r.version);
    const existing=await tx.get(row), executed=await tx.get(exec);
    if(existing.exists||executed.exists)fail("failed-precondition","legacyExecutionReview");
    const today=malaysiaDay(Date.now()), start=planDay(d.startDate), end=planDay(d.endDate), due=planDay(d.nextRunAt);
    if(d.active!==true||day!==due||day>today||day<start||day>end||
       (d.last_completed_day!=null&&day<=d.last_completed_day)||
       (d.legacy_reviewed_through_day!=null&&day<=d.legacy_reviewed_through_day))
      fail("failed-precondition","notDueOrAlreadyProcessed");
    if(!Number.isSafeInteger(d.intervalDays)||d.intervalDays<1||d.intervalDays>36500)fail();
    await olderExecutionGuard(tx,root,r.plan,day);
    const p=planPosting(d,day), effect=posting(p);
    if(p.kind!=="transfer"){
      const cat=ownRecord(await tx.get(root.collection("categories").doc(p.category)),uid,p.kind);
      if(cat.archived===true)fail("failed-precondition","categoryArchived");
    }
    const updates=new Map(),accounts=root.collection("accounts"),scope=await readLedgerScope(tx,root,uid);
    for(const [account,delta] of effect){
      const row=accountEntity(scope,account);
      validatePostingAccount(row,account,null,p);
      const next=row.b+delta;
      if(next<0||next>cap)fail("failed-precondition","invalidBalance");
      updates.set(account,next);
    }
    const nextDay=advance(day,d.intervalDays), now=FieldValue.serverTimestamp();
    for(const [account,value] of updates)tx.update(accounts.doc(account),{balance:value/100,balance_revision:id,updated_at:now});
    const data={_id:id,user_id:uid,account_id:p.account,category_id:p.category,type:p.kind,amount:p.amount/100,
      note:p.note,source:"recurring",command_revision:id,datetime:Timestamp.fromMillis(midnight(day)),created_at:now,updated_at:now};
    if(p.target!==null)data.to_account_id=p.target;
    tx.create(row,data);
    tx.create(exec,{id,planId:r.plan,date:Timestamp.fromMillis(midnight(day)),status:"success",error:null,
      gateway_occurrence:true,business_day:day,schedule_version:r.version,lastTriedAt:now,createdAt:now});
    tx.update(plan,{nextRunAt:Timestamp.fromMillis(midnight(nextDay)),active:nextDay<=end,last_completed_day:day,updated_at:now});
    const digest=digestFor("recurring-v1",[uid,r.plan,day,r.version,p.kind,p.amount,p.account,p.target,p.category,p.note]);
    tx.create(receipt,{version:1,owner:uid,family:"recurring-v1",digest,plan_id:r.plan,business_day:day,
      schedule_version:r.version,transaction_id:id,affected:1,created_at:now});
    return {replay:false,affected:1};
  });
});

// An edit never re-runs a completed business day and cannot silently skip an
// overdue, still-pending old occurrence. Large/uncertain legacy schedules must
// be reconciled separately first. Archive/deactivate is not historical deletion.
exports.submitRecurringPlan=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
  const {database,uid,root,r}=gateCommand(request,["owner","operation","plan","expectedVersion","desired"]);
  const p=r.desired, keys=["type","label","amount","account","target","category","note","intervalDays","startDay","endDay","active"];
  if(!isID(r.plan)||!(r.expectedVersion===null||(Number.isSafeInteger(r.expectedVersion)&&r.expectedVersion>=1))||
     !exact(p,keys)||!smallText(p.label,120)||!p.label.trim()||!minorNonnegative(p.amount)||p.amount===0||
     !smallText(p.note,512)||!dayValid(p.startDay)||!dayValid(p.endDay)||p.endDay<p.startDay||
     !Number.isSafeInteger(p.intervalDays)||p.intervalDays<1||p.intervalDays>36500||typeof p.active!=="boolean")fail();
  const template={kind:p.type,amount:p.amount,account:p.account,target:p.type==="transfer"?p.target:null,
    category:p.type==="transfer"?"transfer":p.category,eventMillis:midnight(p.startDay),note:p.note||p.label,allocations:{}};
  if((p.type==="transfer"?p.category!==null:p.target!==null))fail();
  posting(template);
  const digest=digestFor("recurring-plan-v1",[uid,r.operation,r.plan,r.expectedVersion,...keys.map(k=>p[k])]);
  const receipt=root.collection("ledger_command_receipts").doc(r.operation),ref=root.collection("recurring_plans").doc(r.plan);
  return database.runTransaction(async tx=>{
    const replay=await checkedReceipt(tx,receipt,uid,"recurring-plan-v1",digest);if(replay)return replay;
    const snap=await tx.get(ref), today=malaysiaDay(Date.now());
    let old=null, anchor=today;
    if(r.expectedVersion===null){if(snap.exists)fail("failed-precondition","recordExists");}
    else{
      old=checkPlan(snap,uid,r.expectedVersion);
      // No edit that jumps over an unprocessed due day, even if inactive was
      // requested. Explicit reconciliation/skip policy is a separate command.
      if(old.active===true&&planDay(old.nextRunAt)<today&&
        (old.last_completed_day==null||planDay(old.nextRunAt)>old.last_completed_day))
        fail("failed-precondition","pendingOccurrence");
      if(old.last_completed_day!=null&&old.last_completed_day>=anchor)anchor=advance(old.last_completed_day,1);
      if(old.legacy_reviewed_through_day!=null&&old.legacy_reviewed_through_day>=anchor)anchor=advance(old.legacy_reviewed_through_day,1);
    }
    if(p.type!=="transfer"){
      const category=ownRecord(await tx.get(root.collection("categories").doc(template.category)),uid,p.type);
      if(category.archived===true)fail("failed-precondition","categoryArchived");
    }
    const scope=await readLedgerScope(tx,root,uid);
    for(const id of posting(template).keys())
      validatePostingAccount(accountEntity(scope,id),id,null,template);
    let day=p.startDay;
    if(day<anchor)day=advance(day,Math.ceil((midnight(anchor)-midnight(day))/86400000/p.intervalDays)*p.intervalDays);
    const now=FieldValue.serverTimestamp(), version=(r.expectedVersion??0)+1;
    const data={_id:r.plan,user_id:uid,type:p.type,label:p.label.trim(),amount:p.amount/100,accountId:p.account,
      toAccountId:p.target,categoryId:p.category,note:p.note,intervalDays:p.intervalDays,startDate:Timestamp.fromMillis(midnight(p.startDay)),
      endDate:Timestamp.fromMillis(midnight(p.endDay)),nextRunAt:Timestamp.fromMillis(midnight(day)),active:p.active&&day<=p.endDay,
      version,gateway_recurrence_reviewed:true,updated_at:now};
    if(old===null)tx.create(ref,{...data,last_completed_day:null,legacy_reviewed_through_day:null,created_at:now});
    else tx.update(ref,data);
    writeReceipt(tx,receipt,uid,"recurring-plan-v1",digest,1);
    return {replay:false,affected:1};
  });
 });
// Trusted preview and atomic confirmation. The request must supply the exact
// preview, including order, and server recalculates against current owner
// settings and balance snapshots. No auto-reroute or partial allocation.
function lazyInputs(r){
  if(!isID(r.category)||!["expense","income"].includes(r.kind)||!minorNonnegative(r.amount)||r.amount===0||
      typeof r.eventMillis!=="number"||!Number.isSafeInteger(r.eventMillis)||r.eventMillis<=0||r.eventMillis>253402300799999||
      !smallText(r.note,512)||(r.poolTag!==null&&!["daily_use","savings","investment"].includes(String(r.poolTag).trim().toLowerCase())))
    fail();
}
async function computeLazy(tx,root,uid,r){
  const scope=await readLedgerScope(tx,root,uid), cat=ownRecord(await tx.get(root.collection("categories").doc(r.category)),uid,r.kind),
    profile=await tx.get(root);
  if(cat.archived===true)fail("failed-precondition","categoryArchived");
  const rows=[...scope.entities.entries()].filter(([,row])=>row.d.archived!==true).map(([id,row])=>({
    id,documentID:row.doc.id,owner:uid,balanceMinor:row.b,tag:row.d.tag,
    type:String(row.d.type??""),kind:String(row.d.kind??""),primary:row.d.is_primary===true,
    virtual:scope.mode==="reviewedStandalone",createdMillis:row.d.created_at instanceof Timestamp?Math.trunc(row.d.created_at.toMillis()):0,
  }));
  const plan=allocateReviewed({owner:uid,rows,mode:scope.mode,direction:r.kind,amount:r.amount,tag:r.poolTag,
    allowSavingsFallback:profile.data()?.settings?.lazy_allow_savings_fallback===true});
  if(!plan.success)fail("failed-precondition",plan.error);
  return {plan,scope};
}
exports.previewLazyLedger=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
  const {database,uid,root,r}=gateCommand(request,["owner","operation","kind","amount","category","poolTag","note","eventMillis"]);
  lazyInputs(r);
  return database.runTransaction(async tx=>{
    const {plan,scope}=await computeLazy(tx,root,uid,r);
    return {allocation:plan.allocation,deductionOrder:plan.deductionOrder,fallbackWarnings:plan.fallbackWarnings,mode:scope.mode};
  });
});
exports.submitLazyLedger=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
  const {database,uid,root,r}=gateCommand(request,["owner","operation","transaction","kind","amount","category","poolTag","note","eventMillis","preview"]);
  lazyInputs(r);
  const preview=r.preview;
  if(!isID(r.transaction)||!exact(preview,["allocation","deductionOrder","fallbackWarnings","mode"])||
     preview.allocation===null||typeof preview.allocation!=="object"||Array.isArray(preview.allocation)||
     !Array.isArray(preview.deductionOrder)||preview.deductionOrder.length<1||preview.deductionOrder.length>10||
     !preview.deductionOrder.every(isID)||new Set(preview.deductionOrder).size!==preview.deductionOrder.length||
     Object.keys(preview.allocation).length!==preview.deductionOrder.length||
     !preview.deductionOrder.every(id=>minorNonnegative(preview.allocation[id])&&preview.allocation[id]>0)||
     preview.deductionOrder.reduce((n,id)=>n+preview.allocation[id],0)!==r.amount||
     !Array.isArray(preview.fallbackWarnings)||preview.fallbackWarnings.length>1||
     !preview.fallbackWarnings.every(w=>smallText(w,160))||!["detailed","reviewedStandalone"].includes(preview.mode))fail();
  const digest=digestFor("lazy-ledger-v1",[uid,r.operation,r.transaction,r.kind,r.amount,r.category,r.poolTag,r.note,r.eventMillis,
    preview.mode,preview.fallbackWarnings,preview.deductionOrder.map(id=>[id,preview.allocation[id]])]);
  const receipt=root.collection("ledger_command_receipts").doc(r.operation), row=root.collection("transactions").doc(r.transaction);
  return database.runTransaction(async tx=>{
    const replay=await checkedReceipt(tx,receipt,uid,"lazy-ledger-v1",digest);if(replay)return replay;
    const existing=await tx.get(row);
    if(existing.exists)fail("failed-precondition","transactionExists");
    const {plan,scope}=await computeLazy(tx,root,uid,r);
    if(preview.mode!==scope.mode||JSON.stringify(preview.deductionOrder)!==JSON.stringify(plan.deductionOrder)||
       JSON.stringify(preview.fallbackWarnings)!==JSON.stringify(plan.fallbackWarnings)||
       preview.deductionOrder.some(id=>preview.allocation[id]!==plan.allocation[id]))
      fail("failed-precondition","allocationChanged");
    const now=FieldValue.serverTimestamp();
    for(const id of plan.deductionOrder){
      const row=accountEntity(scope,id), next=row.b+(r.kind==="income"?1:-1)*plan.allocation[id];
      if(next<0||next>cap)fail("failed-precondition","invalidBalance");
      tx.update(row.doc.ref,{balance:next/100,balance_revision:r.operation,updated_at:now});
    }
    const data={_id:r.transaction,user_id:uid,account_id:plan.deductionOrder[0],category_id:r.category,type:r.kind,
      amount:r.amount/100,note:r.note,source:"manual",command_revision:r.operation,datetime:Timestamp.fromMillis(r.eventMillis),
      created_at:now,updated_at:now};
    if(plan.deductionOrder.length>1){
      const splits=Object.fromEntries(plan.deductionOrder.map(id=>[id,plan.allocation[id]/100]));
      data.splits=splits;data.split_details=splits;
    }
    tx.create(row,data);
    writeReceipt(tx,receipt,uid,"lazy-ledger-v1",digest,plan.deductionOrder.length);
    return {replay:false,affected:plan.deductionOrder.length};
  });
});

// Existing asset_profiles.total_asset is a derived UI cache, never another
// source of money. Return totals for the authoritative classified entity set,
// with no persistence or extra balance. Mixed/funded legacy accounts require
// Review and never return a deceptively doubled total.
exports.readAssetProjection=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
  const {database,uid,root}=gateCommand(request,["owner","operation"]);
  return database.runTransaction(async tx=>{
    const scope=await readLedgerScope(tx,root,uid);
    let totalMinor=0,liquidMinor=0;
    for(const {d,b} of scope.entities.values()){
      totalMinor+=b;
      if((d.is_liquid??true)===true)liquidMinor+=b;
    }
    if(!Number.isSafeInteger(totalMinor)||!Number.isSafeInteger(liquidMinor))fail("failed-precondition","totalOverflow");
    return {mode:scope.mode,totalMinor,liquidMinor,entityCount:[...scope.entities.values()].filter(row=>row.d.archived!==true).length};
  });
});
function accountReferenced(d,id){
  const ids=["account_id","to_account_id","accountId","toAccountId","default_account_id","detailed_default_account_id",
    "defaultAccountId","detailedDefaultAccountId"];
  if(ids.some(k=>d[k]===id))return true;
  for(const k of ["splits","split_details","splitDetails"]){
    if(d[k]&&typeof d[k]==="object"&&!Array.isArray(d[k])&&Object.hasOwn(d[k],id))return true;
  }
  return false;
}
// Physical delete is exceptional: only zero and proven unused. A bounded
// full reference scan is deliberately conservative; beyond the bound, require
// maintenance review instead of assuming absence. Archives preserve identity.
async function ensureUnusedAccount(tx,root,id){
  const collections=["transactions","shortcuts","recurring","recurring_plans","recurring_executions","investment_pnl_logs"];
  for(const name of collections){
    const docs=await tx.get(root.collection(name).limit(1001));
    if(docs.size>1000)fail("failed-precondition","boundedHistoryReview");
    if(docs.docs.some(doc=>accountReferenced(doc.data(),id)))fail("failed-precondition","accountHasHistory");
  }
}
exports.submitAccountLifecycle=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
  const {database,uid,root,r}=gateCommand(request,["owner","operation","account","action","expectedBalanceRevision"]);
  if(!isID(r.account)||!["archive","deleteUnused"].includes(r.action)||!isID(r.expectedBalanceRevision))fail();
  const digest=digestFor("account-lifecycle-v1",[uid,r.operation,r.account,r.action,r.expectedBalanceRevision]);
  const receipt=root.collection("ledger_command_receipts").doc(r.operation);
  return database.runTransaction(async tx=>{
    const replay=await checkedReceipt(tx,receipt,uid,"account-lifecycle-v1",digest);if(replay)return replay;
    const scope=await readLedgerScope(tx,root,uid), entity=accountEntity(scope,r.account,true);
    const {doc,d,b}=entity;
    if(d.balance_revision!==r.expectedBalanceRevision)fail("failed-precondition","staleBalance");
    if(b!==0)fail("failed-precondition","accountMustBeZero");
    if(r.action==="deleteUnused"){
      if(scope.mode==="reviewedStandalone"||poolTagOf(r.account))fail("failed-precondition","legacyAccountProtected");
      await ensureUnusedAccount(tx,root,r.account);
      tx.delete(doc.ref);
    }else{
      tx.update(doc.ref,{archived:true,archived_at:FieldValue.serverTimestamp(),updated_at:FieldValue.serverTimestamp()});
    }
    writeReceipt(tx,receipt,uid,"account-lifecycle-v1",digest,1);
    return {replay:false,affected:1};
  });
});
const {collections:backupCollections,makeManifest,validateManifest}=require("./backup_manifest");
function encodeBackupValue(x,depth=0){
  if(depth>40)fail("failed-precondition","unsupportedBackupField");
  if(x instanceof Timestamp)return {__ts:x.seconds*1000+Math.floor(x.nanoseconds/1000000),__ns:x.nanoseconds};
  if(x instanceof Date)return {__ts:x.getTime(),__ns:(x.getTime()%1000+1000)%1000*1000000};
  if(x===null||typeof x==="boolean"||typeof x==="string"||(typeof x==="number"&&Number.isFinite(x)))return x;
  if(Array.isArray(x))return x.map(v=>encodeBackupValue(v,depth+1));
  // Preserve arbitrary JSON-like unknown fields, but never silently serialize
  // an unknown SDK type (DocumentReference, GeoPoint, bytes etc) into a different
  // value which could later corrupt a restore.
  if(x&&typeof x==="object"&&(Object.getPrototypeOf(x)===Object.prototype||Object.getPrototypeOf(x)===null))
    return Object.fromEntries(Object.entries(x).map(([k,v])=>[k,encodeBackupValue(v,depth+1)]));
  fail("failed-precondition","unsupportedBackupField");
}
async function backupRows(tx,root,name){
  const snapshot=await tx.get(root.collection(name).limit(1001));
  if(snapshot.size>1000)fail("failed-precondition","boundedManifestReview");
  return snapshot.docs.map(doc=>({id:doc.id,data:encodeBackupValue(doc.data())}));
}
async function backupIcons(tx,root,uid){
  const snapshot=await tx.get(root.collection("native_icon_assets").limit(1001));
  if(snapshot.size>1000)fail("failed-precondition","boundedManifestReview");
  return snapshot.docs.map(doc=>{
    const d=doc.data(),bytes=d.png;
    if(!(Buffer.isBuffer(bytes)||bytes instanceof Uint8Array)||bytes.length<45||bytes.length>65536||!Buffer.from(bytes).subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]))||
       !["account","category"].includes(d.kind)||d.format!=="png"||d.version!==1||
       !/^[a-f0-9]{64}$/.test(doc.id)||createHash("sha256").update(bytes).digest("hex")!==d.digest)
      fail("failed-precondition","iconIntegrityReview");
    return {id:doc.id,ref:"users/"+uid+"/native_icon_assets/"+doc.id,kind:d.kind,format:"png",digest:d.digest,size:bytes.length};
  });
}
function checkedManifest(manifest,uid,checks={}){
  try{return validateManifest(manifest,uid,checks);}catch(e){
    fail("failed-precondition",/^[a-zA-Z]+$/.test(e.message)?e.message:"manifestReview");
  }
}
// Only a read-only transaction, no restore nor export with raw data. Return
// bounded integrity metadata. Source collections share one snapshot and
// receipts/icon references are included. No partial multi-batch read fallback.
exports.previewBackupManifest=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
  const {database,uid,root}=gateCommand(request,["owner","operation"]);
  return database.runTransaction(async tx=>{
    const user=await tx.get(root), d=user.data()??{}, rows={};
    for(const collection of backupCollections)rows[collection]=await backupRows(tx,root,collection);
    const icons=await backupIcons(tx,root,uid);
    const manifest=makeManifest(uid,user.readTime.toDate().toISOString(),{settings:encodeBackupValue(d.settings??{}),
      onboarding:encodeBackupValue(d.onboarding??{})},rows,icons);
    return checkedManifest(manifest,uid);
  },{readOnly:true});
});
// Validate caller's candidate manifest against currently retained immutable
// receipt and asset inventory in the same read transaction. No write path.
exports.validateBackupManifest=onCall({region:"us-central1",maxInstances:1,minInstances:0},async request=>{
  const database=demoDB(),uid=request.auth?.uid,r=request.data;
  if(!isID(uid))fail("unauthenticated","authRequired");
  if(!exact(r,["owner","operation","manifest"])||r.owner!==uid||!isID(r.operation)||
     Buffer.byteLength(JSON.stringify(r))>1_050_000)fail("invalid-argument","invalidManifest");
  const root=database.collection("users").doc(uid);
  return database.runTransaction(async tx=>{
    const receipts=await backupRows(tx,root,"ledger_command_receipts"),icons=await backupIcons(tx,root,uid);
    return checkedManifest(r.manifest,uid,{liveReceipts:new Map(receipts.map(r=>[r.id,r.data])),liveIcons:new Map(icons.map(r=>[r.id,r]))});
  },{readOnly:true});
});