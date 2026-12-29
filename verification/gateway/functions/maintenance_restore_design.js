"use strict";
// Pure maintenance simulator, intentionally not connected to Firestore or a
// callable write endpoint. Demonstrates bounded journal and freeze protocol.
const {hash}=require("./backup_manifest");
function clone(x){return JSON.parse(JSON.stringify(x));}
function validMap(x){return x&&typeof x==="object"&&!Array.isArray(x);}
function stateHash(docs){return hash(docs);}
function prepare({operation,uid,source,target,batchSize=100}){
  if(typeof operation!=="string"||!operation||typeof uid!=="string"||!uid||!validMap(source)||!validMap(target)||
     !Number.isSafeInteger(batchSize)||batchSize<1||batchSize>100)throw Error("invalidMaintenancePlan");
  // Restore cannot delete or change any immutable receipt. New receipts may
  // be added only after manifest validation; legacy absence must be Review.
  for(const key of Object.keys(source)){
    if(key.startsWith("ledger_command_receipts/")&&
      (!Object.hasOwn(target,key)||hash(source[key])!==hash(target[key])))throw Error("immutableReceiptConflict");
  }
  const keys=[...new Set([...Object.keys(source),...Object.keys(target)])].sort();
  const changes=keys.filter(k=>hash(source[k]??null)!==hash(target[k]??null))
    .map(k=>({key:k,before:source[k]??null,after:target[k]??null}));
  const batches=[];
  for(let start=0;start<changes.length;start+=batchSize){
    const entries=changes.slice(start,start+batchSize), index=batches.length;
    batches.push({index,id:hash([operation,uid,index]),digest:hash(entries),entries});
  }
  return {operation,uid,sourceHash:stateHash(source),targetHash:stateHash(target),batches};
}
function freeze(plan,docs,verifiedManifest,lease){
  if(verifiedManifest!==true||!lease||stateHash(docs)!==plan.sourceHash)throw Error("sourceOrApprovalChanged");
  return {phase:"frozen",lease,plan:clone(plan),docs:clone(docs),journal:[]};
}
function writeGate(state){return state.phase==="committed"||state.phase==="rolledBack";}
function readGate(state){return writeGate(state);}
function active(state,lease){
  if(state.lease!==lease||!["frozen","executing","validating","rollingBack"].includes(state.phase))throw Error("maintenanceGate");
}
function expected(docs,entries,which){
  return entries.every(e=>hash(docs[e.key]??null)===hash(e[which]));
}
function applyImages(docs,entries,which){
  const next=clone(docs);
  for(const entry of entries){
    if(entry[which]===null)delete next[entry.key];
    else next[entry.key]=clone(entry[which]);
  }
  return next;
}
function applyBatch(state,lease,index,interrupt=null){
  active(state,lease);if(state.phase==="rollingBack")throw Error("maintenanceGate");
  const batch=state.plan.batches[index];if(!batch||batch.index!==index||hash(batch.entries)!==batch.digest)throw Error("journalIntegrity");
  const existing=state.journal.find(x=>x.id===batch.id);
  if(existing){
    if(existing.digest!==batch.digest||existing.status!=="applied"||!expected(state.docs,batch.entries,"after")){
      state.phase="requiresReview";throw Error("journalConflict");
    }
    return "replay";
  }
  if(index!==state.journal.length||!expected(state.docs,batch.entries,"before")){
    state.phase="requiresReview";throw Error("sourceChanged");
  }
  if(interrupt==="before")throw Error("simulatedInterruptionBeforeCommit");
  // In production, document writes + this immutable batch marker must share
  // one transaction. This in-memory state replaces both at the same point.
  state.docs=applyImages(state.docs,batch.entries,"after");
  state.journal.push({id:batch.id,digest:batch.digest,index,status:"applied"});
  state.phase="executing";
  if(interrupt==="after")throw Error("simulatedInterruptionAfterCommit");
  return "applied";
}
function finalize(state,lease){
  active(state,lease);
  if(state.journal.length!==state.plan.batches.length||stateHash(state.docs)!==state.plan.targetHash){
    state.phase="requiresReview";throw Error("targetVerificationFailed");
  }
  state.phase="committed";return true;
}
function startRollback(state,lease){active(state,lease);state.phase="rollingBack";}
function rollbackBatch(state,lease,index,interrupt=null){
  active(state,lease);if(state.phase!=="rollingBack")throw Error("maintenanceGate");
  const batch=state.plan.batches[index],entry=state.journal.find(x=>x.index===index);
  if(!batch||!entry||entry.digest!==batch.digest)throw Error("journalIntegrity");
  if(entry.status==="rolledBack"){
    if(!expected(state.docs,batch.entries,"before")){state.phase="requiresReview";throw Error("rollbackConflict");}
    return "replay";
  }
  const latest=state.journal.filter(x=>x.status==="applied").at(-1);
  if(latest?.index!==index||!expected(state.docs,batch.entries,"after")){
    state.phase="requiresReview";throw Error("rollbackConflict");
  }
  if(interrupt==="before")throw Error("simulatedInterruptionBeforeRollback");
  state.docs=applyImages(state.docs,batch.entries,"before");entry.status="rolledBack";
  if(interrupt==="after")throw Error("simulatedInterruptionAfterRollback");
  return "rolledBack";
}
function finishRollback(state,lease){
  active(state,lease);
  if(state.phase!=="rollingBack"||state.journal.some(x=>x.status!=="rolledBack")||stateHash(state.docs)!==state.plan.sourceHash){
    state.phase="requiresReview";throw Error("rollbackVerificationFailed");
  }
  state.phase="rolledBack";return true;
}
module.exports={prepare,freeze,writeGate,readGate,applyBatch,finalize,startRollback,rollbackBatch,finishRollback,stateHash};