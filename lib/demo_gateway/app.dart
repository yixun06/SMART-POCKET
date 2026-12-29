// Dedicated, opt-in emulator workspace. No real Firebase initialization here.
import 'dart:convert';
import 'package:flutter/material.dart' hide Action, Route;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'commands.dart';
import 'workspace.dart';

class FixtureJournal implements DemoJournal {
  final prefs = SharedPreferencesAsync();
  String prefix(String uid) => 'demo_gateway/v1/${Uri.encodeComponent(uid)}/';
  String key(Proposal p) => prefix(p.owner) + Uri.encodeComponent(p.id);
  @override
  Future<List<Proposal>> load(String uid) async {
    final keys = await prefs.getKeys();
    final out = <Proposal>[];
    for (final k in keys.where((k) => k.startsWith(prefix(uid)))) {
      final value = await prefs.getString(k);
      if (value != null) out.add(Proposal.restore(value, uid));
    }
    return out;
  }

  @override
  Future<void> save(Proposal p) async {
    final prior = await prefs.getString(key(p));
    if (prior != null && prior != p.serialize()) {
      throw StateError('Pending command mismatch.');
    }
    await prefs.setString(key(p), p.serialize());
    if (await prefs.getString(key(p)) != p.serialize()) {
      throw StateError('Pending command could not be saved.');
    }
  }

  @override
  Future<void> remove(Proposal p) => prefs.remove(key(p));
}

class SmartPocketGatewayDemo extends StatefulWidget {
  const SmartPocketGatewayDemo({super.key, this.controller});
  final DemoEntryController? controller;
  @override
  State<SmartPocketGatewayDemo> createState() => _DemoState();
}

