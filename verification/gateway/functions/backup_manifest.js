"use strict";
const {createHash}=require("node:crypto");
const collections=["accounts","transactions","categories","budgets","shortcuts","asset_profiles","investment_pnl_logs",
 "recurring","recurring_plans","recurring_executions","system_notifications","ledger_command_receipts"];
const legacyCollections=collections.slice(0,-1);
const pools=new Set(["virtual_daily_use_wallet","virtual_savings_pool","virtual_investment_pool",
 "lazy_daily_use_primary","lazy_savings_primary","lazy_investment_primary"]);
const cap=100_000_000_000;
const digestPattern=/^[a-f0-9]{64}$/;
function validID(x){return typeof x==="string"&&Buffer.byteLength(x)>0&&Buffer.byteLength(x)<=512&&!x.includes("/")&&x!=="."&&x!=="..";}
function obj(x){return x!==null&&typeof x==="object"&&!Array.isArray(x);}
function exact(x,keys){return obj(x)&&Object.keys(x).length===keys.length&&keys.every(k=>Object.hasOwn(x,k));}
function fail(code){throw new Error(code);}
function orderedKeys(x){return Object.keys(x).sort((a,b)=>Buffer.compare(Buffer.from(a),Buffer.from(b)));}
function canonical(x,depth=0){
  if(depth>40)fail("depthLimit");
  if(x===null||typeof x==="boolean"||typeof x==="string")return JSON.stringify(x);
  if(typeof x==="number"){if(!Number.isFinite(x))fail("invalidNumber");return JSON.stringify(x);}
  if(Array.isArray(x))return "["+x.map(v=>canonical(v,depth+1)).join(",")+"]";
  if(obj(x))return "{"+orderedKeys(x).map(k=>JSON.stringify(k)+":"+canonical(x[k],depth+1)).join(",")+"}";
  fail("invalidValue");
}
function hash(x){return createHash("sha256").update(canonical(x)).digest("hex");}
function amount(x,{signed=false}={}){
  if(typeof x!=="number"||!Number.isFinite(x)||Math.abs(x*100)>cap||
     Math.abs(x*100-Math.round(x*100))>=0.00001||(!signed&&x<0))fail("invalidMoney");
  return Math.round(x*100);
}
function timestamp(x){
  if(!(exact(x,["__ts"])||exact(x,["__ts","__ns"]))||!Number.isSafeInteger(x.__ts)||x.__ts<0||x.__ts>253402300799999)return false;
  return x.__ns===undefined||(Number.isSafeInteger(x.__ns)&&x.__ns>=0&&x.__ns<1000000000&&Math.floor(x.__ns/1000000)===x.__ts%1000);
}
function manifestHash(m){const {manifest_hash,...content}=m;return hash(content);}
function makeManifest(uid,exportedAt,user,data,icons){
  const ordered=Object.fromEntries(collections.map(name=>[name,[...(data[name]??[])].sort((a,b)=>Buffer.compare(Buffer.from(a.id),Buffer.from(b.id)))]));
  const icon_assets=[...icons].sort((a,b)=>Buffer.compare(Buffer.from(a.id),Buffer.from(b.id)));
  const counts=Object.fromEntries(collections.map(name=>[name,ordered[name].length]));
  counts.native_icon_assets=icon_assets.length;
  const m={schema_version:3,uid,exported_at:exportedAt,snapshot_mode:"bounded_read_transaction",
    user,collections:ordered,icon_assets,counts};
  return {...m,manifest_hash:manifestHash(m)};
}
function validateManifest(m,uid,{liveReceipts=null,liveIcons=null}={}){
  if(!obj(m)||!validID(uid)||m.uid!==uid)fail("ownerMismatch");
  if(m.schema_version===2){
    // Legacy v2 has no immutable receipts, no icon inventory and no consistent
    // snapshot proof. Never grant restore or infer missing data.
    if(!exact(m.collections,legacyCollections)||!exact(m.user,["settings","onboarding"]))fail("invalidCollections");
    const promoted=makeManifest(uid,m.exported_at,m.user,m.collections,[]);
    const checked=validateManifest(promoted,uid,{liveReceipts,liveIcons});
    return {...checked,status:"Review",manifestHash:null,
      issues:[...new Set(["legacyV2MissingReceiptsAndSnapshot",...checked.issues])].sort()};
  }
  const fields=["schema_version","uid","exported_at","snapshot_mode","user","collections","icon_assets","counts","manifest_hash"];
  if(!exact(m,fields)||m.schema_version!==3||m.snapshot_mode!=="bounded_read_transaction"||
    typeof m.exported_at!=="string"||!Number.isFinite(Date.parse(m.exported_at))||
    !exact(m.user,["settings","onboarding"])||!obj(m.user.settings)||!obj(m.user.onboarding)||
    !exact(m.collections,collections)||!Array.isArray(m.icon_assets)||
    !exact(m.counts,[...collections,"native_icon_assets"])||!digestPattern.test(m.manifest_hash)||
    manifestHash(m)!==m.manifest_hash)fail("manifestIntegrity");
  if(Buffer.byteLength(canonical(m))>1_000_000)fail("boundedManifestReview");
  const issues=new Set(), maps={};let allCount=0;
  for(const name of collections){
    const rows=m.collections[name];if(!Array.isArray(rows)||rows.length>1000||m.counts[name]!==rows.length)fail("countMismatch");
    allCount+=rows.length;const seen=new Map();
    for(const row of rows){
      if(!exact(row,["id","data"])||!validID(row.id)||!obj(row.data)||seen.has(row.id))fail("documentIdentity");
      const d=row.data;
      if(d._id!=null&&d._id!==row.id)fail("documentIdentity");
      if(d.user_id!=null&&d.user_id!==uid)fail("recordOwnerMismatch");
      if(name==="ledger_command_receipts"){
        if(d.owner!==uid||!digestPattern.test(d.digest)||d.version!==1)fail("receiptIntegrity");
      }else if(["accounts","transactions","categories","budgets","shortcuts","asset_profiles","investment_pnl_logs","recurring_plans"].includes(name)&&d.user_id!==uid)
        fail("recordOwnerMismatch");
      seen.set(row.id,d);
    }
    maps[name]=seen;
  }
  if(allCount>5000)fail("boundedManifestReview");
  const accounts=maps.accounts, cats=maps.categories, receipts=maps.ledger_command_receipts, plans=maps.recurring_plans;
  function checkRevision(id){if(!validID(id)||!receipts.has(id))issues.add("missingReviewedReceipt");}
  function account(id){if(!validID(id)||!accounts.has(id))issues.add("accountReferenceReview");}
  function category(id,kind){if(!validID(id)||!cats.has(id)||cats.get(id).type!==kind)issues.add("categoryReferenceReview");}
  let total=0,real=0,fundedLegacy=0,liquid=0;
  for(const [id,d] of accounts){
    const cents=amount(d.balance);total+=cents;if((d.is_liquid??true)===true)liquid+=cents;
    if(d.archived===true&&cents!==0)issues.add("fundedArchivedAccount");
    if(pools.has(id)){if(cents!==0)fundedLegacy++;}else{
      real++;if(d.is_virtual===true||id.startsWith("virtual_")||id.startsWith("lazy_"))issues.add("unknownLegacyAccount");
    }
    checkRevision(d.balance_revision);
  }
  if(real>0&&fundedLegacy>0)issues.add("mixedLedgerReview");
  for(const [,d] of cats)if(!["expense","income"].includes(d.type)||typeof d.name!=="string"||!d.name.trim())issues.add("categoryReview");
  for(const [id,d] of maps.transactions){
    if(!["expense","income","transfer","adjustment"].includes(d.type))fail("transactionType");
    const cents=amount(d.amount,{signed:d.type==="adjustment"});
    if(d.type!=="adjustment"&&cents<=0)fail("invalidMoney");
    if(!timestamp(d.datetime))issues.add("transactionTimeReview");
    else if(d.datetime.__ns===undefined)issues.add("legacyTimestampPrecisionReview");
    account(d.account_id);
    if(d.type==="transfer"){account(d.to_account_id);if(d.account_id===d.to_account_id||d.category_id!=="transfer")issues.add("transferReferenceReview");}
    else if(d.type==="adjustment"){if(d.category_id!=="adjustment")issues.add("adjustmentReferenceReview");}
    else category(d.category_id,d.type);
    const a=d.splits,b=d.split_details;
    if(a!=null||b!=null){
      if(!obj(a??b)||a!=null&&b!=null&&canonical(a)!==canonical(b))issues.add("splitReferenceReview");
      else{
        const splits=a??b;let sum=0;
        if(Object.keys(splits).length>10||!Object.hasOwn(splits,d.account_id)||d.type==="transfer")issues.add("splitReferenceReview");
        for(const [key,v] of Object.entries(splits)){account(key);sum+=amount(v,{signed:d.type==="adjustment"});}
        if(sum!==cents)issues.add("splitReferenceReview");
      }
      if(a==null||b==null)issues.add("legacySplitShape");
    }
    checkRevision(d.command_revision);
    const rec=receipts.get(d.command_revision);
    // A later category reassignment can become the row revision; historic
    // receipts need not point to a still-existing transaction after delete.
    if(rec?.transaction_id!=null&&rec.transaction_id!==id)issues.add("receiptReferenceReview");
  }
  for(const [id,d] of maps.budgets){
    if(!/^20[0-9]{2}-(0[1-9]|1[0-2])$/.test(id)||d.month!==id)issues.add("budgetMonthReview");
    amount(d.amount);checkRevision(d.mutation_revision);
  }
  for(const [,d] of maps.shortcuts){
    if(amount(d.amount)<=0)issues.add("shortcutAmountReview");
    category(d.category_id,d.type);
    for(const id of [d.default_account_id,d.detailed_default_account_id])if(id!=null&&!pools.has(id))account(id);
    checkRevision(d.mutation_revision);
  }
  for(const [,d] of maps.investment_pnl_logs){
    account(d.account_id);
    const before=amount(d.old_balance),after=amount(d.new_balance),delta=amount(d.diff);
    if(Math.abs(after-before)!==delta||d.pnl_type!==(after>before?"profit":"loss"))issues.add("investmentTraceReview");
  }
  for(const [,d] of plans){
    account(d.accountId);if(d.type==="transfer")account(d.toAccountId);else category(d.categoryId,d.type);
    amount(d.amount);
    if(!timestamp(d.startDate)||!timestamp(d.endDate)||!timestamp(d.nextRunAt)||!Number.isSafeInteger(d.version)||
       d.gateway_recurrence_reviewed!==true)issues.add("recurrenceLegacyReview");
  }
  for(const [id,d] of maps.recurring_executions){
    if(!plans.has(d.planId))issues.add("recurringPlanReferenceReview");
    if(d.status==="success"&&(d.gateway_occurrence!==true||!receipts.has(id)))issues.add("recurrenceLegacyReview");
  }
  // Asset Profile is a cache only. Never add it to the money total.
  const profile=maps.asset_profiles.get("main");
  if(profile&&amount(profile.total_asset)!==total)issues.add("derivedAssetCacheDrift");
  if(m.icon_assets.length>1000||m.counts.native_icon_assets!==m.icon_assets.length)fail("countMismatch");
  const iconMap=new Map();
  for(const icon of m.icon_assets){
    if(!exact(icon,["id","ref","kind","format","digest","size"])||!digestPattern.test(icon.id)||
      icon.ref!=="users/"+uid+"/native_icon_assets/"+icon.id||!["account","category"].includes(icon.kind)||
      icon.format!=="png"||!digestPattern.test(icon.digest)||!Number.isSafeInteger(icon.size)||icon.size<45||icon.size>65536||
      iconMap.has(icon.id))fail("iconReferenceIntegrity");
    iconMap.set(icon.id,icon);
  }
  if(liveReceipts){
    for(const [id,current] of liveReceipts){
      const restored=receipts.get(id);
      if(!restored)issues.add("missingLiveImmutableReceipt");
      else if(canonical(restored)!==canonical(current))fail("immutableReceiptConflict");
    }
  }
  if(liveIcons){
    for(const [id,ref] of iconMap){
      const live=liveIcons.get(id);if(!live||canonical(live)!==canonical(ref))issues.add("iconReferenceMissingOrChanged");
    }
    for(const id of liveIcons.keys())if(!iconMap.has(id))issues.add("missingLiveIconReference");
  }
  return {status:issues.size?"Review":"Valid",issues:[...issues].sort(),counts:m.counts,manifestHash:m.manifest_hash,
    // Mixed or otherwise unverified historical balances are not certified totals.
    totals:issues.has("mixedLedgerReview")?null:{totalMinor:total,liquidMinor:liquid}};
}
module.exports={collections,canonical,hash,makeManifest,validateManifest};