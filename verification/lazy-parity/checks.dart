void check(bool condition,String label){if(!condition)throw StateError(label);print("PASS: "+label);}
DocumentSnapshot<Map<String,dynamic>> row(String id,double bal,String tag,{bool primary=false,int age=1,String type='bank',String kind='standard',bool virtual=false,bool liquid=true,String? payloadId})=>
  DocumentSnapshot(id,{'balance':bal,'tag':tag,'is_primary':primary,'created_at':Timestamp(age),'type':type,'kind':kind,
  'is_virtual':virtual,'is_liquid':liquid,if(payloadId!=null)'_id':payloadId});
bool money(double a,double b)=>(a-b).abs()<0.000001;
Future<void> main() async {
  final service=LazyModeAllocationService(AccountService()),cfg=ConfigController();
  FixtureAccounts.rows=[row('older',5.25,'DAILY_USE',age:1),row('primary',7.5,'daily_use',primary:true,age:2),
    row('save',20,'Savings'),row('invest',100,'daily_use',type:'investment',kind:'investment')];
  var r=await service.allocateExpense(uid:'fixture',amount:10);
  check(r.success&&r.deductionOrder.join(',')=='primary,older'&&money(r.allocation['primary']!,7.5)&&money(r.allocation['older']!,2.5),'expense primary first, oldest then ID, split real accounts');
  r=await service.allocateExpense(uid:'fixture',amount:20);
  check(!r.success&&r.allocation.isEmpty,'fallback disabled fails with no partial plan');
  FixtureAccounts.fallback=true;
  r=await service.allocateExpense(uid:'fixture',amount:20);
  check(r.success&&r.deductionOrder.join(',')=='primary,older,save'&&money(r.allocation['save']!,7.25)&&r.fallbackWarnings.isNotEmpty,'opt-in savings fallback only, excludes investment');
  r=await service.allocateIncome(uid:'fixture',amount:12);
  check(r.success&&r.deductionOrder.single=='save'&&r.fallbackWarnings.isNotEmpty,'income defaults savings, fallback oldest when no primary');
  FixtureAccounts.rows=[row('b',1,'daily_use',age:1),row('a',1,'daily_use',age:1)];
  FixtureAccounts.fallback=false;
  r=await service.allocateExpense(uid:'fixture',amount:1.5);
  check(r.success&&r.deductionOrder.join(',')=='a,b','equal timestamp stable ID sorting');
  FixtureAccounts.rows=List.generate(11,(i)=>row('a'+i.toString(),1,'daily_use',age:i));
  r=await service.allocateExpense(uid:'fixture',amount:11);
  check(!r.success&&r.allocation.isEmpty,'max 10 split account rule');
  FixtureAccounts.rows=[row('a',0.1,'daily_use'),row('b',0.2,'daily_use')];
  r=await service.allocateExpense(uid:'fixture',amount:0.3);
  check(r.success&&r.allocation.values.map((x)=>(x*100).round()).reduce((a,b)=>a+b)==30,'0.10+0.20 allocation rounds 30 minor units');
  FixtureAccounts.rows=[row('real',10,'daily_use',primary:true,age:5),row('virtual_daily_use_wallet',50,'daily_use',primary:true,virtual:true,age:0)];
  r=await service.allocateExpense(uid:'fixture',amount:5);
  check(r.success&&r.deductionOrder.single=='virtual_daily_use_wallet','LEGACY RISK: mixed real/virtual docs allocate to persisted virtual balance');
  FixtureAccounts.rows=[row('standalone',4,'daily_use',liquid:false)];
  r=await service.allocateExpense(uid:'fixture',amount:2);
  check(r.success&&r.deductionOrder.single=='standalone','LEGACY: standard non-liquid account still eligible; no is_liquid filter');
  FixtureAccounts.rows=[row('realDoc',10,'daily_use',payloadId:'different')];
  r=await service.allocateExpense(uid:'fixture',amount:2);
  check(r.success&&r.deductionOrder.single=='different','LEGACY RISK: payload _id overrides actual Firestore doc ID');
  FixtureAccounts.rows=[row('realBank',20,'daily_use'),row('realSave',30,'savings')];
  ShortcutStub.rows=[ShortcutStubModel('expense','expense',true,'realBank'),ShortcutStubModel('income','income',true,null),ShortcutStubModel('skip','expense',false,'realBank')];
  await cfg._mapShortcutsForLazyMode('fixture');
  check(ShortcutStub.updates.length==2&&ShortcutStub.updates[0]['data']['default_account_id']=='virtual_daily_use_wallet'&&ShortcutStub.updates[0]['data']['detailed_default_account_id']=='realBank'&&ShortcutStub.updates[1]['data']['default_pool_tag']=='savings','Detailed-to-Lazy shortcut maps sentinel while retaining original real account');
  await cfg._markShortcutsNeedDetailedConfirm('fixture');
  check(ShortcutStub.updates.every((u)=>u['data']['require_detailed_reconfirm']==true),'Return to Detailed requires shortcut account reconfirmation');
  FixtureAccounts.replaced=[];FixtureAccounts.deleted=[];
  await cfg._migrateLazyToDetailedIfNeeded('fixture');
  check(FixtureAccounts.replaced.isEmpty,'Mixed or real detailed account IDs suppress standalone migration');
  FixtureAccounts.rows=[row('lazy_daily',12.5,'daily_use'),row('lazy_save',20,'savings'),row('virtual_investment_pool',7.25,'investment',type:'investment',kind:'investment',virtual:true)];
  await cfg._migrateLazyToDetailedIfNeeded('fixture');
  check(FixtureAccounts.deleted.length==3&&FixtureAccounts.replaced.length==3&&FixtureAccounts.replaced.every((d)=>d['is_virtual']==true)&&money(FixtureAccounts.replaced[0]['balance'],12.5)&&money(FixtureAccounts.replaced[1]['balance'],20)&&money(FixtureAccounts.replaced[2]['balance'],7.25),'Standalone migration actually writes three persisted virtual documents carrying money');
  FixtureAccounts.rows=[row('a',0.1,'daily_use'),row('b',0.7,'daily_use')];
  r=await service.allocateExpense(uid:'fixture',amount:0.8);
  check(!r.success&&r.allocation.isEmpty,'LEGACY RISK: 0.10+0.70 exact cents incorrectly fail 0.80 due to double residual');
}