import '../../lib/core/utils/account_choice_scope.dart';
Map<String,dynamic> row(String id,int amount,{bool archived=false,bool virtual=false,String tag='daily_use',String type='bank'})=>{
  'docId':id,'_id':id,'name':id,'balance':amount,'archived':archived,'is_virtual':virtual,'tag':tag,'type':type,
};
void check(bool yes,String message){if(!yes)throw StateError(message);}
void main(){
  final history=[row('active',10),row('retired',0,archived:true),row('investment',20,type:'investment',tag:'investment'),
    row('virtual_daily_use_wallet',0,virtual:true)];
  final scope=accountChoiceScope(history);
  check(!scope.needsReview&&scope.active.map(accountChoiceID).join(',')=='active,investment','active destinations');
  check(scope.active.where(ordinaryAccountSource).map(accountChoiceID).single=='active','ordinary source only');
  check(history[1]['name']=='retired'&&history.length==4,'historical name and ID retained');
  check(accountChoiceScope([row('real',10),row('virtual_daily_use_wallet',1,virtual:true)]).needsReview,'mixed funded review');
  check(accountChoiceScope([row('virtual_daily_use_wallet',10,virtual:true)]).active.length==1,'standalone preserved');
  check(accountChoiceScope([row('bad',1,archived:true)]).needsReview,'funded archived review');
  check(accountChoiceScope([row('bad',1)..['_id']='different']).needsReview,'doc identity review');
  print('PASS: Dart archived/mixed choices blocked, source/destination distinctions, history retained');
}