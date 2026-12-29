import 'dart:convert';
import 'dart:io';
import '../../lib/data/services/account_credentials.dart';

// Real Auth+Firestore emulators ONLY. No env/argument endpoint override, no tokens in logs.
const project = 'demo-smart-pocket-auth';
const auth = 'http://127.0.0.1:19299';
const store =
    'http://127.0.0.1:19280/v1/projects/$project/databases/(default)/documents';
final http = HttpClient()..connectionTimeout = const Duration(seconds: 8);

class RemoteFailure implements Exception {
  final int status;
  const RemoteFailure(this.status);
}

Future<Map<String, dynamic>> call(
  String method,
  String url, {
  Map<String, dynamic>? data,
  String? token,
}) async {
  final uri = Uri.parse(url);
  if (uri.scheme != 'http' ||
      uri.host != '127.0.0.1' ||
      ![19299, 19280].contains(uri.port))
    throw StateError('Non-loopback target');
  final r = await http.openUrl(method, uri);
  r.followRedirects = false;
  if (token != null) r.headers.set('Authorization', 'Bearer $token');
  if (data != null) {
    r.headers.contentType = ContentType.json;
    r.write(jsonEncode(data));
  }
  final response = await r.close().timeout(const Duration(seconds: 10));
  final raw = await utf8.decoder.bind(response).join();
  if (response.statusCode < 200 || response.statusCode >= 300)
    throw RemoteFailure(response.statusCode);
  return raw.isEmpty ? {} : jsonDecode(raw) as Map<String, dynamic>;
}

Future<Map<String, dynamic>> rpc(String name, Map<String, dynamic> data) =>
    call(
      'POST',
      '$auth/identitytoolkit.googleapis.com/v1/accounts:$name?key=demo-key',
      data: data,
    );

class Backend {
  String token = '';
  AccountIdentity? profile;
  int changes = 0, requests = 0, authCalls = 0;
  bool switchOwnerAfterReauth = false;
  void ensure(String uid) {
    if (profile?.uid != uid) throw const AccountCredentialError('session');
  }

  Future<void> login(String email, String pwd) async {
    final v = await rpc('signInWithPassword', {
      'email': email,
      'password': pwd,
      'returnSecureToken': true,
    });
    token = v['idToken'];
    await lookup();
  }

  Future<void> lookup() async {
    final v = await rpc('lookup', {'idToken': token}),
        u = (v['users'] as List).single;
    final p = (u['providerUserInfo'] as List? ?? []).cast<Map>();
    final g = p.where((i) => i['providerId'] == 'google.com');
    profile = AccountIdentity(
      u['localId'],
      p.map((i) => i['providerId'] as String).toSet(),
      g.isEmpty ? null : g.single['rawId'],
      u['email'],
      u['emailVerified'] == true,
    );
  }

  late final flow = AccountCredentials(
    current: () => profile,
    reauthenticate: (uid, pwd) async {
      ensure(uid);
      authCalls++;
      await login(profile!.email!, pwd);
      ensure(uid);
      if (switchOwnerAfterReauth)
        profile = const AccountIdentity(
          'other',
          {'password'},
          null,
          'other@example.invalid',
          false,
        );
    },
    sendVerification: (uid, email) async {
      ensure(uid);
      await rpc('sendOobCode', {
        'requestType': 'VERIFY_AND_CHANGE_EMAIL',
        'idToken': token,
        'newEmail': email,
      });
      requests++;
    },
    updatePassword: (uid, pwd) async {
      ensure(uid);
      final v = await rpc('update', {
        'idToken': token,
        'password': pwd,
        'returnSecureToken': true,
      });
      token = v['idToken'];
    },
    reload: (uid) async {
      ensure(uid);
      await lookup();
      ensure(uid);
    },
    mirrorEmail: (uid, email) async {
      ensure(uid);
      await call(
        'PATCH',
        '$store/users/$uid?updateMask.fieldPaths=email',
        token: token,
        data: {
          'fields': {
            'email': {'stringValue': email},
          },
        },
      );
      changes++;
    },
  );
  Future<String> code(String type) async {
    final all = await call(
      'GET',
      '$auth/emulator/v1/projects/$project/oobCodes',
    );
    final match = (all['oobCodes'] as List).where(
      (e) => e['requestType'] == type,
    );
    if (match.isEmpty) throw StateError('Expected emulator OOB type ' + type);
    return match.last['oobCode'];
  }

  Future<String> email(String uid) async {
    final v = await call('GET', '$store/users/$uid', token: 'owner');
    return v['fields']['email']['stringValue'];
  }
}

