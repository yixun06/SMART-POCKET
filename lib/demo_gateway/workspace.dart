import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'commands.dart';

/// Dedicated synthetic runtime. Neither the Auth nor the Firestore/Functions
/// transport accepts a host, project, API key or signed-in production session.
class DemoGatewayApi {
  DemoGatewayApi(this.httpClient);
  final http.Client httpClient;
  static const int firestorePort =
      bool.fromEnvironment('SMART_POCKET_DEMO_ALT_FIRESTORE') ? 18083 : 8080;
  static const collections = [
    'accounts',
    'categories',
    'transactions',
    'shortcuts',
    'budgets',
    'recurring_plans',
  ];
  String? _uid, _token;
  int _generation = 0;
  String? get owner => _uid;
  int get generation => _generation;
  Future<(int, Json)> _send(
    String verb,
    Uri uri,
    Json? body,
    String? bearer,
  ) async {
    if (uri.scheme != 'http' ||
        uri.host != '127.0.0.1' ||
        ![9099, firestorePort, 5001].contains(uri.port)) {
      throw StateError('Invalid demo origin.');
    }
    final r = http.Request(verb, uri)..followRedirects = false;
    if (body != null) {
      r.headers['Content-Type'] = 'application/json';
      r.body = jsonEncode(body);
    }
    if (bearer != null) r.headers['Authorization'] = 'Bearer $bearer';
    final resp = await httpClient.send(r).timeout(const Duration(seconds: 20));
    final b = await resp.stream.bytesToString().timeout(
      const Duration(seconds: 20),
    );
    if (b.length > 4000000) {
      throw const FormatException('Response exceeds demo bound.');
    }
    return (
      resp.statusCode,
      b.isEmpty ? <String, dynamic>{} : jsonDecode(b) as Json,
    );
  }

