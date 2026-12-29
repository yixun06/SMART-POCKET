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
if __name__=="__main__":main()