void verify(bool x, String label) {
  if (!x) throw StateError(label);
  print('PASS ' + label);
}

Future<void> fails(
  Future<void> Function() action,
  String label, {
  String? code,
}) async {
  bool caught = false;
  try {
    await action();
  } on AccountCredentialError catch (e) {
    caught = code == null || code == e.code;
  } on RemoteFailure {
    caught = code == null;
  }
  verify(caught, label);
}

Future<void> main() async {
  const old = 'old@example.invalid',
      fresh = 'changed@example.invalid',
      pw = 'Synthetic12345!',
      next = 'Updated12345!';
  final b = Backend();
  try {
    final v = await rpc('signUp', {
      'email': old,
      'password': pw,
      'returnSecureToken': true,
    });
    b.token = v['idToken'];
    await b.lookup();
    final uid = b.profile!.uid;
    await rpc('sendOobCode', {
      'requestType': 'VERIFY_EMAIL',
      'idToken': b.token,
    });
    await rpc('update', {'oobCode': await b.code('VERIFY_EMAIL')});
    await b.login(old, pw);
    await call(
      'PATCH',
      '$store/users/$uid',
      token: 'owner',
      data: {
        'fields': {
          'email': {'stringValue': old},
          'sentinel': {'integerValue': '7'},
        },
      },
    );
    await fails(
      () => b.flow.requestEmail(uid, fresh, 'Wrong12345!'),
      'wrong password does not send email',
    );
    verify(
      b.requests == 0 && await b.email(uid) == old,
      'wrong-password profile unchanged',
    );
    await b.flow.requestEmail(uid, fresh, pw);
    verify(
      await b.email(uid) == old && b.requests == 1,
      'verification requested, no early profile write',
    );
    verify(
      !await b.flow.refreshVerifiedEmail(uid, expected: fresh) &&
          b.changes == 0,
      'unconfirmed request remains pending',
    );
    await fails(
      () => call(
        'PATCH',
        '$store/users/$uid?updateMask.fieldPaths=email',
        token: b.token,
        data: {
          'fields': {
            'email': {'stringValue': fresh},
          },
        },
      ),
      'emulator rule refuses unverified replacement',
    );
    final oob = await b.code('VERIFY_AND_CHANGE_EMAIL');
    await rpc('update', {'oobCode': oob});
    verify(await b.email(uid) == old, 'link alone does not write profile');
    await b.login(fresh, pw);
    verify(
      b.profile!.uid == uid &&
          await b.flow.refreshVerifiedEmail(uid, expected: fresh) &&
          await b.email(uid) == fresh,
      'verified Firebase identity mirrored only after refresh',
    );
    final doc = await call('GET', '$store/users/$uid', token: 'owner');
    verify(
      doc['fields']['sentinel']['integerValue'] == '7',
      'profile unknown fields preserved',
    );
    await fails(
      () => rpc('update', {'oobCode': oob}),
      'consumed verification code rejected',
    );
    b.switchOwnerAfterReauth = true;
    await fails(
      () => b.flow.changePassword(uid, pw, next),
      'owner change between reauth and mutation blocks action',
      code: 'session',
    );
    b.switchOwnerAfterReauth = false;
    await b.login(fresh, pw);
    await b.flow.changePassword(uid, pw, next);
    await fails(
      () => b.login(fresh, pw),
      'old password invalid after explicit password change',
    );
    await b.login(fresh, next);
    verify(b.profile!.uid == uid, 'new password retains original UID');
    final gt = jsonEncode({
      'sub': 'fixture-google-auth-policy',
      'email': 'google@example.invalid',
      'email_verified': true,
    });
    final u = await rpc('signInWithIdp', {
      'postBody': Uri(
        queryParameters: {'providerId': 'google.com', 'id_token': gt},
      ).query,
      'requestUri': 'http://localhost',
      'returnSecureToken': true,
    });
    b.token = u['idToken'];
    await b.lookup();
    final g = b.profile!, before = b.authCalls;
    await fails(
      () => b.flow.changePassword(g.uid, pw, next),
      'Google-only password flow not offered',
      code: 'provider',
    );
    await fails(
      () => b.flow.requestEmail(g.uid, fresh, pw),
      'Google-only email flow not offered',
      code: 'provider',
    );
    verify(
      b.authCalls == before && g.googleSubject == 'fixture-google-auth-policy',
      'Google-only flow does not seek password or link providers',
    );
  } finally {
    http.close(force: true);
  }
}
