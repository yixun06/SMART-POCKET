import 'dart:io';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../lib/data/services/shared_gateway_client.dart';
import '../../lib/data/services/shared_ledger_command_contract.dart';

Future<void> main(List<String> args) async {
  final fixture=jsonDecode(File(args[0]).readAsStringSync()) as Map;
  final uid=fixture['uid'] as String, token=fixture['token'] as String;
  final identity=GatewayIdentity(uid,'generation1');
  GatewayIdentity? current=identity;
  final client=http.Client();
  final gateway=SharedGatewayClient(client,()=>current,() async=>GatewayToken(identity,token));
  void check(GatewayResult r,GatewayOutcome expected) {
    if(r.outcome!=expected) throw StateError('Unexpected gateway result: ${r.outcome} / ${r.reason}');
  }
  final old=SharedLedgerPosting(kind:'expense',amount:1250,account:'cash',category:'food',
      eventMillis:1000,note:'fixture',allocations:{});
  final newer=SharedLedgerPosting(kind:'expense',amount:1500,account:'cash',category:'food',
      eventMillis:1000,note:'edited',allocations:{});
  final create=SharedLedgerCommand(owner:uid,operation:'shared-create',transaction:'shared-row',desired:old);
  final edit=SharedLedgerCommand(owner:uid,operation:'shared-edit',transaction:'shared-row',
      expected:SharedLedgerRecord('shared-create',old),desired:newer);
  try {
    check(await gateway.submit(create,onlineVerified:false,userConfirmed:true),GatewayOutcome.blocked);
    check(await gateway.submit(create,onlineVerified:true,userConfirmed:false),GatewayOutcome.blocked);
    current=null;
    check(await gateway.submit(create,onlineVerified:true,userConfirmed:true),GatewayOutcome.blocked);
    current=identity;
    if(args[1]=='create') {
      check(await gateway.submit(create,onlineVerified:true,userConfirmed:true),GatewayOutcome.accepted);
      check(await gateway.submit(create,onlineVerified:true,userConfirmed:true),GatewayOutcome.replay);
      // The request may commit while a local identity changes. Never report
      // success to the new session; the same original receipt resolves it.
      final uncertain=SharedLedgerCommand(owner:uid,operation:'dart-uncertain',transaction:'dart-uncertain-row',
          desired:SharedLedgerPosting(kind:'expense',amount:100,account:'cash',category:'food',
            eventMillis:1000,note:'uncertain fixture',allocations:{}));
      var checks=0;
      final changed=SharedGatewayClient(client,()=>++checks<=2?identity:const GatewayIdentity('other','generation2'),
          () async=>GatewayToken(identity,token));
      check(await changed.submit(uncertain,onlineVerified:true,userConfirmed:true),GatewayOutcome.unknown);
      check(await gateway.submit(uncertain,onlineVerified:true,userConfirmed:true),GatewayOutcome.replay);
    }else{
      check(await gateway.submit(edit,onlineVerified:true,userConfirmed:true),GatewayOutcome.replay);
      final stale=SharedLedgerCommand(owner:uid,operation:'new-stale',transaction:'shared-row',
          expected:SharedLedgerRecord('shared-create',old),desired:old);
      check(await gateway.submit(stale,onlineVerified:true,userConfirmed:true),GatewayOutcome.rejected);
      // Server sees other user's real emulator token, regardless of claimed owner.
      final foreign=SharedGatewayClient(client,()=>current,() async=>GatewayToken(identity,fixture['other'] as String));
      check(await foreign.submit(stale,onlineVerified:true,userConfirmed:true),GatewayOutcome.rejected);
    }
    print('Dart callable client confirmed ${args[1]}; no direct Firestore operation');
  }finally {client.close();}
}