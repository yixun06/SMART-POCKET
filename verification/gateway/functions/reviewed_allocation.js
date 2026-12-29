"use strict";
// Pure candidate for reviewed real-account allocation. No connection to the
// gateway/Firestore yet. Source ordering/defaults preserved. All input is
// canonical integer cents, and virtual/legacy classification is explicit.
const tags=["daily_use","savings","investment"];
const cap=100_000_000_000;
function validID(id){return typeof id==="string"&&id.length>0&&Buffer.byteLength(id)<=512&&!id.includes("/")&&id!=="."&&id!=="..";}
function normalizedTag(x){return typeof x==="string"?x.trim().toLowerCase():"";}
function amountValid(x){return Number.isSafeInteger(x)&&x>0&&x<=cap;}
function fail(error){return {success:false,allocation:{},deductionOrder:[],fallbackWarnings:[],error};}
function canonicalRows(owner,rows,mode){
  if(!validID(owner)||!["detailed","reviewedStandalone"].includes(mode)||!Array.isArray(rows)||rows.length>1000)
    throw new Error("invalidAllocationScope");
  const ids=new Set();
  for(const r of rows){
    if(!r||r.owner!==owner||!validID(r.id)||r.documentID!==r.id||ids.has(r.id)||
      !Number.isSafeInteger(r.balanceMinor)||r.balanceMinor<0||r.balanceMinor>cap||
      !tags.includes(normalizedTag(r.tag))||!Number.isSafeInteger(r.createdMillis)||typeof r.primary!=="boolean"||
      typeof r.type!=="string"||typeof r.kind!=="string"||typeof r.virtual!=="boolean")
      throw new Error("allocationReview");
    // A reviewed standalone ledger requires a distinct business approval.
    if((mode==="detailed"&&r.virtual)||(mode==="reviewedStandalone"&&!r.virtual))
      throw new Error("mixedLedgerReview");
    if(mode==="detailed"&&r.id.startsWith("virtual_"))throw new Error("routingSentinel");
    ids.add(r.id);
  }
  return rows.filter(r=>r.type.toLowerCase()!=="investment"&&r.kind.toLowerCase()!=="investment")
    .sort((a,b)=>Number(b.primary)-Number(a.primary)||a.createdMillis-b.createdMillis||(a.id<b.id?-1:a.id>b.id?1:0));
}
function allocateReviewed({owner,rows,mode,direction,amount,tag,allowSavingsFallback}){
  if(!amountValid(amount)||!["expense","income"].includes(direction))return fail("invalidAmount");
  const chosen=tag??(direction==="expense"?"daily_use":"savings"), pool=normalizedTag(chosen);
  if(!tags.includes(pool))return fail("invalidTag");
  let sorted;
  try{sorted=canonicalRows(owner,rows,mode);}
  catch(e){return fail(e.message);}
  const eligible = t=>sorted.filter(r=>normalizedTag(r.tag)===t);
  if(direction==="income"){
    const group=eligible(pool), primary=group.find(r=>r.primary);
    if(!group.length)return fail("missingAccount");
    const target=primary??group[0];
    return {success:true,allocation:{[target.id]:amount},deductionOrder:[target.id],
      fallbackWarnings:primary?[]:["No primary account in "+pool+", using first account"]};
  }
  let remaining=amount;
  const allocation=new Map(), deductionOrder=[], fallbackWarnings=[];
  function deduct(group){
    for(const row of group){
      if(remaining<=0||deductionOrder.length>=10)break;
      if(row.balanceMinor===0)continue;
      const piece=Math.min(row.balanceMinor,remaining);
      allocation.set(row.id,piece);deductionOrder.push(row.id);remaining-=piece;
    }
  }
  deduct(eligible(pool));
  if(remaining>0&&allowSavingsFallback===true&&pool!=="savings"){
    const fallback=eligible("savings");
    if(fallback.length){fallbackWarnings.push("Fallback used: savings accounts");deduct(fallback);}
  }
  if(remaining>0)return fail("insufficient");
  return {success:true,allocation:Object.fromEntries(allocation),deductionOrder,fallbackWarnings};
}
module.exports={allocateReviewed};