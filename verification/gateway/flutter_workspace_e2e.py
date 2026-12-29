"""Synthetic emulator only. Do not print or persist credentials outside TemporaryDirectory."""
import json,os,shutil,subprocess,tempfile,uuid
from pathlib import Path
from rules_proof import base, f, request

def main():
    port=int(os.environ.get("SP_FIXTURE_PORT","8080"))
    assert port in (8080,18083)
    email=uuid.uuid4().hex+"@example.invalid"; password=uuid.uuid4().hex
    status,result=request(9099,"POST","/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo",
                          {"email":email,"password":password,"returnSecureToken":True})
    assert status==200
    uid=result["localId"]
    for col,id,entries in [("accounts","cash",dict(name="Cash fixture",balance=100,type="cash",tag="daily_use",future="keep")),
                            ("categories","food",dict(name="Food fixture",type="expense")),
                            ("categories","extra",dict(name="Extra fixture",type="expense")),
                            ("categories","unused",dict(name="Unused fixture",type="expense")),
                            ("categories","salary",dict(name="Salary fixture",type="income")),
                            ("accounts","unused",dict(name="Unused fixture",type="cash",balance=0,tag="daily_use",balance_revision="synthetic-seed"))]:
        status,_=request(port,"PATCH","/v1/"+base+"/users/"+uid+"/"+col+"/"+id,{"fields":f(user_id=uid,_id=id,**entries)},"owner")
        assert status==200
    with tempfile.TemporaryDirectory(prefix="sp-fixture-") as tmp:
        path=Path(tmp)/"fixture.json"
        with os.fdopen(os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),"w") as fd:json.dump({"email":email,"password":password},fd)
        cmd=[shutil.which("dart") or "dart","run"]
        if port!=8080: cmd+=["-DSMART_POCKET_DEMO_ALT_FIRESTORE=true"]
        subprocess.run(cmd+["verification/gateway/flutter_workspace_e2e.dart",str(path)],cwd=Path(__file__).resolve().parents[2],check=True)
if __name__=="__main__":main()
