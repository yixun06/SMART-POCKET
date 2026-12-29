"""Run the exact reviewed Dart method bodies against synthetic Firestore/owner
stubs. Not a Firebase SDK E2E: only I/O, imports, and surrounding class shells are
substituted. Source algorithm, ordering, branching and mapping stay unmodified."""
import pathlib,re,sys
root=pathlib.Path(__file__).resolve().parents[2]
def read(path):return (root/path).read_text(encoding="utf-8")
def between(s,start,end):return s[s.index(start):s.index(end,s.index(start))]
constants=read("lib/core/utils/constants.dart")
names=["AppCollections","AccountFields","CommonFields","UserFields","UserSettingsFields","LazyModeConfig","ShortcutFields"]
parts=[]
for name in names:
    pattern=r"class "+name+r"\s*\{[^}]+\}"
    match=re.search(pattern,constants);assert match,name
    parts.append(match.group(0))
result=read("lib/core/models/allocation_result.dart")
lazy=re.sub(r"(?m)^import .*;\s*$","",read("lib/data/services/lazy_mode_allocation_service.dart"))
accounts=read("lib/data/services/account_service.dart")
account_methods=between(accounts,"  Future<List<Map<String, dynamic>>> getAccountsByTag(","  Future<void> setPrimaryAccount(")
config=read("lib/application/controllers/config_controller.dart")
config_methods=between(config,"  Future<void> _mapShortcutsForLazyMode(","  Future<void> _saveModeRemote(")
stub=read("verification/lazy-parity/stubs.dart")
checks=read("verification/lazy-parity/checks.dart")
output=pathlib.Path(sys.argv[1])
output.write_text("\n".join([*parts,result,stub,lazy,
  "class AccountService {", "  String _normalizeTag(String tag) => tag.trim().toLowerCase();",
  "  CollectionReference<Map<String,dynamic>> _accounts(String uid) => FixtureAccounts.collection;",
  "  Stream<List<Map<String,dynamic>>> watchAccounts(String uid) => Stream.value(FixtureAccounts.rows.map((d)=>{'_id':d.id,...d.data()!}).toList());",
  "  Future<void> replaceAccounts({required String uid,required List<String> deleteIds,required List<Map<String,dynamic>> newAccounts}) async { FixtureAccounts.deleted=deleteIds; FixtureAccounts.replaced=newAccounts; }",
  account_methods,"}", "class ConfigController {","final _authService=AuthStub();final _shortcutService=ShortcutStub();final _accountService=AccountService();",
  config_methods,"}",checks]),encoding="utf-8")
print("Generated exact reviewed method body fixture.")