  Future<void> login(String email, String password) async {
    logout();
    if (!email.endsWith('@example.invalid') ||
        email.length > 190 ||
        password.isEmpty) {
      throw const FormatException(
        'Use an emulator fixture account, not a real sign-in.',
      );
    }
    final gen = _generation;
    final r = await _send(
      'POST',
      Uri.http(
        '127.0.0.1:9099',
        '/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword',
        {'key': 'demo'},
      ),
      {'email': email, 'password': password, 'returnSecureToken': true},
      null,
    );
    if (gen != _generation || r.$1 != 200) {
      throw StateError('Fixture sign-in failed.');
    }
    final uid = r.$2['localId'], token = r.$2['idToken'];
    if (uid is! String ||
        uid.isEmpty ||
        uid.contains('/') ||
        token is! String) {
      throw StateError('Invalid emulator identity.');
    }
    final claims = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))),
    );
    if (claims['aud'] != 'demo-smart-pocket' ||
        claims['iss'] != 'https://securetoken.google.com/demo-smart-pocket' ||
        claims['sub'] != uid ||
        claims['email'] != email) {
      throw StateError('Wrong emulator session.');
    }
    _uid = uid;
    _token = token;
  }

  void logout() {
    _generation++;
    _uid = null;
    _token = null;
  }

  dynamic _value(dynamic f) {
    if (f is! Map) throw const FormatException('Invalid document field.');
    if (f.containsKey('nullValue')) return null;
    if (f.containsKey('integerValue')) {
      return int.parse(f['integerValue'].toString());
    }
    for (final key in [
      'stringValue',
      'timestampValue',
      'doubleValue',
      'booleanValue',
    ]) {
      if (f.containsKey(key)) return f[key];
    }
    if (f.containsKey('mapValue')) {
      return _fields(f['mapValue']['fields'] ?? {});
    }
    if (f.containsKey('arrayValue')) {
      return [for (final v in f['arrayValue']['values'] ?? []) _value(v)];
    }
    // Unused future/opaque fields stay on the server. Never translate them into
    // mutations: commands intentionally include only their documented fields.
    return null;
  }

  Json _fields(Map f) => {
    for (final e in f.entries) e.key as String: _value(e.value),
  };
  Future<WorkspaceRows> read() async {
    final uid = _uid, gen = _generation, token = _token;
    if (uid == null || token == null) throw StateError('Sign in first.');
    final all = <String, Map<String, Json>>{};
    for (final col in collections) {
      final r = await _send(
        'GET',
        Uri.http(
          '127.0.0.1:$firestorePort',
          '/v1/projects/demo-smart-pocket/databases/(default)/documents/users/$uid/$col',
          {'pageSize': '1000'},
        ),
        null,
        token,
      );
      if (gen != _generation || r.$1 != 200 || r.$2['nextPageToken'] != null) {
        throw StateError('No complete current server view; do not submit.');
      }
      all[col] = {};
      for (final raw in r.$2['documents'] ?? []) {
        final name = raw['name'] as String,
            prefix =
                'projects/demo-smart-pocket/databases/(default)/documents/users/$uid/$col/';
        if (!name.startsWith(prefix)) {
          throw StateError('Unexpected server owner.');
        }
        final id = name.substring(prefix.length),
            fields = _fields(raw['fields'] ?? {});
        if (id.isEmpty ||
            id.contains('/') ||
            fields['user_id'] != uid ||
            (fields['_id'] != null && fields['_id'] != id)) {
          throw StateError('Identity review required.');
        }
        all[col]![id] = fields;
      }
    }
    return WorkspaceRows(uid, all);
  }

  /// Read-only quote. Its routing/order/warnings are produced server-side.
  Future<Json> quote(Proposal p) async {
    final token = _token, gen = _generation;
    if (p.route != Route.previewLazy || token == null || p.owner != owner) {
      throw StateError('No fixture owner.');
    }
    final r = await _send(
      'POST',
      Uri.http(
        '127.0.0.1:5001',
        '/demo-smart-pocket/us-central1/previewLazyLedger',
      ),
      {'data': p.data},
      token,
    );
    final result = r.$2['result'];
    if (gen != _generation || r.$1 != 200 || result is! Json) {
      throw const FormatException(
        'No eligible allocation. Nothing was submitted.',
      );
    }
    return result;
  }

  Future<CallResult> invoke(Proposal p) async {
    if (p.route == Route.previewLazy) {
      return const CallResult(
        CallState.blocked,
        'Review the server allocation before confirming.',
      );
    }
    final gen = _generation, tk = _token;
    if (tk == null || p.owner != _uid) {
      return const CallResult(CallState.blocked, 'Session changed.');
    }
    try {
      final r = await _send(
        'POST',
        Uri.http(
          '127.0.0.1:5001',
          '/demo-smart-pocket/us-central1/${p.route.function}',
        ),
        {'data': p.data},
        tk,
      );
      if (gen != _generation) {
        return const CallResult(
          CallState.unknown,
          'Session changed; the command may already have succeeded.',
        );
      }
      final x = r.$2['result'];
      if (r.$1 == 200 && x is Map) {
        if (p.route == Route.backupPreview) {
          final status = x['status'];
          if (status == 'Valid') {
            return const CallResult(
              CallState.accepted,
              'Backup validation: valid. Nothing restored.',
            );
          }
          if (status == 'Review') {
            final issues = x['issues'];
            final n = issues is List ? issues.length : 0;
            return CallResult(
              CallState.rejected,
              'Backup needs review ($n issues). Nothing restored.',
            );
          }
          return const CallResult(
            CallState.unknown,
            'Backup result not recognized. Nothing restored.',
          );
        }
        if (x['replay'] is bool) {
          return CallResult(
            x['replay'] == true ? CallState.replay : CallState.accepted,
            x['replay'] == true
                ? 'Already recorded. No duplicate effect.'
                : 'Recorded by the server.',
          );
        }
      }
      final code = r.$2['error']?['status'];
      if ([
        'FAILED_PRECONDITION',
        'INVALID_ARGUMENT',
        'PERMISSION_DENIED',
        'UNAUTHENTICATED',
        'NOT_FOUND',
      ].contains(code)) {
        return CallResult(
          CallState.rejected,
          'Server declined ($code). Refresh and review; no automatic retry.',
        );
      }
    } catch (_) {
      /* response may be lost after commit */
    }
    return const CallResult(
      CallState.unknown,
      'No confirmed result. Use the same saved operation to check again.',
    );
  }
}

enum CallState { accepted, replay, rejected, unknown, blocked }

class CallResult {
  const CallResult(this.state, this.message);
  final CallState state;
  final String message;
}

abstract interface class DemoJournal {
  Future<List<Proposal>> load(String uid);
  Future<void> save(Proposal proposal);
  Future<void> remove(Proposal proposal);
}

/// No live data, opaque auth token, or password in local storage. The posting
/// journal stores synthetic command contents only and survives restart.
class DemoEntryController {
  DemoEntryController(this.api, this.journal, {CommandBuilder? builder})
    : builder = builder ?? CommandBuilder();
  final DemoGatewayApi api;
  final DemoJournal journal;
  final CommandBuilder builder;
  WorkspaceRows? rows;
  DateTime? verifiedAt;
  bool _sending = false;
  final _age = Stopwatch();
  int _snapshotGeneration = -1;
  bool get fresh =>
      rows != null &&
      api.generation == _snapshotGeneration &&
      verifiedAt != null &&
      _age.isRunning &&
      _age.elapsed < const Duration(minutes: 2) &&
      DateTime.now().difference(verifiedAt!) < const Duration(minutes: 2);
  void clear() {
    _age.stop();
    _age.reset();
    rows = null;
    verifiedAt = null;
    _snapshotGeneration = -1;
  }

