import 'dart:convert';

// Pure command contract, no Firestore SDK or live mutations.
// Read account, live transaction and immutable receipt inside the same
// runTransaction; if planning succeeds, commit all updates and receipt together.
class LedgerContractError implements Exception {
  final String code;
  const LedgerContractError(this.code);
}

class SharedLedgerPosting {
  final String kind, account, category, note;
  final int amount, eventMillis;
  final String? target;
  final Map<String, int> allocations;
  const SharedLedgerPosting({
    required this.kind,
    required this.amount,
    required this.account,
    this.target,
    required this.category,
    required this.eventMillis,
    required this.note,
    required this.allocations,
  });
  static const cap = 100000000000;
  Map<String, int> effect() {
    if (amount <= 0 ||
        amount > cap ||
        !validID(account) ||
        eventMillis <= 0 ||
        note.runes.fold(
              0,
              (n, r) =>
                  n +
                  (r < 128
                      ? 1
                      : r < 2048
                      ? 2
                      : r < 65536
                      ? 3
                      : 4),
            ) >
            512) {
      throw const LedgerContractError('invalid');
    }
    if (kind == 'transfer') {
      if (target == null ||
          !validID(target!) ||
          target == account ||
          allocations.isNotEmpty ||
          category != 'transfer')
        throw const LedgerContractError('invalid');
      return {account: -amount, target!: amount};
    }
    if (!['expense', 'income'].contains(kind) ||
        target != null ||
        !validID(category) ||
        allocations.length > 10)
      throw const LedgerContractError('invalid');
    final split = allocations.isEmpty ? {account: amount} : allocations;
    if (!split.containsKey(account) ||
        split.entries.any(
          (e) => !validID(e.key) || e.value <= 0 || e.value > cap,
        ) ||
        split.values.fold(0, (n, v) => n + v) != amount)
      throw const LedgerContractError('invalid');
    return split.map((k, v) => MapEntry(k, kind == 'income' ? v : -v));
  }

  bool same(SharedLedgerPosting? other) =>
      other != null &&
      kind == other.kind &&
      amount == other.amount &&
      account == other.account &&
      target == other.target &&
      category == other.category &&
      eventMillis == other.eventMillis &&
      note == other.note &&
      allocations.length == other.allocations.length &&
      allocations.entries.every((e) => other.allocations[e.key] == e.value);
}

bool validID(String value) =>
    value.isNotEmpty &&
    value.runes.fold(
          0,
          (n, r) =>
              n +
              (r < 128
                  ? 1
                  : r < 2048
                  ? 2
                  : r < 65536
                  ? 3
                  : 4),
        ) <=
        512 &&
    !value.contains('/') &&
    value != '.' &&
    value != '..';

class SharedLedgerRecord {
  final String revision;
  final SharedLedgerPosting posting;
  const SharedLedgerRecord(this.revision, this.posting);
  bool same(SharedLedgerRecord? other) =>
      other != null &&
      revision == other.revision &&
      posting.same(other.posting);
}

bool recordEquals(SharedLedgerRecord? a, SharedLedgerRecord? b) =>
    a == null ? b == null : a.same(b);

class SharedLedgerCommand {
  final String owner, operation, transaction;
  final SharedLedgerRecord? expected;
  final SharedLedgerPosting? desired;
  const SharedLedgerCommand({
    required this.owner,
    required this.operation,
    required this.transaction,
    this.expected,
    this.desired,
  });
  bool same(SharedLedgerCommand other) =>
      owner == other.owner &&
      operation == other.operation &&
      transaction == other.transaction &&
      recordEquals(expected, other.expected) &&
      (desired == null ? other.desired == null : desired!.same(other.desired));
}

class SharedLedgerPlan {
  final bool replay;
  final Map<String, int> balances;
  final SharedLedgerRecord? next;
  const SharedLedgerPlan(this.replay, this.balances, this.next);
}

SharedLedgerPlan planSharedLedger(
  SharedLedgerCommand r, {
  required String? actor,
  required SharedLedgerRecord? current,
  required SharedLedgerCommand? receipt,
  required Map<String, int> balances,
}) {
  if (actor != r.owner || !validID(r.owner))
    throw const LedgerContractError('ownerMismatch');
  if (!validID(r.operation) ||
      !validID(r.transaction) ||
      (r.expected == null && r.desired == null))
    throw const LedgerContractError('invalid');
  if (receipt != null) {
    if (!receipt.same(r)) throw const LedgerContractError('conflict');
    return SharedLedgerPlan(true, {}, current);
  }
  if (!recordEquals(current, r.expected))
    throw const LedgerContractError('conflict');
  final old = current?.posting.effect() ?? <String, int>{};
  final next = r.desired?.effect() ?? <String, int>{};
  final updates = <String, int>{};
  for (final id in {...old.keys, ...next.keys}) {
    final balance = balances[id];
    if (balance == null) throw const LedgerContractError('missingAccount');
    if (balance < 0 || balance > SharedLedgerPosting.cap)
      throw const LedgerContractError('invalid');
    final updated = balance + (next[id] ?? 0) - (old[id] ?? 0);
    if (updated < 0) throw const LedgerContractError('insufficient');
    if (updated > SharedLedgerPosting.cap)
      throw const LedgerContractError('invalid');
    updates[id] = updated;
  }
  return SharedLedgerPlan(
    false,
    updates,
    r.desired == null ? null : SharedLedgerRecord(r.operation, r.desired!),
  );
}

extension SharedLedgerCanonical on SharedLedgerCommand {
  List<int> canonicalBytes() {
    final output = <int>[];
    void field(String? text) {
      if (text == null) {
        output.addAll(ascii.encode('-1:'));
        return;
      }
      final bytes = utf8.encode(text);
      output.addAll(ascii.encode('${bytes.length}:'));
      output.addAll(bytes);
    }

    void posting(SharedLedgerPosting? p) {
      if (p == null) {
        field(null);
        return;
      }
      field(p.kind);
      field(p.amount.toString());
      field(p.account);
      field(p.target);
      field(p.category);
      field(p.eventMillis.toString());
      field(p.note);
      field(p.allocations.length.toString());
      final keys = p.allocations.keys.toList()
        ..sort((a, b) {
          final x = utf8.encode(a), y = utf8.encode(b);
          for (var i = 0; i < x.length && i < y.length; i++) {
            final n = x[i] - y[i];
            if (n != 0) return n;
          }
          return x.length - y.length;
        });
      for (final k in keys) {
        field(k);
        field(p.allocations[k].toString());
      }
    }

    field('v1');
    field(owner);
    field(operation);
    field(transaction);
    field(expected?.revision);
    posting(expected?.posting);
    posting(desired);
    return output;
  }
}
