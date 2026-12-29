"""Local synthetic authentication fixture. Tokens stay in the private temporary
file, never printed or uploaded. Both client transports invoke the actual callable."""
import json,os,subprocess,tempfile
from pathlib import Path
from rules_proof import request,signup,base,f
def main():
    uid,token=signup(); _,other=signup()
    root=f"{base}/users/{uid}"
    def put(path,fields):
        assert request(8080,"PATCH","/v1/"+root+"/"+path,{"fields":fields},"owner")[0]==200
    def get(path,who=token):
        return request(8080,"GET","/v1/"+root+"/"+path,token=who)
    put("accounts/cash",f(user_id=uid,type="cash",balance=100,future="preserved"))
    put("categories/food",f(user_id=uid,type="expense"))
    cwd=Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory(prefix="sp-gateway-client-") as tmp:
        path=Path(tmp)/"auth.json"
        fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,"w") as out:json.dump({"uid":uid,"token":token,"other":other},out)
        proof=Path(tmp)/"swift-proof"
        subprocess.run(["swiftc",str(cwd/"native-ios/Sources/SharedLedgerCommandContract.swift"),
            str(cwd/"native-ios/Sources/SharedGatewayClient.swift"),str(cwd/"native-ios/Sources/LiveGatewayCommandService.swift"),str(cwd/"native-ios/Sources/SharedAccountChoicePolicy.swift"),str(cwd/"verification/gateway/client_proof.swift"),
            "-o",str(proof)],cwd=cwd,check=True)
        subprocess.run(["dart","run","verification/gateway/client_proof.dart",str(path),"create"],cwd=cwd,check=True)
        subprocess.run([str(proof),str(path)],cwd=cwd,check=True)
        subprocess.run(["dart","run","verification/gateway/client_proof.dart",str(path),"edit"],cwd=cwd,check=True)
    status,row=get("transactions/shared-row");assert status==200
    assert row["fields"]["command_revision"]["stringValue"]=="shared-edit"
    assert row["fields"]["note"]["stringValue"]=="edited"
    status,acc=get("accounts/cash");assert status==200
    value=acc["fields"]["balance"];assert float(value.get("doubleValue",value.get("integerValue")))==83.5
    assert acc["fields"]["future"]["stringValue"]=="preserved"
    for operation in ("shared-create","shared-edit","dart-uncertain","swift-uncertain"):assert get("ledger_command_receipts/"+operation)[0]==200
    for operation in ("new-stale","swift-stale"):assert get("ledger_command_receipts/"+operation)[0]==404
    assert get("accounts/cash",other)[0]==403
    assert request(8080,"PATCH","/v1/"+root+"/accounts/cash",{"fields":f(balance=999)},token)[0]==403
    print("PASS: Dart and Swift actual callable shared receipt/replay, same ledger revision and 83.50 balance; uncertain response resolves by original ID, direct write denied")
if __name__=="__main__":main()