  Future<void> refresh() async {
    clear();
    final owner = api.owner, generation = api.generation;
    final snap = await api.read();
    if (owner == null ||
        generation != api.generation ||
        owner != api.owner ||
        snap.owner != owner) {
      throw StateError('Session changed during refresh.');
    }
    rows = snap;
    verifiedAt = DateTime.now();
    _age.start();
    _snapshotGeneration = api.generation;
  }

  Proposal review(Entry entry) {
    if (!fresh || rows!.owner != api.owner) {
      throw StateError('Refresh current server records first.');
    }
    return builder.prepare(rows!, entry);
  }

  Future<Proposal> reviewForConfirmation(Entry e) async {
    final p = review(e);
    if (p.route != Route.previewLazy) return p;
    final gen = api.generation, quote = await api.quote(p);
    if (!fresh || api.generation != gen || api.owner != p.owner) {
      throw StateError('Session changed.');
    }
    final order = quote['deductionOrder'],
        allocation = quote['allocation'],
        warnings = quote['fallbackWarnings'];
    if (quote.length != 4 ||
        !['detailed', 'reviewedStandalone'].contains(quote['mode']) ||
        order is! List ||
        order.isEmpty ||
        order.length > 10 ||
        order.toSet().length != order.length ||
        allocation is! Map ||
        allocation.length != order.length ||
        warnings is! List ||
        warnings.length > 1 ||
        warnings.any((v) => v is! String || v.length > 160)) {
      throw const FormatException('Unrecognized allocation.');
    }
    int sum = 0;
    for (final id in order) {
      if (id is! String ||
          allocation[id] is! int ||
          (allocation[id] as int) <= 0) {
        throw const FormatException('Invalid allocation amount.');
      }
      final account = rows!.row('accounts', id);
      if (account['archived'] == true ||
          account['type'] == 'investment' ||
          account['kind'] == 'investment') {
        throw const FormatException('Ineligible allocation.');
      }
      sum += allocation[id] as int;
    }
    if (sum != p.data['amount']) {
      throw const FormatException('Unbalanced preview.');
    }
    return Proposal(Route.lazy, {
      ...p.data,
      'transaction': builder.newID(),
      'preview': quote,
    }, p.summary);
  }

  Future<CallResult> confirm(
    Proposal p, {
    required bool userConfirmed,
    bool retry = false,
  }) async {
    if (p.route == Route.previewLazy ||
        _sending ||
        !userConfirmed ||
        !fresh ||
        api.owner != p.owner) {
      return const CallResult(
        CallState.blocked,
        'An explicit confirmation and current server view are required.',
      );
    }
    _sending = true;
    try {
      final generation = api.generation;
      final pending = await journal.load(p.owner);
      if (generation != api.generation || api.owner != p.owner) {
        return const CallResult(CallState.blocked, 'Session changed.');
      }
      final matches = pending.where((x) => x.id == p.id).toList();
      if (matches.any((x) => x.serialize() != p.serialize()) ||
          retry != matches.isNotEmpty ||
          (!retry && pending.isNotEmpty)) {
        return const CallResult(
          CallState.blocked,
          'Resolve the pending operation first.',
        );
      }
      await journal.save(p);
      if (api.generation != generation || api.owner != p.owner) {
        return const CallResult(
          CallState.blocked,
          'Session changed before send.',
        );
      }
      final result = await api.invoke(p);
      if (api.generation != generation || api.owner != p.owner) {
        return const CallResult(
          CallState.unknown,
          'Review the saved operation on the original account.',
        );
      }
      // A rejected retry cannot disprove a prior acceptance: retain the exact
      // operation until the server confirms it. Never invite a fresh duplicate.
      if (retry && result.state == CallState.rejected) {
        clear();
        return const CallResult(
          CallState.unknown,
          'The prior outcome is still unknown. Keep this operation for review; do not submit a replacement.',
        );
      }
      if ([
        CallState.accepted,
        CallState.replay,
        CallState.rejected,
      ].contains(result.state)) {
        await journal.remove(p);
      }
      clear();
      return result;
    } finally {
      _sending = false;
    }
  }
}
