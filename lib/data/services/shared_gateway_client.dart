import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'shared_ledger_command_contract.dart';

enum GatewayOutcome { accepted, replay, rejected, unknown, blocked }
class GatewayResult {
  final GatewayOutcome outcome;
  final String reason;
  const GatewayResult(this.outcome, this.reason);
}
class GatewayIdentity {
  final String uid, generation;
  const GatewayIdentity(this.uid, this.generation);
  bool same(GatewayIdentity? other) =>
      other != null && uid == other.uid && generation == other.generation;
}
class GatewayToken {
  final GatewayIdentity identity;
  final String value;
  const GatewayToken(this.identity, this.value);
}

/// Demo-only transport. No Firestore writes and no automatic retry. The caller
/// must keep operation ID and draft locally until accepted/replay is confirmed
/// by the server. Unknown means a request may have committed; resolve via same ID.
class SharedGatewayClient {
  final http.Client transport;
  final GatewayIdentity? Function() identity;
  final Future<GatewayToken?> Function() verifiedToken;
  SharedGatewayClient(this.transport, this.identity, this.verifiedToken);
  static final endpoint = Uri.parse(
      'http://127.0.0.1:5001/demo-smart-pocket/us-central1/submitLedgerCommand');

  Map<String, Object?>? _posting(SharedLedgerPosting? p) => p == null ? null : {
    'kind':p.kind, 'amount':p.amount, 'account':p.account, 'target':p.target,
    'category':p.category, 'eventMillis':p.eventMillis, 'note':p.note,
    'allocations':p.allocations,
  };

  Future<GatewayResult> submit(SharedLedgerCommand cmd, {
    required bool onlineVerified, required bool userConfirmed,
  }) async {
    if (!onlineVerified || !userConfirmed) {
      return const GatewayResult(GatewayOutcome.blocked, 'reviewOnline');
    }
    final original=identity();
    if(original==null || original.uid!=cmd.owner || !validID(cmd.owner) ||
       !validID(cmd.operation) || !validID(cmd.transaction) ||
       (cmd.expected==null && cmd.desired==null)) {
      return const GatewayResult(GatewayOutcome.blocked, 'ownerOrCommand');
    }
    try {
      cmd.expected?.posting.effect(); cmd.desired?.effect();
    } on LedgerContractError {
      return const GatewayResult(GatewayOutcome.blocked, 'invalidCommand');
    }
    final body=jsonEncode({'data':{
      'owner':cmd.owner, 'operation':cmd.operation, 'transaction':cmd.transaction,
      'expected':cmd.expected==null?null:{
        'revision':cmd.expected!.revision, 'posting':_posting(cmd.expected!.posting)},
      'desired':_posting(cmd.desired),
    }});
    GatewayToken? token;
    try { token=await verifiedToken().timeout(const Duration(seconds:15)); }
    catch (_) { return const GatewayResult(GatewayOutcome.blocked,'authUnavailable'); }
    if (token==null || token.value.isEmpty || !original.same(token.identity) ||
        !original.same(identity())) {
      return const GatewayResult(GatewayOutcome.blocked,'sessionChanged');
    }
    try {
      final request=http.Request('POST',endpoint)..followRedirects=false
        ..headers.addAll({'Authorization':'Bearer ${token.value}',
          'Content-Type':'application/json'})
        ..body=body;
      final streamed=await transport.send(request).timeout(const Duration(seconds:15));
      final response=await http.Response.fromStream(streamed).timeout(const Duration(seconds:15));
      if (!original.same(identity())) {
        return const GatewayResult(GatewayOutcome.unknown,'sessionChanged');
      }
      final data=jsonDecode(response.body);
      if(response.statusCode==200 && data is Map && data['result'] is Map) {
        final replay=data['result']['replay'];
        if(replay is bool) return GatewayResult(
          replay?GatewayOutcome.replay:GatewayOutcome.accepted,'serverConfirmed');
      }
      if(data is Map && data['error'] is Map) {
        final code=data['error']['status'];
        if(code=='FAILED_PRECONDITION') return const GatewayResult(GatewayOutcome.rejected,'refreshAndReview');
        if(code=='INVALID_ARGUMENT') return const GatewayResult(GatewayOutcome.rejected,'invalidCommand');
        if(code=='PERMISSION_DENIED'||code=='UNAUTHENTICATED') return const GatewayResult(GatewayOutcome.rejected,'authorization');
      }
      return const GatewayResult(GatewayOutcome.unknown,'checkReceipt');
    } catch (_) {
      return const GatewayResult(GatewayOutcome.unknown,'checkReceipt');
    }
  }
}