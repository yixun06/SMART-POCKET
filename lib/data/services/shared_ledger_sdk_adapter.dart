import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:crypto/crypto.dart';
import 'shared_ledger_command_contract.dart';

// Demo emulator candidate only, never wired into either application's UI.
class SharedLedgerSDKAdapter {
  final FirebaseFirestore db;
  final FirebaseAuth auth;
  SharedLedgerSDKAdapter(this.db, this.auth);
  void _verify(String owner) {
    if (db.app.options.projectId != 'demo-smart-pocket' ||
        auth.app.options.projectId != 'demo-smart-pocket' ||
        db.settings.host != '127.0.0.1:8080' ||
        db.settings.sslEnabled != false ||
        auth.currentUser?.uid != owner ||
        !validID(owner))
      throw const LedgerContractError('ownerMismatch');
  }

  int _minor(Object? raw) {
    if (raw is! num || !raw.isFinite)
      throw const LedgerContractError('invalid');
    final n = raw * 100;
    if (n.abs() > 100000000000 || (n - n.round()).abs() >= .00001)
      throw const LedgerContractError('invalid');
    return n.round();
  }

  SharedLedgerRecord? _record(
    Map<String, dynamic>? data,
    SharedLedgerCommand r,
  ) {
    if (data == null) return null;
    final revision = data['command_revision'],
        timestamp = data['datetime'],
        note = data['note'];
    if (data['_id'] != r.transaction ||
        data['user_id'] != r.owner ||
        revision is! String ||
        !validID(revision) ||
        timestamp is! Timestamp ||
        timestamp.nanoseconds % 1000000 != 0 ||
        note is! String)
      throw const LedgerContractError('conflict');
    Map<String, int> split(Object? raw) {
      if (raw == null) return {};
      if (raw is! Map) throw const LedgerContractError('invalid');
      return raw.map((k, v) => MapEntry(k as String, _minor(v)));
    }

    final a = split(data['splits']), b = split(data['split_details']);
    if (a.length != b.length || !a.entries.every((e) => b[e.key] == e.value))
      throw const LedgerContractError('conflict');
    final posting = SharedLedgerPosting(
      kind: data['type'] as String,
      amount: _minor(data['amount']),
      account: data['account_id'] as String,
      target: data['to_account_id'] as String?,
      category: data['category_id'] as String,
      eventMillis: timestamp.seconds * 1000 + timestamp.nanoseconds ~/ 1000000,
      note: note,
      allocations: a,
    );
    posting.effect();
    return SharedLedgerRecord(revision, posting);
  }

  Future<bool> execute(SharedLedgerCommand r) async {
    _verify(r.owner);
    if (!validID(r.operation) || !validID(r.transaction))
      throw const LedgerContractError('invalid');
    final digest = sha256.convert(r.canonicalBytes()).toString();
    final user = db.collection('users').doc(r.owner);
    final receipt = user.collection('ledger_command_receipts').doc(r.operation);
    final row = user.collection('transactions').doc(r.transaction);
    return db.runTransaction<bool>((transaction) async {
      _verify(r.owner);
      final received = await transaction.get(receipt);
      if (received.exists) {
        final d = received.data()!;
        if (d['digest'] != digest ||
            d['owner'] != r.owner ||
            d['transaction_id'] != r.transaction)
          throw const LedgerContractError('conflict');
        return true;
      }
      final existing = await transaction.get(row);
      final current = _record(existing.data(), r);
      final old = current?.posting.effect() ?? <String, int>{},
          next = r.desired?.effect() ?? <String, int>{};
      final desired = r.desired;
      if (desired != null && desired.kind != 'transfer') {
        final d = (await transaction.get(
          user.collection('categories').doc(desired.category),
        )).data();
        if (d == null || d['user_id'] != r.owner || d['type'] != desired.kind)
          throw const LedgerContractError('invalid');
      }
      final accounts = user.collection('accounts'), balances = <String, int>{};
      for (final id in {...old.keys, ...next.keys}) {
        final d = (await transaction.get(accounts.doc(id))).data();
        if (d == null) throw const LedgerContractError('missingAccount');
        if (d['user_id'] != r.owner || d['type'] == 'investment')
          throw const LedgerContractError('ownerMismatch');
        balances[id] = _minor(d['balance']);
      }
      final plan = planSharedLedger(
        r,
        actor: auth.currentUser?.uid,
        current: current,
        receipt: null,
        balances: balances,
      );
      _verify(r.owner);
      for (final e in plan.balances.entries) {
        transaction.update(accounts.doc(e.key), {
          'balance': e.value / 100,
          'updated_at': FieldValue.serverTimestamp(),
        });
      }
      final p = plan.next?.posting;
      if (p == null) {
        transaction.delete(row);
      } else {
        final splits = p.allocations.map((k, v) => MapEntry(k, v / 100));
        final data = <String, dynamic>{
          '_id': r.transaction,
          'user_id': r.owner,
          'command_revision': r.operation,
          'account_id': p.account,
          'category_id': p.category,
          'type': p.kind,
          'amount': p.amount / 100,
          'note': p.note,
          'datetime': Timestamp.fromMillisecondsSinceEpoch(p.eventMillis),
          'updated_at': FieldValue.serverTimestamp(),
        };
        if (existing.exists) {
          data['to_account_id'] = p.target ?? FieldValue.delete();
          data['splits'] = splits.isEmpty ? FieldValue.delete() : splits;
          data['split_details'] = splits.isEmpty ? FieldValue.delete() : splits;
          transaction.update(row, data);
        } else {
          if (p.target != null) data['to_account_id'] = p.target;
          if (splits.isNotEmpty) {
            data['splits'] = splits;
            data['split_details'] = splits;
          }
          data['created_at'] = FieldValue.serverTimestamp();
          data['source'] = 'manual';
          transaction.set(row, data);
        }
      }
      transaction.set(receipt, {
        'version': 1,
        'owner': r.owner,
        'transaction_id': r.transaction,
        'digest': digest,
        'created_at': FieldValue.serverTimestamp(),
      });
      return false;
    });
  }
}
