import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'shared_gateway_client.dart';

/// Use only in synthetic demo integration. An app supplies its monotonic
/// auth/session generation and fresh online-verified state at submit time.
SharedGatewayClient syntheticFirebaseGatewayClient(
  FirebaseAuth auth, http.Client transport, String Function() generation,
) {
  if(auth.app.options.projectId!='demo-smart-pocket') {
    throw StateError('Demo project required');
  }
  GatewayIdentity? current() {
    final user=auth.currentUser;
    return user==null?null:GatewayIdentity(user.uid,generation());
  }
  return SharedGatewayClient(transport,current,() async {
    final before=current(), user=auth.currentUser;
    if(before==null||user==null) return null;
    final token=await user.getIdToken();
    return token==null||!before.same(current())?null:GatewayToken(before,token);
  });
}