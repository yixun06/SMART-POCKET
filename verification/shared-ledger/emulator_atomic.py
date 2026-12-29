"""Synthetic transactional receipt integration. No Firebase production endpoint."""
import concurrent.futures
import hashlib
import http.client
import json
import os
import time
import uuid

PROJECT = "demo-smart-pocket"
BASE = f"projects/{PROJECT}/databases/(default)/documents"

def call(port, method, path, data=None, token=None):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=40)
    headers = {"Content-Type":"application/json"}
    if token: headers["Authorization"]="Bearer "+token
    try:
        connection.request(method, path, json.dumps(data) if data is not None else None, headers)
        response=connection.getresponse()
        raw=response.read()
        return response.status, json.loads(raw or b"{}")
    finally: connection.close()

def signup():
    code, response=call(9099,"POST","/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo",
        {"email":"fixture-"+uuid.uuid4().hex+"@example.invalid","password":uuid.uuid4().hex,"returnSecureToken":True})
    assert code==200,code
    return response["localId"],response["idToken"]

def fields(**values):
    return {k:{"integerValue":str(v)} if isinstance(v,int) else {"stringValue":str(v)} for k,v in values.items()}

def path(name):
    return "/v1/"+name

def main():
    for key, allowed in (("FIRESTORE_EMULATOR_HOST","127.0.0.1:8080"),("FIREBASE_AUTH_EMULATOR_HOST","127.0.0.1:9099")):
        assert os.environ.get(key,allowed)==allowed
    for key in ("GCLOUD_PROJECT","GOOGLE_CLOUD_PROJECT","FIREBASE_PROJECT","FIREBASE_PROJECT_ID"):
        assert os.environ.get(key,PROJECT)==PROJECT
    uid, token=signup()
    foreign, foreign_token=signup()
    del foreign
    root=f"{BASE}/users/{uid}"
    cash=f"{root}/accounts/default_cash"
    bank=f"{root}/accounts/fixture_bank"
    tx=f"{root}/transactions/fixture_tx"
    receipts=f"{root}/ledger_command_receipts"
    def get(name, who=token):
        code, value=call(8080,"GET",path(name),token=who)
        return code,value
    def patch(name, data):
        code,_=call(8080,"PATCH",path(name),{"fields":data},token=token)
        assert code==200,code
    patch(cash,fields(balance=10000))
    patch(bank,fields(balance=2000))
    assert get(cash,foreign_token)[0]==403
    def atomic(op, mode, desired, expected, *, who=token):
        # immutable non-sensitive command hash; same id with different body rejects.
        fingerprint=hashlib.sha256(json.dumps([mode,desired,expected],sort_keys=True).encode()).hexdigest()
        receipt=f"{receipts}/{op}"
        for attempt in range(6):
            status,res=call(8080,"POST",path(BASE)+":beginTransaction",{"options":{"readWrite":{}}},who)
            if status!=200:return "denied"
            txn=res["transaction"]
            def rollback():
                call(8080,"POST",path(BASE)+":rollback",{"transaction":txn},who)
            status,values=call(8080,"POST",path(BASE)+":batchGet",
                {"documents":[receipt,tx,cash,bank],"transaction":txn},who)
            if status!=200:
                rollback()
                if status in (409,429,503):time.sleep(.1*(attempt+1));continue
                return "denied"
            rows={v["found"]["name"]:v["found"]["fields"] for v in values if "found" in v}
            def read_int(name,key):
                return int(rows[name][key]["integerValue"])
            if receipt in rows:
                rollback()
                return "replay" if rows[receipt]["digest"]["stringValue"]==fingerprint else "conflict"
            before=rows.get(tx)
            actual=before["revision"]["stringValue"] if before else None
            if actual!=expected:
                rollback()
                return "conflict"
            old=0 if before is None else read_int(tx,"amount")
            new=0 if mode=="delete" else desired
            if mode!="delete" and desired<=0:
                rollback();return "invalid"
            next_cash=read_int(cash,"balance")+old-new
            next_bank=read_int(bank,"balance")
            if next_cash<0:
                rollback();return "insufficient"
            writes=[
                {"update":{"name":cash,"fields":fields(balance=next_cash)},"updateMask":{"fieldPaths":["balance"]}},
                {"update":{"name":bank,"fields":fields(balance=next_bank)},"updateMask":{"fieldPaths":["balance"]}},
                {"update":{"name":receipt,"fields":fields(digest=fingerprint)},"currentDocument":{"exists":False}},
            ]
            if mode=="delete": writes.append({"delete":tx})
            else:writes.append({"update":{"name":tx,"fields":fields(revision=op,amount=new)}})
            status,_=call(8080,"POST",path(BASE)+":commit",{"transaction":txn,"writes":writes},who)
            if status==200:return "committed"
            rollback()
            if status not in (409,429,503):return "denied"
            time.sleep(.1*(attempt+1))
        return "retryExhausted"
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        results=list(pool.map(lambda _:atomic("create","create",1250,None),[0,1]))
    assert sorted(results)==["committed","replay"],results
    assert atomic("create","create",999,None)=="conflict"
    assert atomic("edit","edit",1500,"create")=="committed"
    assert atomic("stale","edit",500,"create")=="conflict"
    assert atomic("too-large","edit",99999,"edit")=="insufficient"
    assert atomic("delete","delete",0,"edit")=="committed"
    assert atomic("create","create",1250,None)=="replay"
    assert atomic("foreign","create",10,None,who=foreign_token)=="denied"
    assert get(tx)[0]==404
    assert get(cash)[1]["fields"]["balance"]["integerValue"]=="10000"
    assert get(bank)[1]["fields"]["balance"]["integerValue"]=="2000"
    print("PASS: real isolated Firestore atomic receipt/concurrent replay, edit conflict, insufficient funds, delete-replay, owner boundary")
if __name__=="__main__":main()
