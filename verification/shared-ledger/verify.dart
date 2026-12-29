import 'dart:convert';
import 'dart:io';
import '../../lib/data/services/shared_ledger_command_contract.dart';

SharedLedgerPosting posting(Map<String, dynamic> value) => SharedLedgerPosting(
  kind: value['kind'],
  amount: value['amount'],
  account: value['account'],
  target: value['target'],
  category: value['category'],
  eventMillis: value['eventMillis'],
  note: value['note'],
  allocations: Map<String, int>.from(value['allocations']),
);
void check(bool value) {
  if (!value) throw StateError('synthetic vector mismatch');
}

bool same(Map a, Map b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
void main(List<String> args) {
  final fixture =
      jsonDecode(File(args[0]).readAsStringSync()) as Map<String, dynamic>;
  final balances = Map<String, int>.from(fixture['initial']);
  final rows = <String, SharedLedgerRecord>{},
      history = <String, SharedLedgerRecord>{};
  final receipts = <String, SharedLedgerCommand>{};
  for (final raw in fixture['steps']) {
    final s = Map<String, dynamic>.from(raw);
    final r = SharedLedgerCommand(
      owner: fixture['owner'],
      operation: s['operation'],
      transaction: s['transaction'],
      expected: history[s['expected']],
      desired: s['desired'] == null
          ? null
          : posting(Map<String, dynamic>.from(s['desired'])),
    );
    final hex = r
        .canonicalBytes()
        .map((n) => n.toRadixString(16).padLeft(2, '0'))
        .join();
    if (s['operation'] == 'op1' && s['error'] == null)
      check(hex == fixture['firstCanonicalHex']);
    if (s['operation'] == 'unicode')
      check(hex == fixture['unicodeCanonicalHex']);
    final old = Map.of(balances);
    try {
      final p = planSharedLedger(
        r,
        actor: s['actor'] ?? fixture['owner'],
        current: rows[r.transaction],
        receipt: receipts[r.operation],
        balances: balances,
      );
      check(s['error'] == null);
      check(p.replay == (s['replay'] ?? false));
      if (!p.replay) {
        balances.addAll(p.balances);
        if (p.next == null) {
          rows.remove(r.transaction);
        } else {
          rows[r.transaction] = p.next!;
          history[r.operation] = p.next!;
        }
        receipts[r.operation] = r;
      } else {
        check(p.balances.isEmpty && same(old, balances));
      }
      if (s['expect'] != null) check(same(balances, s['expect']));
    } on LedgerContractError catch (e) {
      check(e.code == s['error'] && same(old, balances));
    }
  }
  check(
    !rows.containsKey('txn') &&
        balances['cash'] == 8100 &&
        balances['bank'] == 2500,
  );
  print('PASS: ${fixture['steps'].length} shared synthetic command steps');
}