class _DemoState extends State<SmartPocketGatewayDemo> {
  final net = http.Client();
  late final ctrl =
      widget.controller ??
      DemoEntryController(DemoGatewayApi(net), FixtureJournal());
  @override
  void dispose() {
    net.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      MaterialApp(home: DemoWorkspaceView(controller: ctrl));
}

class DemoWorkspaceView extends StatefulWidget {
  const DemoWorkspaceView({super.key, required this.controller});
  final DemoEntryController controller;
  @override
  State<DemoWorkspaceView> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<DemoWorkspaceView> {
  DemoEntryController get c => widget.controller;
  final email = TextEditingController(),
      pass = TextEditingController(),
      amount = TextEditingController(),
      note = TextEditingController(),
      month = TextEditingController(),
      start = TextEditingController(),
      end = TextEditingController(),
      interval = TextEditingController(text: '1');
  String msg = '',
      row = '',
      account = '',
      target = '',
      category = '',
      kind = 'expense',
      atype = 'cash',
      tag = 'daily_use';
  Action action = Action.expense;
  bool busy = false;
  List<Proposal> pending = [];
  @override
  void dispose() {
    for (final f in [email, pass, amount, note, month, start, end, interval]) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> run(Future<void> Function() fn) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await fn();
    } on FormatException catch (e) {
      msg = e.message;
    } catch (_) {
      msg =
          'Could not finish. Refresh or resolve the saved operation; nothing is retried automatically.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> reload() async {
    await c.refresh();
    pending = await c.journal.load(c.api.owner!);
  }

  String draftKey(String owner) =>
      'demo_draft/v1/${Uri.encodeComponent(owner)}';
  Future<void> saveFixtureDraft() async {
    final uid = c.api.owner;
    if (uid == null || ![Action.expense, Action.income].contains(action)) {
      return;
    }
    final value = jsonEncode({
      'action': action.name,
      'amount': amount.text,
      'note': note.text,
    });
    if (value.length > 8000) throw const FormatException('Draft too large.');
    await SharedPreferencesAsync().setString(draftKey(uid), value);
    msg = 'Synthetic draft saved on this device only; no request was sent.';
  }

  Future<void> openFixtureDraft() async {
    final uid = c.api.owner;
    if (uid == null) return;
    final prefs = SharedPreferencesAsync(),
        value = await prefs.getString(draftKey(uid));
    if (c.api.owner != uid) return;
    if (value == null) {
      msg = 'No saved draft for this fixture account.';
      return;
    }
    final d = jsonDecode(value) as Json;
    if (!['expense', 'income'].contains(d['action'])) {
      throw const FormatException('Unrecognized draft.');
    }
    reset();
    action = Action.values.byName(d['action']);
    amount.text = d['amount'];
    note.text = d['note'];
    // Draft is never a prepared command. User must reselect current references
    // from server and open a fresh review. Consume only on explicit open.
    await prefs.remove(draftKey(uid));
    msg = 'Draft opened. Select current account and category, then review.';
  }

  void reset() {
    row = account = target = category = '';
    amount.clear();
    note.clear();
    month.clear();
    start.clear();
    end.clear();
    interval.text = '1';
  }

  Future<void> approve(Proposal p, {bool retry = false}) async {
    if (!mounted) return;
    final data = p.data;
    String name(String col, dynamic id) {
      if (id is! String) return '';
      final d = c.rows?.collections[col]?[id];
      return (d?['name'] ?? d?['label'] ?? id).toString();
    }

    final d = data['desired'];
    final lines = <String>[p.summary];
    if (p.route == Route.lazy) {
      final q = data['preview'];
      lines.add('Server-proposed allocation, in order:');
      for (final id in q['deductionOrder']) {
        lines.add(
          '${name('accounts', id)}: RM ' +
              (q['allocation'][id] / 100).toStringAsFixed(2),
        );
      }
      for (final warning in q['fallbackWarnings']) {
        lines.add('Warning: $warning');
      }
    }
    if (data['expected'] is Map && data['expected']['posting'] is Map) {
      final old = data['expected']['posting'];
      lines.add(
        'Original amount: RM ${(old['amount'] / 100).toStringAsFixed(2)}',
      );
      lines.add('Original account: ${name('accounts', old['account'])}');
    }
    if (data['account'] != null) {
      lines.add('Account: ${name('accounts', data['account'])}');
    }
    if (d is Map) {
      if (d['account'] != null) {
        lines.add('From: ${name('accounts', d['account'])}');
      }
      if (d['target'] != null) {
        lines.add('To: ${name('accounts', d['target'])}');
      }
      if (d['category'] != null) {
        lines.add('Category: ${name('categories', d['category'])}');
      }
      if (d['name'] != null || d['label'] != null) {
        lines.add('Name: ${d['name'] ?? d['label']}');
      }
      if (d['amount'] is int) {
        lines.add('Amount: RM ${(d['amount'] / 100).toStringAsFixed(2)}');
      }
      if (d['note'] is String && d['note'] != '') {
        lines.add('Note: ${d['note']}');
      }
    }
    if (data['target'] is int) {
      lines.add('New balance: RM ${(data['target'] / 100).toStringAsFixed(2)}');
    }
    if (data['expected'] is Map && data['expected']['minor'] is int) {
      lines.add(
        'Current balance: RM ${(data['expected']['minor'] / 100).toStringAsFixed(2)}',
      );
    }
    if (data['transaction'] != null && data['expected'] is Map) {
      lines.add(
        'Existing transaction: ${name('transactions', data['transaction'])}',
      );
    }
    if (data['category'] != null) {
      lines.add('Category: ${name('categories', data['category'])}');
    }
    if (data['target'] is String) {
      lines.add('Reassign to: ${name('categories', data['target'])}');
    }
    if (data.containsKey('month')) lines.add('Month: ${data['month']}');
    if (data.containsKey('shortcut')) {
      lines.add('Shortcut: ${name('shortcuts', data['shortcut'])}');
    }
    if (data.containsKey('plan')) {
      lines.add('Plan: ${name('recurring_plans', data['plan'])}');
    }
    if (data.containsKey('amount') && data['amount'] is int) {
      lines.add('Amount: RM ${(data['amount'] / 100).toStringAsFixed(2)}');
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          retry
              ? 'Check the same operation'
              : 'Review shared demo ledger change',
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(lines.join('\n')),
              const SizedBox(height: 12),
              ExpansionTile(
                title: const Text('Exact request details'),
                children: [
                  SelectableText(
                    const JsonEncoder.withIndent(
                      '  ',
                    ).convert(Map.of(data)..remove('owner')),
                  ),
                ],
              ),
              const Text(
                'Only the synthetic shared ledger is involved. The personal local ledger stays separate.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm-demo-command'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(retry ? 'Check same ID' : 'Confirm'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final r = await c.confirm(p, userConfirmed: true, retry: retry);
    msg = r.message;
    if (c.api.owner != null) {
      pending = await c.journal.load(c.api.owner!);
      try {
        await reload();
      } catch (_) {
        msg += ' The refreshed server view is not available.';
      }
    }
  }

  Widget field(String label, TextEditingController t, {bool secret = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          key: Key('demo-$label'),
          controller: t,
          obscureText: secret,
          autocorrect: false,
          enableSuggestions: !secret,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
        ),
      );
  Widget menu(
    String label,
    String current,
    Map<String, String> options,
    ValueChanged<String> change,
  ) => DropdownButtonFormField<String>(
    key: ValueKey(
      label + action.name + kind + options.keys.join('/') + current,
    ),
    initialValue: options.containsKey(current) ? current : null,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: options.entries
        .map(
          (e) => DropdownMenuItem(
            value: e.key,
            child: Text(e.value, overflow: TextOverflow.ellipsis),
          ),
        )
        .toList(),
    onChanged: busy ? null : (v) => setState(() => change(v ?? '')),
  );
  Map<String, String> choices(
    String col, {
    String? matching,
    bool active = true,
    bool source = false,
  }) {
    final entries =
        c.rows?.collections[col]?.entries ?? <MapEntry<String, Json>>[];
    return {
      for (final x in entries)
        if ((!active || x.value['archived'] != true) &&
            (matching == null || x.value['type'] == matching) &&
            (!source || x.value['type'] != 'investment'))
          x.key:
              '${x.value['name'] ?? x.value['label'] ?? x.value['note'] ?? x.key} · ${x.key}',
    };
  }

  bool one(List<Action> list) => list.contains(action);
  String? get rowCol {
    if (one([Action.editNote, Action.editAmount, Action.deleteTransaction])) {
      return 'transactions';
    }
    if (one([
      Action.adjustment,
      Action.valuation,
      Action.archiveAccount,
      Action.deleteAccount,
    ])) {
      return 'accounts';
    }
    if (one([
      Action.renameCategory,
      Action.archiveCategory,
      Action.deleteCategory,
      Action.reassignCategory,
    ])) {
      return 'categories';
    }
    if (one([Action.renameShortcut, Action.removeShortcut])) return 'shortcuts';
    if (one([Action.pauseRecurring, Action.runDue])) return 'recurring_plans';
    return null;
  }

  Entry entry() => Entry(
    action: action,
    row: row,
    account: account,
    target: target,
    category: category,
    amount: amount.text,
    text: note.text,
    kind: kind,
    accountType: atype,
    tag: tag,
    month: month.text,
    startDay: start.text,
    endDay: end.text,
    interval: int.tryParse(interval.text) ?? 0,
  );
  @override
  Widget build(BuildContext context) {
    final signed = c.api.owner != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Smart Pocket · Demo cloud'),
        actions: [
          if (signed)
            IconButton(
              tooltip: 'Sign out',
              icon: const Icon(Icons.logout),
              onPressed: busy
                  ? null
                  : () => setState(() {
                      c.api.logout();
                      c.clear();
                      pending = [];
                      reset();
                      email.clear();
                      pass.clear();
                      msg = '';
                    }),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Shared emulator ledger',
              style: TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
            ),
            const Text(
              'Demo only. No production account, sync, backup or local ledger is opened.',
            ),
            const SizedBox(height: 18),
            if (!signed) ...[
              field('Fixture email', email),
              field('Fixture password', pass, secret: true),
              FilledButton(
                onPressed: busy
                    ? null
                    : () => run(() async {
                        final v = pass.text;
                        pass.clear();
                        await c.api.login(email.text.trim(), v);
                        await reload();
                        msg = 'Emulator session ready.';
                      }),
                child: const Text('Sign in to emulator'),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      c.fresh
                          ? 'Current server snapshot'
                          : 'Offline / refresh required',
                    ),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => run(() async {
                            await reload();
                            msg = 'Current owner snapshot loaded.';
                          }),
                    child: const Text('Refresh'),
                  ),
                ],
              ),
              if (pending.isNotEmpty) ...[
                const Text('Saved operation: do not enter it again.'),
                for (final p in pending)
                  OutlinedButton(
                    onPressed: busy || !c.fresh
                        ? null
                        : () => run(() => approve(p, retry: true)),
                    child: Text('Review same ID: ${p.summary}'),
                  ),
              ] else ...[
                menu(
                  'Action',
                  action.name,
                  {for (final a in Action.values) a.name: a.label},
                  (v) {
                    action = Action.values.byName(v);
                    reset();
                  },
                ),
                if (rowCol != null)
                  menu('Existing record', row, choices(rowCol!), (v) {
                    row = v;
                    target = '';
                    final record = c.rows?.collections['transactions']?[v];
                    if (action == Action.editNote &&
                        record?['note'] is String) {
                      note.text = record!['note'];
                    }
                    if (action == Action.editAmount &&
                        record?['amount'] is num) {
                      amount.text = (record!['amount'] as num).toStringAsFixed(
                        2,
                      );
                    }
                  }),
                if (one([
                  Action.newCategory,
                  Action.newShortcut,
                  Action.newRecurring,
                ]))
                  menu(
                    'Type',
                    kind,
                    {'expense': 'Expense', 'income': 'Income'},
                    (v) {
                      kind = v;
                      category = '';
                    },
                  ),
                if (one([
                  Action.expense,
                  Action.income,
                  Action.transfer,
                  Action.newShortcut,
                  Action.newRecurring,
                ]))
                  menu(
                    'Source account',
                    account,
                    choices('accounts', source: true),
                    (v) => account = v,
                  ),
                if (action == Action.transfer)
                  menu(
                    'Destination account',
                    target,
                    choices('accounts')..remove(account),
                    (v) => target = v,
                  ),
                if (one([
                  Action.expense,
                  Action.income,
                  Action.lazyIncome,
                  Action.lazyExpense,
                  Action.newShortcut,
                  Action.newRecurring,
                ]))
                  menu(
                    'Category',
                    category,
                    choices(
                      'categories',
                      matching: one([Action.expense, Action.income])
                          ? action.name
                          : action == Action.lazyIncome
                          ? 'income'
                          : action == Action.lazyExpense
                          ? 'expense'
                          : kind,
                    ),
                    (v) => category = v,
                  ),
                if (action == Action.reassignCategory)
                  menu(
                    'Destination category',
                    target,
                    choices(
                      'categories',
                      matching:
                          c.rows?.collections['categories']?[row]?['type'],
                    )..remove(row),
                    (v) => target = v,
                  ),
                if (one([Action.lazyExpense, Action.lazyIncome]))
                  menu('Pool', tag, {
                    'daily_use': 'Daily use',
                    'savings': 'Savings',
                  }, (v) => tag = v),
                if (action == Action.openAccount) ...[
                  menu('Account type', atype, {
                    'cash': 'Cash',
                    'bank': 'Bank',
                    'ewallet': 'E-wallet',
                    'investment': 'Investment',
                  }, (v) => atype = v),
                  menu('Pool', tag, {
                    'daily_use': 'Daily use',
                    'savings': 'Savings',
                  }, (v) => tag = v),
                ],
                const SizedBox(height: 12),
                if (one([
                  Action.expense,
                  Action.income,
                  Action.transfer,
                  Action.lazyIncome,
                  Action.lazyExpense,
                  Action.editAmount,
                  Action.openAccount,
                  Action.adjustment,
                  Action.valuation,
                  Action.newShortcut,
                  Action.newRecurring,
                  Action.setBudget,
                ]))
                  field(
                    one([Action.adjustment, Action.valuation])
                        ? 'New balance (RM)'
                        : 'Amount (RM)',
                    amount,
                  ),
                if (one([Action.setBudget, Action.removeBudget]))
                  field('Month (YYYY-MM)', month),
                if (one([Action.newRecurring])) ...[
                  field('Start day (YYYY-MM-DD)', start),
                  field('End day (YYYY-MM-DD)', end),
                  field('Interval in days', interval),
                ],
                if (one([
                  Action.expense,
                  Action.income,
                  Action.transfer,
                  Action.lazyIncome,
                  Action.lazyExpense,
                  Action.editNote,
                  Action.openAccount,
                  Action.adjustment,
                  Action.valuation,
                  Action.newCategory,
                  Action.renameCategory,
                  Action.newShortcut,
                  Action.renameShortcut,
                  Action.newRecurring,
                ]))
                  field('Name, note or reason', note),
                FilledButton(
                  key: const Key('review-demo-command'),
                  onPressed: busy || !c.fresh
                      ? null
                      : () => run(
                          () async =>
                              approve(await c.reviewForConfirmation(entry())),
                        ),
                  child: const Text('Review before submitting'),
                ),
                if (one([Action.expense, Action.income]))
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: busy ? null : () => run(saveFixtureDraft),
                        child: const Text('Save local draft'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => run(openFixtureDraft),
                        child: const Text('Open local draft'),
                      ),
                    ],
                  ),
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'Maintenance restore, legacy records without revisions, and unreviewed operations are not editable here.',
                  ),
                ),
              ],
            ],
            if (msg.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(msg),
              ),
            if (busy) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}
