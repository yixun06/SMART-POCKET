"use strict";
const assert=require("node:assert/strict");
const {allocateReviewed}=require("./functions/reviewed_allocation");
const owner="fixture";
function row(id,balanceMinor,tag,extra={}){
  return {id,documentID:id,owner,balanceMinor,tag,primary:false,createdMillis:1,type:"bank",kind:"standard",virtual:false,...extra};
}
function expense(rows,amount,extra={}){
  return allocateReviewed({owner,rows,mode:"detailed",direction:"expense",amount,allowSavingsFallback:false,...extra});
}
const rows=[row("older",525,"DAILY_USE"),row("primary",750,"daily_use",{primary:true,createdMillis:2}),
    row("save",2000,"Savings"),row("invest",10000,"daily_use",{type:"investment",kind:"investment"})];
let p=expense(rows,1000);
assert.equal(p.success,true);assert.deepEqual(p.deductionOrder,["primary","older"]);assert.deepEqual(p.allocation,{primary:750,older:250});
assert.equal(expense(rows,2000).success,false);
p=expense(rows,2000,{allowSavingsFallback:true});
assert.deepEqual(p.allocation,{primary:750,older:525,save:725});
p=allocateReviewed({owner,rows,mode:"detailed",direction:"income",amount:1200});
assert.equal(p.deductionOrder[0],"save");assert.deepEqual(p.allocation,{save:1200});
assert.deepEqual(expense([row("b",100,"daily_use"),row("a",100,"daily_use")],150).deductionOrder,["a","b"]);
assert.equal(expense(Array.from({length:11},(_,i)=>row("a"+i,100,"daily_use",{createdMillis:i})),1100).success,false);
assert.deepEqual(expense([row("a",10,"daily_use"),row("b",20,"daily_use")],30).allocation,{a:10,b:20});
assert.deepEqual(expense([row("a",10,"daily_use"),row("b",70,"daily_use")],80).allocation,{a:10,b:70});
assert.equal(expense([row("real",1000,"daily_use"),row("virtual_daily_use_wallet",5000,"daily_use",{virtual:true})],500).error,"mixedLedgerReview");
assert.equal(expense([row("realDoc",1000,"daily_use",{documentID:"wrong"})],200).error,"allocationReview");
assert.equal(expense([row("virtual_daily_use_wallet",1250,"daily_use",{virtual:true})],500,{mode:"reviewedStandalone"}).success,true);
assert.equal(expense([row("virtual_daily_use_wallet",1250,"daily_use",{virtual:false})],500).error,"routingSentinel");
assert.equal(expense([row("bad",1000,"daily_use",{owner:"foreign"})],500).error,"allocationReview");
assert.equal(expense([row("bad",-100,"daily_use")],50).error,"allocationReview");
console.log("PASS: reviewed cent planner preserves legacy ordering/defaults/fallback/split cap, corrects 0.80 residual, refuses mixed and mismatched identity; no writes");