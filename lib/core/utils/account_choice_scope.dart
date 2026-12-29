/// Shared client presentation guard. Never use this list to resolve historical
/// account names: history needs original rows, including archived identities.
/// The trusted service still classifies and validates every actual write.
class AccountChoiceScope {
  final List<Map<String,dynamic>> active;
  final bool needsReview;
  const AccountChoiceScope(this.active,this.needsReview);
}
const legacyAccountPoolTags = <String,String>{
  'virtual_daily_use_wallet':'daily_use',
  'virtual_savings_pool':'savings',
  'virtual_investment_pool':'investment',
  'lazy_daily_use_primary':'daily_use',
  'lazy_savings_primary':'savings',
  'lazy_investment_primary':'investment',
};
String accountChoiceID(Map<String,dynamic> a) =>
    (a['docId']??a['_id']??a['id']??'').toString();
bool ordinaryAccountSource(Map<String,dynamic> a) =>
    (a['type']??'').toString().toLowerCase()!='investment' &&
    (a['kind']??'').toString().toLowerCase()!='investment';
AccountChoiceScope accountChoiceScope(List<Map<String,dynamic>> rows) {
  final detailed=<Map<String,dynamic>>[], legacy=<Map<String,dynamic>>[], seen=<String>{};
  var fundedLegacy=false;
  for(final row in rows) {
    final id=accountChoiceID(row), stored=row['_id'], amount=row['balance'];
    if(id.isEmpty||!seen.add(id)||(stored!=null&&stored.toString()!=id)||
       amount is! num||!amount.isFinite||amount<0||
       (row['archived']==true&&amount!=0)) return const AccountChoiceScope([],true);
    final pool=legacyAccountPoolTags[id];
    if(pool!=null) {
      if((row['tag']??'').toString().trim().toLowerCase()!=pool) return const AccountChoiceScope([],true);
      legacy.add(row);if(amount!=0)fundedLegacy=true;
    } else {
      if(id.startsWith('virtual_')||id.startsWith('lazy_')||row['is_virtual']==true)
        return const AccountChoiceScope([],true);
      detailed.add(row);
    }
  }
  if(detailed.isNotEmpty&&fundedLegacy)return const AccountChoiceScope([],true);
  final chosen=detailed.isNotEmpty?detailed:legacy;
  return AccountChoiceScope(chosen.where((a)=>a['archived']!=true).toList(growable:false),false);
}