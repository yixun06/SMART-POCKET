"""Emulator-only direct client bypass rejection. 'owner' token is emulator Admin bypass,
NOT a valid production credential and never embedded in an app."""
import http.client,json,uuid,hashlib,base64,os
project="demo-smart-pocket"
base=f"projects/{project}/databases/(default)/documents"
def request(port,method,path,data=None,token=None):
    c=http.client.HTTPConnection("127.0.0.1",port,timeout=30)
    h={"Content-Type":"application/json"}
    if token:h["Authorization"]="Bearer "+token
    try:
        c.request(method,path,json.dumps(data) if data is not None else None,h)
        r=c.getresponse(); return r.status,json.loads(r.read() or b"{}")
    finally:c.close()
def signup():
    s,r=request(9099,"POST","/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo",
        {"email":uuid.uuid4().hex+"@example.invalid","password":uuid.uuid4().hex,"returnSecureToken":True})
    assert s==200
    return r["localId"],r["idToken"]
def f(**entries):
    return {k:{"integerValue":str(v)} if isinstance(v,int) else {"stringValue":v} for k,v in entries.items()}
def main():
    for k,v in (("FIRESTORE_EMULATOR_HOST","127.0.0.1:8080"),("FIREBASE_AUTH_EMULATOR_HOST","127.0.0.1:9099"),("GCLOUD_PROJECT",project),("GOOGLE_CLOUD_PROJECT",project)):
        assert os.environ.get(k,v)==v
    uid,token=signup(); _,other=signup()
    root=f"{base}/users/{uid}"
    admin="owner" # Firebase Emulator bypass for trusted synthetic server.
    cash=root+"/accounts/fixture_cash"; investment=root+"/accounts/fixture_other"
    tx=root+"/transactions/fixture_tx"; receipt=root+"/ledger_command_receipts/op1"; wrong=root+"/ledger_command_receipts/mismatch"
    def patch(name,fields,who):return request(8080,"PATCH","/v1/"+name,{"fields":fields},who)[0]
    def read(name,who):return request(8080,"GET","/v1/"+name,token=who)
    def remove(name,who):return request(8080,"DELETE","/v1/"+name,token=who)[0]
    def commit(writes,who):return request(8080,"POST","/v1/"+base+":commit",{"writes":writes},who)[0]
    def update(n,fields):return {"update":{"name":n,"fields":fields}}
    assert patch(cash,f(user_id=uid,balance=100),admin)==200
    assert patch(investment,f(user_id=uid,balance=20),admin)==200
    original=read(cash,token)[1]
    assert read(cash,token)[0]==200 and read(cash,other)[0]==403
    denied=0
    attacks=[
      ("independent balance change",lambda:patch(cash,f(user_id=uid,balance=20000),token)),
      ("direct creation",lambda:patch(tx,f(user_id=uid,amount=10,type="expense"),token)),
      ("direct deletion",lambda:remove(cash,token)),
      ("fake receipt",lambda:patch(receipt,f(owner=uid,transaction_id="fixture_tx",digest="f"*64),token)),
      ("old queued batch no receipt",lambda:commit([update(cash,f(user_id=uid,balance=90)),update(tx,f(user_id=uid,amount=10))],token)),
      ("old batch mismatched receipt",lambda:commit([update(cash,f(user_id=uid,balance=10)),update(tx,f(user_id=uid,amount=20)),update(wrong,f(owner=uid,transaction_id="wrong",digest="f"*64))],token)),
      ("unrelated account in batch",lambda:commit([update(investment,f(user_id=uid,balance=0)),update(tx,f(user_id=uid,amount=90))],token)),
      ("unrelated arbitrary document",lambda:patch(root+"/unexpected/fixture",f(x="y"),token)),
      ("foreign own-path attempt",lambda:patch(cash,f(user_id=uid,balance=0),other)),
      ("old direct backup/restore mutation",lambda:patch(root+"/backups/old",f(x="y"),token)),
      ("old settings/profile pending write",lambda:patch(root,f(user_id=uid,app_mode="lazy"),token))
    ]
    for label,attack in attacks:
        code=attack();assert code==403,(label,code);denied+=1
    assert read(cash,token)[1]==original
    assert read(investment,token)[1]["fields"]["balance"]["integerValue"]=="20"
    assert read(tx,token)[0]==404 and read(receipt,token)[0]==404
    # Trusted gateway's actual server identity can make the entire atomic change;
    # users may read resulting data, not rewrite the receipt or balance.
    cmd=f(owner=uid,transaction_id="fixture_tx",digest=hashlib.sha256(b"synthetic").hexdigest(),version=1)
    assert commit([update(cash,f(user_id=uid,balance=90)),update(tx,f(user_id=uid,amount=10,type="expense",command_revision="op1")),update(receipt,cmd)],admin)==200
    for label,code in [("receipt update",patch(receipt,f(owner=uid,digest="0"*64),token)),
        ("receipt delete",remove(receipt,token)),("receipt list",read(root+"/ledger_command_receipts",token)[0]),
        ("foreign receipt read",read(receipt,other)[0]),("postcommit balance bypass",patch(cash,f(balance=300),token)),
        ("postcommit edit bypass",patch(tx,f(amount=1),token))]:
        assert code==403,(label,code);denied+=1
    assert read(receipt,token)[1]["fields"]==cmd
    assert read(cash,token)[1]["fields"]["balance"]["integerValue"]=="90"
    assert read(tx,token)[1]["fields"]["amount"]["integerValue"]=="10"
    # Independent narrowly-scoped image service remains available.
    icon=root+"/native_icon_assets/"+hashlib.sha256(b"fixture").hexdigest()
    png=base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jD2sAAAAASUVORK5CYII=")
    data=f(version=1,kind="category",format="png",digest=hashlib.sha256(png).hexdigest())
    data["png"]={"bytesValue":base64.b64encode(png).decode()};data["updated_at"]={"timestampValue":"2026-01-01T00:00:00Z"}
    assert patch(icon,data,token)==200 and read(icon,token)[0]==200
    assert read(icon,other)[0]==403
    assert patch(icon,{**data,"note":{"stringValue":"not allowed"}},token)==403
    print(f"PASS: {denied} actual unauthorized gateway-bypass scenarios rejected, zero partial writes; trusted service fixture commit visible, icon rule preserved")
if __name__=="__main__":main()
