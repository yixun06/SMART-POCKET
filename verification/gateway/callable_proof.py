"""Invoke the actual demo callable with Auth emulator-issued Firebase ID tokens."""
import concurrent.futures,hashlib,json
from rules_proof import request,signup,base,f

def main():
    uid,token=signup(); _,other=signup()
    root=f"{base}/users/{uid}"
    admin="owner"
    def patch(name,fields,who=admin):
        s,_=request(8080,"PATCH","/v1/"+name,{"fields":fields},who);return s
    def get(name,who=token):return request(8080,"GET","/v1/"+name,token=who)
    cash=root+"/accounts/default_cash"; bank=root+"/accounts/bank"; unrelated=root+"/accounts/unrelated"
    category=root+"/categories/food"; row=root+"/transactions/fixture_tx"
    assert patch(cash,f(user_id=uid,type="cash",balance=100))==200
    assert patch(bank,f(user_id=uid,type="bank",balance=20))==200
    assert patch(unrelated,f(user_id=uid,type="cash",balance=30))==200
    assert patch(category,f(user_id=uid,type="expense"))==200
    def call(command,who=token):
        return request(5001,"POST","/demo-smart-pocket/us-central1/submitLedgerCommand",{"data":command},who)
    def result(command,who=token,expect=True):
        status,r=call(command,who)
        if not expect:
            assert status!=200 and "error" in r,(status,r)
            return
        assert status==200 and "result" in r,(status,r)
        return r["result"]["replay"]
    def posting(kind="expense",amount=1250,account="default_cash",target=None,category="food",note="fixture",alloc=None):
        return {"kind":kind,"amount":amount,"account":account,"target":target,"category":category,"eventMillis":1000,"note":note,"allocations":alloc or {}}
    def cmd(op,tx,desired,expected=None):return {"owner":uid,"operation":op,"transaction":tx,"expected":expected,"desired":desired}
    old=posting()
    create=cmd("create1","fixture_tx",old)
    result(create,None,False);result(create,other,False)
    assert patch(cash,f(balance=1000),token)==403
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        actual=list(pool.map(lambda _:result(create),[0,1]))
    assert sorted(actual)==[False,True],actual
    result(cmd("create1","fixture_tx",posting(amount=100)),expect=False)
    expected={"revision":"create1","posting":old}
    s,_=request(8080,"PATCH","/v1/"+row+"?updateMask.fieldPaths=future_field",{"fields":f(future_field="keep")},admin)
    assert s==200
    new=posting(amount=1500,note="revised")
    assert not result(cmd("edit1","fixture_tx",new,expected))
    result(cmd("stale1","fixture_tx",old,expected),expect=False)
    result(cmd("insufficient","too-large",posting(amount=100000)),expect=False)
    assert get(row)[1]["fields"]["future_field"]["stringValue"]=="keep"
    def balance(name):
        fields=get(name)[1]["fields"]["balance"]
        return float(fields.get("doubleValue",fields.get("integerValue")))
    assert balance(cash)==85 and balance(bank)==20 and balance(unrelated)==30
    assert not result(cmd("split1","split_tx",posting(amount=1500,alloc={"default_cash":1000,"bank":500})))
    assert balance(cash)==75 and balance(bank)==15 and balance(unrelated)==30
    assert not result(cmd("transfer1","transfer_tx",posting(kind="transfer",amount=1000,target="bank",category="transfer")))
    assert balance(cash)==65 and balance(bank)==25 and balance(unrelated)==30
    assert not result(cmd("delete1","fixture_tx",None,{"revision":"edit1","posting":new}))
    assert result(create)
    assert get(row)[0]==404 and balance(cash)==80 and balance(bank)==25 and balance(unrelated)==30
    receipts=root+"/ledger_command_receipts/"
    status,receipt=get(receipts+"create1")
    assert status==200 and "note" not in receipt["fields"]
    assert patch(receipts+"create1",f(digest="f"*64),token)==403
    assert get(receipts+"create1",other)[0]==403
    seq=["v1",uid,"create1","fixture_tx",None,None,"expense","1250","default_cash",None,"food","1000","fixture","0"]
    def part(v):
        if v is None:return b"-1:"
        b=v.encode();return str(len(b)).encode()+b":"+b
    digest=hashlib.sha256(b"".join(map(part,seq))).hexdigest()
    assert receipt["fields"]["digest"]["stringValue"]==digest
    print("PASS: actual Firebase callable authenticated owner, concurrent idempotent receipt, stale/no funds conflict, split, transfer, unknown-field preserve, delete-replay, unauthorized caller and direct bypass")
    # Approved category rules: preserve ledger record and all balances. Reassign
    # known references atomically; archive the old ID, never delete the history.
    def invoke(route,body,who=token,expect=True):
        status,res=request(5001,"POST","/demo-smart-pocket/us-central1/"+route,{"data":body},who)
        if not expect:
            assert status!=200 and "error" in res,(status,res)
            return res["error"]
        assert status==200 and "result" in res,(status,res)
        return res["result"]
    def cat(op,category,action,target=None,who=token,expect=True):
        return invoke("submitCategoryCommand",{"owner":uid,"operation":op,"category":category,"action":action,"target":target},who,expect)
    cats=root+"/categories/"
    assert patch(cats+"otherfood",f(user_id=uid,type="expense",name="Other",future_field="preserve"))==200
    assert patch(cats+"unused",f(user_id=uid,type="expense"))==200
    assert patch(cats+"wrongtype",f(user_id=uid,type="income"))==200
    assert patch(cats+"foreign",f(user_id="foreign",type="expense"))==200
    def catmeta(op,catid,expected,name="Demo category",kind="expense",icon="tag",who=token,expect=True):
        return invoke("submitCategoryMetadata",{"owner":uid,"operation":op,"category":catid,"expected":expected,
                      "desired":{"name":name,"type":kind,"icon":icon}},who,expect)
    assert not catmeta("cat_create","newcategory",None)["replay"]
    assert catmeta("cat_create","newcategory",None)["replay"]
    catmeta("cat_create","newcategory",None,name="tampered",expect=False)
    assert request(8080,"PATCH","/v1/"+cats+"newcategory?updateMask.fieldPaths=future_field",{"fields":f(future_field="retain")},admin)[0]==200
    assert not catmeta("cat_rename","newcategory","cat_create",name="Renamed",icon=None)["replay"]
    catmeta("cat_stale","newcategory","cat_create",expect=False)
    catmeta("cat_type","newcategory","cat_rename",kind="income",expect=False)
    catmeta("cat_legacy","otherfood","missing",expect=False)
    catmeta("cat_foreign","foreign-create",None,who=other,expect=False)
    assert get(cats+"newcategory")[1]["fields"]["future_field"]["stringValue"]=="retain"
    assert not cat("cat_archive","newcategory","archive")["replay"]
    catmeta("cat_archived","newcategory","cat_archive",expect=False)
    assert not cat("cat_unused","newcategory","deleteUnused")["replay"]
    assert catmeta("cat_create","newcategory",None)["replay"] and get(cats+"newcategory")[0]==404
    print("PASS: trusted category create/rename preserves unknown fields, immutable type, archived/stale/legacy/foreign rejected, receipt replay cannot resurrect")
    shortcut=root+"/shortcuts/linked"
    recurring=root+"/recurring_plans/linked"
    assert patch(shortcut,f(user_id=uid,type="expense",category_id="food"))==200
    assert patch(recurring,f(user_id=uid,type="expense",categoryId="food"))==200
    splitrow=root+"/transactions/split_tx"
    before_split=get(splitrow)[1]["fields"]
    before_balance=[balance(x) for x in [cash,bank,unrelated]]
    cat("unallowed","food","deleteUnused",expect=False)
    cat("badtype","food","reassign","wrongtype",expect=False)
    cat("foreignTarget","food","reassign","foreign",expect=False)
    cat("foreignOwner","food","archive",who=other,expect=False)
    assert not cat("archive1","food","archive")["replay"]
    result(cmd("archiveBlock","new_after_archive",posting()),expect=False)
    assert get(splitrow)[1]["fields"]==before_split
    move=cat("reassign1","food","reassign","otherfood")
    assert move=={"replay":False,"affected":3},move
    assert cat("reassign1","food","reassign","otherfood")=={"replay":True,"affected":3}
    fields=get(splitrow)[1]["fields"]
    assert fields["category_id"]["stringValue"]=="otherfood"
    assert fields["command_revision"]["stringValue"]=="reassign1"
    for field in ["amount","account_id","splits","split_details","note","datetime","type"]:
        assert fields[field]==before_split[field],field
    assert get(shortcut)[1]["fields"]["category_id"]["stringValue"]=="otherfood"
    assert get(recurring)[1]["fields"]["categoryId"]["stringValue"]=="otherfood"
    assert get(cats+"food")[1]["fields"]["archived"]["booleanValue"]==True
    assert get(cats+"otherfood")[1]["fields"]["future_field"]["stringValue"]=="preserve"
    assert [balance(x) for x in [cash,bank,unrelated]]==before_balance
    assert not cat("unused1","unused","deleteUnused")["replay"]
    assert cat("unused1","unused","deleteUnused")["replay"] and get(cats+"unused")[0]==404
    cat("create1","otherfood","archive",expect=False) # operation namespace collision
    assert patch(cats+"large",f(user_id=uid,type="expense"))==200
    writes=[{"update":{"name":base+"/users/"+uid+"/transactions/big"+str(i),"fields":f(user_id=uid,type="expense",category_id="large",amount=1)}} for i in range(101)]
    assert request(8080,"POST","/v1/"+base+":commit",{"writes":writes},admin)[0]==200
    err=cat("oversize","large","reassign","otherfood",expect=False)
    assert err["message"]=="boundedMaintenanceRequired",err
    assert "archived" not in get(cats+"large")[1]["fields"]
    assert get(root+"/transactions/big0")[1]["fields"]["category_id"]["stringValue"]=="large"
    assert get(receipts+"oversize")[0]==404

    # Explicit balance updates: opening is create-once; adjustment/valuation
    # require exact balance revision and emit a trace. No generic balance patch.
    def bal(op,account,action,target,expected=None,metadata=None,who=token,expect=True):
        return invoke("submitBalanceCommand",{"owner":uid,"operation":op,"account":account,"action":action,
            "expected":expected,"target":target,"metadata":metadata,"note":"synthetic trace"},who,expect)
    def meta(kind="bank"):
        return {"name":"Synthetic","provider":"Synthetic provider","type":kind,"isLiquid":True,"accountNumber":"","tag":"investment" if kind=="investment" else "daily_use"}
    def trace(op,collection="transactions"):
        return root+"/"+collection+"/balance_"+hashlib.sha256(op.encode()).hexdigest()
    newacc=root+"/accounts/new_bank"
    assert not bal("opening1","new_bank","opening",5000,metadata=meta())["replay"]
    assert bal("opening1","new_bank","opening",5000,metadata=meta())["replay"]
    assert balance(newacc)==50
    assert get(trace("opening1"))[1]["fields"]["command_kind"]["stringValue"]=="opening"
    bal("opening2","new_bank","opening",2000,metadata=meta(),expect=False)
    bal("adjustCross","new_bank","adjustment",2000,{"minor":5000,"revision":"opening1"},who=other,expect=False)
    bal("wrongValuation","new_bank","investment",6000,{"minor":5000,"revision":"opening1"},expect=False)
    # Seed an unknown account attribute without replacing its real schema.
    assert request(8080,"PATCH","/v1/"+newacc+"?updateMask.fieldPaths=future_field",{"fields":f(future_field="preserve")},admin)[0]==200
    assert not bal("adjust1","new_bank","adjustment",6200,{"minor":5000,"revision":"opening1"})["replay"]
    assert bal("adjust1","new_bank","adjustment",6200,{"minor":5000,"revision":"opening1"})["replay"]
    bal("staleAdjustment","new_bank","adjustment",100,{"minor":5000,"revision":"opening1"},expect=False)
    assert balance(newacc)==62 and get(newacc)[1]["fields"]["future_field"]["stringValue"]=="preserve"
    tr=get(trace("adjust1"))[1]["fields"]
    assert tr["type"]["stringValue"]=="adjustment" and tr["command_kind"]["stringValue"]=="adjustment"
    assert float(tr["amount"].get("integerValue",tr["amount"].get("doubleValue")))==12
    inv=root+"/accounts/new_investment"
    assert not bal("invOpening","new_investment","opening",10000,metadata=meta("investment"))["replay"]
    bal("wrongAdjustment","new_investment","adjustment",8000,{"minor":10000,"revision":"invOpening"},expect=False)
    assert not bal("valuation1","new_investment","investment",13300,{"minor":10000,"revision":"invOpening"})["replay"]
    assert not bal("valuation2","new_investment","investment",12000,{"minor":13300,"revision":"valuation1"})["replay"]
    assert bal("valuation1","new_investment","investment",13300,{"minor":10000,"revision":"invOpening"})["replay"]
    assert balance(inv)==120
    pnl=get(trace("valuation2","investment_pnl_logs"))[1]["fields"]
    assert pnl["pnl_type"]["stringValue"]=="loss" and float(pnl["diff"].get("integerValue",pnl["diff"].get("doubleValue")))==13
    assert get(inv)[1]["fields"]["is_liquid"]["booleanValue"]==False
    assert patch(newacc,f(balance=1000),token)==403
    assert patch(trace("adjust1"),f(amount=100),token)==403
    assert patch(receipts+"adjust1",f(digest="f"*64),token)==403
    assert get(trace("adjust1"),other)[0]==403
    print("PASS: category archive/reassign/deleteUnused, bounded no-write rejection, opening/adjustment/valuation traces, stale/foreign/direct bypass, receipt collision and unknown fields")
    # Independent budget and shortcut settings only, never post ledger effects.
    def budget(op,month,action,amount=None,expected=None,who=token,expect=True):
        return invoke("submitBudgetCommand",{"owner":uid,"operation":op,"month":month,"action":action,"expected":expected,"amount":amount},who,expect)
    def shortcutcmd(op,shortcut,action,desired=None,expected=None,who=token,expect=True):
        return invoke("submitShortcutCommand",{"owner":uid,"operation":op,"shortcut":shortcut,"action":action,"expected":expected,"desired":desired},who,expect)
    def shortcutdata(**patch):
        return {"label":"Lunch","category":"otherfood","amount":1200,"type":"expense","useDefault":True,
            "defaultAccount":"new_bank","poolTag":None,"detailedAccount":"new_bank","reconfirm":False,"icon":None,**patch}
    balance_before=[balance(x) for x in [cash,bank,unrelated,newacc,inv]]
    ledger_before=get(root+"/transactions")[1].get("documents",[])
    # Collection REST listing default first page can change ordering; assert
    # exact protected source transaction and valuation trace remain unchanged.
    split_before=get(splitrow)[1]["fields"]
    trace_before=get(trace("valuation1"))[1]["fields"]
    month=root+"/budgets/2027-01"
    budget("bad-month","2027-13","upsert",1000,expect=False)
    budget("bad-amount","2027-01","upsert",-1,expect=False)
    budget("foreign-budget","2027-01","upsert",1000,who=other,expect=False)
    assert not budget("budget1","2027-01","upsert",35000)["replay"]
    assert budget("budget1","2027-01","upsert",35000)["replay"]
    assert request(8080,"PATCH","/v1/"+month+"?updateMask.fieldPaths=future_field",{"fields":f(future_field="preserve")},admin)[0]==200
    assert not budget("budget2","2027-01","upsert",36000,"budget1")["replay"]
    budget("staleBudget","2027-01","upsert",90,"budget1",expect=False)
    assert get(month)[1]["fields"]["future_field"]["stringValue"]=="preserve"
    assert not budget("budget3","2027-01","delete",expected="budget2")["replay"]
    assert get(month)[0]==404 and budget("budget3","2027-01","delete",expected="budget2")["replay"]
    target=root+"/shortcuts/new_shortcut"
    shortcutcmd("archiveShortcut","new_shortcut","upsert",shortcutdata(category="food"),expect=False)
    shortcutcmd("badShortcutAmount","new_shortcut","upsert",shortcutdata(amount=0),expect=False)
    shortcutcmd("badShortcutAccount","new_shortcut","upsert",shortcutdata(defaultAccount="unknown"),expect=False)
    shortcutcmd("badShortcutType","new_shortcut","upsert",shortcutdata(type="income"),expect=False)
    shortcutcmd("foreignShortcut","new_shortcut","upsert",shortcutdata(),who=other,expect=False)
    assert not shortcutcmd("shortcut1","new_shortcut","upsert",shortcutdata())["replay"]
    assert shortcutcmd("shortcut1","new_shortcut","upsert",shortcutdata())["replay"]
    assert request(8080,"PATCH","/v1/"+target+"?updateMask.fieldPaths=future_field",{"fields":f(future_field="preserve")},admin)[0]==200
    assert not shortcutcmd("shortcut2","new_shortcut","upsert",shortcutdata(amount=1500),"shortcut1")["replay"]
    shortcutcmd("staleShortcut","new_shortcut","upsert",shortcutdata(),"shortcut1",expect=False)
    assert get(target)[1]["fields"]["future_field"]["stringValue"]=="preserve"
    assert not shortcutcmd("shortcut3","new_shortcut","delete",expected="shortcut2")["replay"]
    assert get(target)[0]==404 and shortcutcmd("shortcut3","new_shortcut","delete",expected="shortcut2")["replay"]
    assert [balance(x) for x in [cash,bank,unrelated,newacc,inv]]==balance_before
    assert get(splitrow)[1]["fields"]==split_before and get(trace("valuation1"))[1]["fields"]==trace_before
    assert get(root+"/transactions")[1].get("documents",[])==ledger_before
    assert get(receipts+"shortcut3",other)[0]==403
    print("PASS: independent budget and shortcut metadata commands validate references and revisions; zero ledger/balance effects")
    # Recurring plan + Malaysia business day is immutable across versions and
    # devices. Authenticated clients cannot choose arbitrary clock/amount.
    from datetime import datetime,timedelta
    from zoneinfo import ZoneInfo
    today=datetime.now(ZoneInfo("Asia/Kuala_Lumpur")).date()
    day=today.isoformat(); tomorrow=(today+timedelta(days=1)).isoformat()
    yesterday=(today-timedelta(days=1)).isoformat()
    end=(today+timedelta(days=5)).isoformat()
    def plan_data(**patch):
        return {"type":"expense","label":"Synthetic recurrence","amount":1000,"account":"new_bank",
            "target":None,"category":"otherfood","note":"","intervalDays":1,"startDay":day,"endDay":end,"active":True,**patch}
    def plan_cmd(op,plan,expected,desired,who=token,expect=True):
        return invoke("submitRecurringPlan",{"owner":uid,"operation":op,"plan":plan,"expectedVersion":expected,
            "desired":desired},who,expect)
    def occ_id(plan,when):
        return "recurring_"+hashlib.sha256(json.dumps(["recurring-v1",plan,when],separators=(",",":")).encode()).hexdigest()
    def occur(plan,version,when,who=token,expect=True,op=None):
        return invoke("submitRecurringOccurrence",{"owner":uid,"operation":op or occ_id(plan,when),
            "plan":plan,"version":version,"businessDay":when},who,expect)
    before=balance(newacc)
    assert not plan_cmd("recPlan1","plan1",None,plan_data())["replay"]
    assert plan_cmd("recPlan1","plan1",None,plan_data())["replay"]
    occur("plan1",1,day,who=other,expect=False)
    occur("plan1",1,day,expect=False,op="randomOperation")
    occur("plan1",1,tomorrow,expect=False)
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        results=list(pool.map(lambda _:occur("plan1",1,day)["replay"],[0,1]))
    assert sorted(results)==[False,True],results
    assert balance(newacc)==before-10
    occurrence=occ_id("plan1",day)
    assert get(root+"/transactions/"+occurrence)[1]["fields"]["source"]["stringValue"]=="recurring"
    success_exec=get(root+"/recurring_executions/"+occurrence)[1]["fields"]
    assert success_exec["schedule_version"]["integerValue"]=="1"
    assert get(receipts+occurrence)[0]==200
    assert not plan_cmd("recPlanEdit","plan1",1,plan_data(amount=700))["replay"]
    assert occur("plan1",2,day)["replay"] and occur("plan1",1,day)["replay"]
    assert balance(newacc)==before-10
    updated=get(root+"/recurring_plans/plan1")[1]["fields"]
    assert updated["version"]["integerValue"]=="2"
    assert datetime.fromisoformat(updated["nextRunAt"]["timestampValue"].replace("Z","+00:00")).astimezone(ZoneInfo("Asia/Kuala_Lumpur")).date().isoformat()==tomorrow
    occur("plan1",2,tomorrow,expect=False)
    plan_cmd("stalePlanEdit","plan1",1,plan_data(),expect=False)
    # Existing legacy versioned execution (even success) is a review hold,
    # not automatic conversion or re-posting. Unreviewed plan also fails closed.
    def ts(when):
        return {"timestampValue":datetime.fromisoformat(when+"T00:00:00+08:00").isoformat()}
    def seed_plan(id,when,reviewed=True,amount=1):
        fields=f(_id=id,user_id=uid,type="expense",label="Legacy synthetic",amount=amount,
            accountId="new_bank",categoryId="otherfood",note="",intervalDays=1,version=1)
        fields.update({"startDate":ts(when),"endDate":ts(end),"nextRunAt":ts(when),
            "active":{"booleanValue":True},"gateway_recurrence_reviewed":{"booleanValue":reviewed}})
        assert patch(root+"/recurring_plans/"+id,fields)==200
    seed_plan("legacyUnreviewed",day,False)
    occur("legacyUnreviewed",1,day,expect=False)
    seed_plan("legacySuccess",day)
    existing=f(id="legacySuccess_"+day+"_v3",planId="legacySuccess",status="success")
    existing["date"]=ts(day)
    assert patch(root+"/recurring_executions/legacy-success-record",existing)==200
    legacy_before=get(root+"/recurring_executions/legacy-success-record")[1]["fields"]
    err=occur("legacySuccess",1,day,expect=False)
    assert err["message"]=="legacyExecutionReview"
    assert balance(newacc)==before-10
    assert get(receipts+occ_id("legacySuccess",day))[0]==404
    assert get(root+"/recurring_executions/legacy-success-record")[1]["fields"]==legacy_before
    # An overdue occurrence cannot be lost because of a plan edit; reviewed
    # catch-up executes once for each separate Malaysia date.
    seed_plan("overdue",yesterday)
    plan_cmd("skipPending","overdue",1,plan_data(),expect=False)
    assert not occur("overdue",1,yesterday)["replay"]
    assert occur("overdue",1,yesterday)["replay"]
    assert not occur("overdue",1,day)["replay"]
    assert balance(newacc)==before-12
    seed_plan("insufficient",day,amount=1000000)
    occur("insufficient",1,day,expect=False)
    assert get(receipts+occ_id("insufficient",day))[0]==404
    assert balance(newacc)==before-12
    assert patch(root+"/recurring_plans/plan1",f(version=9),token)==403
    assert patch(root+"/recurring_executions/"+occurrence,f(status="failed"),token)==403
    assert get(receipts+occurrence,other)[0]==403
    print("PASS: recurrence Malaysia business-day atomic receipt, concurrent devices, same-day edit/retry, future block, legacy review, overdue guard, no partial balance")
    # Approved compatible account classification and exact Lazy preview/submit:
    # explicit real entity allocations, reviewed standalone balances, zero
    # routing sentinel only, mixed funded virtual Review, no false asset sum.
    def new_owner():
        actor,key=signup()
        return actor,key,f"{base}/users/{actor}"
    actor,key,lroot=new_owner()
    def put(path,fields,rt=lroot):
        assert request(8080,"PATCH","/v1/"+rt+("/"+path if path else ""),{"fields":fields},"owner")[0]==200
    def read(path,who=key,rt=lroot):
        return request(8080,"GET","/v1/"+rt+("/"+path if path else ""),token=who)
    def arow(actor,id,minors,tag,primary=False,type="bank",virtual=False,liquid=True,age=1):
        fields=f(_id=id,user_id=actor,type=type,kind="investment" if type=="investment" else "standard",tag=tag)
        fields["balance"]={"doubleValue":minors/100}
        fields["is_primary"]={"booleanValue":primary};fields["is_virtual"]={"booleanValue":virtual}
        fields["is_liquid"]={"booleanValue":liquid};fields["created_at"]={"timestampValue":f"2026-01-0{age}T00:00:00Z"}
        return fields
    def assets(actor,key,expect=True):
        return invoke("readAssetProjection",{"owner":actor,"operation":"read-projection"},key,expect)
    def lazybody(actor,op,amount,tag=None):
        return {"owner":actor,"operation":op,"kind":"expense","amount":amount,"category":"food",
            "poolTag":tag,"note":"synthetic lazy fixture","eventMillis":1000}
    def preview(body,who=key,expect=True):
        return invoke("previewLazyLedger",body,who,expect)
    def submit(body,result,who=key,expect=True):
        return invoke("submitLazyLedger",{**body,"preview":result,"transaction":body["operation"]+"-row"},who,expect)
    def cash_minor(path,who=key,rt=lroot):
        v=read(path,who,rt)[1]["fields"]["balance"]
        return round(float(v.get("doubleValue",v.get("integerValue")))*100)
    put("accounts/primary",arow(actor,"primary",1075,"daily_use",True,age=2))
    put("accounts/older",arow(actor,"older",500,"daily_use"))
    put("accounts/savings",arow(actor,"savings",3000,"savings"))
    put("accounts/investment",arow(actor,"investment",10000,"investment",type="investment",liquid=False))
    put("accounts/virtual_daily_use_wallet",arow(actor,"virtual_daily_use_wallet",0,"daily_use",virtual=True))
    put("categories/food",f(user_id=actor,type="expense"))
    put("asset_profiles/main",f(user_id=actor,total_asset=999999))
    base_projection=assets(actor,key)
    assert base_projection=={"mode":"detailed","totalMinor":14575,"liquidMinor":4575,"entityCount":4},base_projection
    body=lazybody(actor,"lazy1",2000)
    preview(body,expect=False) # opt-in savings fallback not configured
    put("",{"settings":{"mapValue":{"fields":{"lazy_allow_savings_fallback":{"booleanValue":True}}}}})
    pv=preview(body)
    assert pv["allocation"]=={"primary":1075,"older":500,"savings":425}
    assert pv["deductionOrder"]==["primary","older","savings"]
    assert pv["mode"]=="detailed" and pv["fallbackWarnings"]
    # Another actual ledger posting changes the preview. Stale allocation
    # cannot silently select a different account or partially post.
    def rawpost(actor,op,tx,kind,amount,account,target=None,category="food",who=key,expect=True):
        payload={"owner":actor,"operation":op,"transaction":tx,"expected":None,
            "desired":posting(kind=kind,amount=amount,account=account,target=target,category=category)}
        return invoke("submitLedgerCommand",payload,who,expect)
    assert not rawpost(actor,"prior-expense","prior-row","expense",100,"primary")["replay"]
    err=submit(body,pv,expect=False);assert err["message"]=="allocationChanged"
    assert read("transactions/lazy1-row")[0]==404 and read("ledger_command_receipts/lazy1")[0]==404
    pv2=preview(body)
    assert pv2["allocation"]=={"primary":975,"older":500,"savings":525}
    assert not submit(body,pv2)["replay"] and submit(body,pv2)["replay"]
    assert cash_minor("accounts/primary")==0 and cash_minor("accounts/older")==0 and cash_minor("accounts/savings")==2475
    assert cash_minor("accounts/virtual_daily_use_wallet")==0
    derived=assets(actor,key)
    assert derived["totalMinor"]==12475 and derived["liquidMinor"]==2475
    assert read("asset_profiles/main")[1]["fields"]["total_asset"]["integerValue"]=="999999" # cache not changed
    # Preserve original Flutter UI: ordinary balance can transfer into
    # investment (no income/expense); investment cannot be ordinary source.
    assert not rawpost(actor,"invest-in","invest-row","transfer",500,"savings","investment","transfer")["replay"]
    assert cash_minor("accounts/investment")==10500 and cash_minor("accounts/savings")==1975
    rawpost(actor,"invest-out","bad-redemption","transfer",100,"investment","savings","transfer",expect=False)
    rawpost(actor,"investment-expense","bad-invest-expense","expense",100,"investment",expect=False)
    rawpost(actor,"sentinel-direct","bad-sentinel","expense",100,"virtual_daily_use_wallet",expect=False)
    assert assets(actor,key)["totalMinor"]==12475
    assert assets(actor,key)["liquidMinor"]==1975
    # Shortcut routing keeps the virtual token and real Detailed account,
    # without touching either account or including a phantom asset.
    desired={"label":"Lazy shortcut","category":"food","amount":500,"type":"expense","useDefault":True,
        "defaultAccount":"virtual_daily_use_wallet","poolTag":"daily_use","detailedAccount":"savings","reconfirm":False,"icon":None}
    sc={"owner":actor,"operation":"route-shortcut","shortcut":"route","action":"upsert","expected":None,"desired":desired}
    assert not invoke("submitShortcutCommand",sc,key)["replay"]
    assert read("shortcuts/route")[1]["fields"]["detailed_default_account_id"]["stringValue"]=="savings"
    assert read("shortcuts/route")[1]["fields"]["default_pool_tag"]["stringValue"]=="daily_use"
    sc["operation"]="wrong-pool";sc["shortcut"]="wrong-pool";sc["desired"]={**desired,"poolTag":"savings"}
    invoke("submitShortcutCommand",sc,key,False)
    assert assets(actor,key)["totalMinor"]==12475

    # Standalone legacy IDs are persisted entity balances, not fake totals.
    # Preserve their IDs and existing amounts; mixed funded legacy later fails
    # closed with no writes, requiring operator review instead of normalization.
    legacy,lkey,lbase=new_owner()
    put("accounts/virtual_daily_use_wallet",arow(legacy,"virtual_daily_use_wallet",1250,"daily_use",True,virtual=True),lbase)
    put("accounts/lazy_savings_primary",arow(legacy,"lazy_savings_primary",2000,"savings",True),lbase)
    put("categories/food",f(user_id=legacy,type="expense"),lbase)
    assert assets(legacy,lkey)=={"mode":"reviewedStandalone","totalMinor":3250,"liquidMinor":3250,"entityCount":2}
    lb=lazybody(legacy,"legacy-expense",500)
    lp=preview(lb,lkey);assert lp["deductionOrder"]==["virtual_daily_use_wallet"]
    assert not submit(lb,lp,lkey)["replay"] and submit(lb,lp,lkey)["replay"]
    assert cash_minor("accounts/virtual_daily_use_wallet",lkey,lbase)==750
    assert assets(legacy,lkey)["totalMinor"]==2750
    put("accounts/real_mixed",arow(legacy,"real_mixed",1000,"daily_use"),lbase)
    error=assets(legacy,lkey,False);assert error["message"]=="mixedLedgerReview"
    newlb=lazybody(legacy,"mixed-expense",100)
    err=preview(newlb,lkey,False);assert err["message"]=="mixedLedgerReview"
    rawpost(legacy,"mixed-direct","mixed-row","expense",100,"real_mixed",who=lkey,expect=False)
    assert read("transactions/mixed-row",lkey,lbase)[0]==404
    assert cash_minor("accounts/virtual_daily_use_wallet",lkey,lbase)==750
    assert cash_minor("accounts/real_mixed",lkey,lbase)==1000
    print("PASS: approved Lazy real/standalone scope classification, stale confirmed allocation, 0 virtual routing, mixed Review, derived asset and ordinary-to-investment transfer without double count")
    # Account zero-with-history archive, funded account cannot disappear,
    # reference-aware delete for genuinely unused accounts only.
    def lifecycle(actor,key,op,id,action,rev,expect=True):
        return invoke("submitAccountLifecycle",{"owner":actor,"operation":op,"account":id,
            "action":action,"expectedBalanceRevision":rev},key,expect)
    primary_before=read("accounts/primary")[1]["fields"]
    lifecycle(actor,key,"funded-archive","savings","archive","invest-in",False)
    lifecycle(actor,key,"stale-archive","primary","archive","prior-expense",False)
    lifecycle(actor,other,"foreign-archive","primary","archive","lazy1",False)
    err=lifecycle(actor,key,"linked-delete","primary","deleteUnused","lazy1",False)
    assert err["message"]=="accountHasHistory"
    assert not lifecycle(actor,key,"archive-primary","primary","archive","lazy1")["replay"]
    assert lifecycle(actor,key,"archive-primary","primary","archive","lazy1")["replay"]
    final_primary=read("accounts/primary")[1]["fields"]
    assert final_primary["archived"]["booleanValue"]==True
    assert final_primary["_id"]==primary_before["_id"]
    assert final_primary["balance"]==primary_before["balance"]
    assert read("transactions/lazy1-row")[0]==200 and read("transactions/prior-row")[0]==200
    rawpost(actor,"new-archived","bad-archived","expense",100,"primary",expect=False)
    assert rawpost(actor,"prior-expense","prior-row","expense",100,"primary")["replay"]
    assert request(8080,"DELETE","/v1/"+lroot+"/accounts/primary",token=key)[0]==403
    assert assets(actor,key)["entityCount"]==3 and assets(actor,key)["totalMinor"]==12475
    income={**lazybody(actor,"income-after-archive",100,"daily_use"),"kind":"income"}
    income_cat=f(user_id=actor,type="income")
    put("categories/income",income_cat)
    income["category"]="income"
    assert preview(income)["deductionOrder"]==["older"] # archived primary not a new choice
    sc["operation"]="archived-shortcut";sc["shortcut"]="archived-shortcut"
    sc["desired"]={**desired,"defaultAccount":"primary","detailedAccount":"primary","poolTag":None}
    invoke("submitShortcutCommand",sc,key,False)
    # Materialized zero account with a reviewed revision and no known references.
    for id in ("unused","splitLinked","shortcutLinked","recurringLinked","pnlLinked"):
        fields=arow(actor,id,0,"daily_use");fields["balance_revision"]={"stringValue":"reviewed-baseline"}
        put("accounts/"+id,fields)
    put("transactions/split-only-history",{**f(_id="split-only-history",user_id=actor,account_id="older",type="expense",amount=1),
        "splits":{"mapValue":{"fields":{"splitLinked":{"integerValue":"1"}}}}})
    put("shortcuts/ref-history",f(user_id=actor,detailed_default_account_id="shortcutLinked"))
    put("recurring_plans/ref-history",f(user_id=actor,toAccountId="recurringLinked"))
    put("investment_pnl_logs/ref-history",f(user_id=actor,account_id="pnlLinked"))
    for account in ("splitLinked","shortcutLinked","recurringLinked","pnlLinked"):
        error=lifecycle(actor,key,"delete-"+account,account,"deleteUnused","reviewed-baseline",False)
        assert error["message"]=="accountHasHistory",error
        assert read("accounts/"+account)[0]==200
    assert not lifecycle(actor,key,"unused-delete","unused","deleteUnused","reviewed-baseline")["replay"]
    assert read("accounts/unused")[0]==404 and lifecycle(actor,key,"unused-delete","unused","deleteUnused","reviewed-baseline")["replay"]
    # Standalone legacy identities protected even at zero; no normalization.
    standalone,skey,sroot=new_owner()
    fields=arow(standalone,"virtual_daily_use_wallet",0,"daily_use",virtual=True)
    fields["balance_revision"]={"stringValue":"reviewed-baseline"}
    put("accounts/virtual_daily_use_wallet",fields,sroot)
    err=lifecycle(standalone,skey,"legacy-delete","virtual_daily_use_wallet","deleteUnused","reviewed-baseline",False)
    assert err["message"]=="legacyAccountProtected"
    assert not lifecycle(standalone,skey,"legacy-archive","virtual_daily_use_wallet","archive","reviewed-baseline")["replay"]
    assert read("accounts/virtual_daily_use_wallet",skey,sroot)[0]==200
    print("PASS: account zero/linked archive, reference-aware unused delete, protected legacy, immutable historical row and blocked new usage/replay")
    # Read-only consistent snapshot + versioned backup dry-run in demo only.
    restore_owner,bkey,broot=new_owner()
    cdata={"_id":"food","user_id":restore_owner,"name":"Synthetic Food","type":"expense"}
    adata={"_id":"cash","user_id":restore_owner,"name":"Cash","type":"cash","kind":"standard","tag":"daily_use","balance":90,"balance_revision":"receipt1"}
    tdata={"_id":"tx","user_id":restore_owner,"account_id":"cash","category_id":"food","type":"expense",
        "amount":10,"note":"synthetic","command_revision":"receipt1","datetime":{"__ts":1000,"__ns":123000}}
    rdata={"version":1,"owner":restore_owner,"digest":"a"*64,"transaction_id":"tx","created_at":{"__ts":1000,"__ns":123000}}
    profiledata={"_id":"main","user_id":restore_owner,"total_asset":90}
    put("categories/food",f(**cdata),broot);put("accounts/cash",f(**adata),broot)
    tf={k:v for k,v in tdata.items() if k!="datetime"}
    tf=f(**tf);tf["datetime"]={"timestampValue":"1970-01-01T00:00:01.000123Z"}
    put("transactions/tx",tf,broot)
    rfields=f(**{k:v for k,v in rdata.items() if k!="created_at"})
    rfields["created_at"]={"timestampValue":"1970-01-01T00:00:01.000123Z"}
    put("ledger_command_receipts/receipt1",rfields,broot)
    retained_receipt=read("ledger_command_receipts/receipt1",bkey,broot)[1]["fields"]
    put("asset_profiles/main",f(**profiledata),broot)
    import base64,copy
    png=bytes([137,80,78,71,13,10,26,10])+b"synthetic image fixture content for digest test"
    iconid="b"*64; icondigest=hashlib.sha256(png).hexdigest()
    fields=f(version=1,kind="account",format="png",digest=icondigest)
    fields.update({"png":{"bytesValue":base64.b64encode(png).decode()},
        "updated_at":{"timestampValue":"2026-01-01T00:00:00Z"}})
    put("native_icon_assets/"+iconid,fields,broot)
    icon={"id":iconid,"ref":"users/"+restore_owner+"/native_icon_assets/"+iconid,"kind":"account","format":"png",
        "digest":icondigest,"size":len(png)}
    names=["accounts","transactions","categories","budgets","shortcuts","asset_profiles","investment_pnl_logs",
        "recurring","recurring_plans","recurring_executions","system_notifications","ledger_command_receipts"]
    docs={name:[] for name in names}
    for col,id,data in (("accounts","cash",adata),("transactions","tx",tdata),("categories","food",cdata),
        ("asset_profiles","main",profiledata),("ledger_command_receipts","receipt1",rdata)):
        docs[col].append({"id":id,"data":data})
    manifest={"schema_version":3,"uid":restore_owner,"exported_at":"2026-01-01T00:00:00.000Z",
        "snapshot_mode":"bounded_read_transaction","user":{"settings":{},"onboarding":{}},"collections":docs,
        "icon_assets":[icon],"counts":{**{k:len(v) for k,v in docs.items()},"native_icon_assets":1}}
    def fix_hash(m):
        m.pop("manifest_hash",None)
        digest=hashlib.sha256(json.dumps(m,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()).hexdigest()
        m["manifest_hash"]=digest
        return m
    fix_hash(manifest)
    def preview_manifest(who=bkey,expect=True):
        return invoke("previewBackupManifest",{"owner":restore_owner,"operation":"preview-backup"},who,expect)
    def dryrun(m,who=bkey,expect=True):
        return invoke("validateBackupManifest",{"owner":restore_owner,"operation":"validate-backup","manifest":m},who,expect)
    snapshot=preview_manifest()
    assert snapshot["status"]=="Valid" and snapshot["counts"]["ledger_command_receipts"]==1
    assert snapshot["counts"]["native_icon_assets"]==1 and snapshot["totals"]["totalMinor"]==9000,snapshot
    assert "collections" not in snapshot and "icon_assets" not in snapshot
    assert dryrun(manifest)["status"]=="Valid"
    dryrun(manifest,other,False)
    altered=copy.deepcopy(manifest);altered["collections"]["accounts"][0]["data"]["balance"]=999
    dryrun(altered,expect=False) # invalid integrity hash
    altered=copy.deepcopy(manifest);altered["collections"]["accounts"][0]["data"]["user_id"]="other"
    dryrun(fix_hash(altered),expect=False)
    altered=copy.deepcopy(manifest);altered["counts"]["accounts"]=2
    dryrun(fix_hash(altered),expect=False)
    altered=copy.deepcopy(manifest);altered["collections"]["accounts"][0]["data"]["balance"]=90.001
    dryrun(fix_hash(altered),expect=False)
    altered=copy.deepcopy(manifest);altered["collections"]["transactions"][0]["data"]["account_id"]="unknown"
    assert "accountReferenceReview" in dryrun(fix_hash(altered))["issues"]
    altered=copy.deepcopy(manifest);altered["collections"]["ledger_command_receipts"]=[];altered["counts"]["ledger_command_receipts"]=0
    review=dryrun(fix_hash(altered));assert review["status"]=="Review" and "missingLiveImmutableReceipt" in review["issues"]
    altered=copy.deepcopy(manifest);altered["collections"]["ledger_command_receipts"][0]["data"]["digest"]="c"*64
    conflict=dryrun(fix_hash(altered),expect=False);assert conflict["message"]=="immutableReceiptConflict"
    altered=copy.deepcopy(manifest);altered["collections"]["ledger_command_receipts"][0]["data"]["created_at"]["__ns"]=124000
    assert dryrun(fix_hash(altered),expect=False)["message"]=="immutableReceiptConflict"
    altered=copy.deepcopy(manifest);altered["icon_assets"]=[];altered["counts"]["native_icon_assets"]=0
    assert "missingLiveIconReference" in dryrun(fix_hash(altered))["issues"]
    altered=copy.deepcopy(manifest);altered["icon_assets"][0]["ref"]="users/other/native_icon_assets/"+iconid
    dryrun(fix_hash(altered),expect=False)
    old={"schema_version":2,"uid":restore_owner,"exported_at":manifest["exported_at"],"user":manifest["user"],
         "collections":{k:v for k,v in docs.items() if k!="ledger_command_receipts"}}
    assert "legacyV2MissingReceiptsAndSnapshot" in dryrun(old)["issues"]
    assert cash_minor("accounts/cash",bkey,broot)==9000
    assert read("ledger_command_receipts/receipt1",bkey,broot)[1]["fields"]==retained_receipt
    assert read("transactions/tx",bkey,broot)[1]["fields"]["amount"]["integerValue"]=="10"
    assert read("native_icon_assets/"+iconid,bkey,broot)[1]["fields"]["digest"]["stringValue"]==icondigest
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        reading=pool.submit(preview_manifest)
        writing=pool.submit(rawpost,restore_owner,"parallel-post","parallel-tx","expense",100,"cash",who=bkey)
        concurrent_snapshot=reading.result()
        assert not writing.result()["replay"]
    counts=concurrent_snapshot["counts"]
    assert (counts["transactions"],counts["ledger_command_receipts"],concurrent_snapshot["totals"]["totalMinor"]) in ((1,1,9000),(2,2,8900))
    assert cash_minor("accounts/cash",bkey,broot)==8900
    print("PASS: actual bounded read-only manifest snapshot, counts/schema/owner/cents/references/hash/receipts/images, legacy Review, zero restore writes")
if __name__=="__main__":main()
