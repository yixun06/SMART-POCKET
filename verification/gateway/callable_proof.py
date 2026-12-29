"""Invoke the actual demo callable with Auth emulator-issued Firebase ID tokens."""
import concurrent.futures,hashlib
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
        return {"name":"Synthetic","provider":"Synthetic provider","type":kind,"isLiquid":True,"accountNumber":"","tag":""}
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
if __name__=="__main__":main()
