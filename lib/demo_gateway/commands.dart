// Only the isolated demo workspace uses these command builders. A cloud command
// is a reviewed snapshot; an owner-scoped journal writes its exact bytes before send.
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;

enum Route {
  transaction('submitLedgerCommand'),
  previewLazy('previewLazyLedger'),
  lazy('submitLazyLedger'),
  balance('submitBalanceCommand'),
  accountLifecycle('submitAccountLifecycle'),
  categoryMetadata('submitCategoryMetadata'),
  categoryLifecycle('submitCategoryCommand'),
  budget('submitBudgetCommand'),
  shortcut('submitShortcutCommand'),
  recurringPlan('submitRecurringPlan'),
  dueOccurrence('submitRecurringOccurrence'),
  backupPreview('previewBackupManifest');

  const Route(this.function);
  final String function;
}

enum Action {
  expense,
  income,
  transfer,
  editNote,
  editAmount,
  deleteTransaction,
  openAccount,
  adjustment,
  valuation,
  archiveAccount,
  deleteAccount,
  newCategory,
  renameCategory,
  archiveCategory,
  reassignCategory,
  deleteCategory,
  setBudget,
  removeBudget,
  newShortcut,
  renameShortcut,
  removeShortcut,
  newRecurring,
  pauseRecurring,
  runDue,
  checkBackup,
  lazyExpense,
  lazyIncome;

  String get label => const [
    'Add expense',
    'Add income',
    'Transfer',
    'Edit transaction note',
    'Edit transaction amount',
    'Delete transaction',
    'Open account',
    'Adjust balance',
    'Investment valuation',
    'Archive account',
    'Delete unused account',
    'Create category',
    'Rename category',
    'Archive category',
    'Reassign category',
    'Delete unused category',
    'Set monthly budget',
    'Delete budget',
    'Create shortcut',
    'Rename shortcut',
    'Delete shortcut',
    'Create recurring plan',
    'Pause plan',
    'Run due occurrence',
    'Check backup integrity (read only)',
    'Lazy expense (review allocation)',
    'Lazy income (review allocation)',
  ][index];
}

int cents(String text, {bool allowZero = false}) {
  final m = RegExp(
    r'^(0|[1-9]\d{0,9})(?:\.(\d{1,2}))?$',
  ).firstMatch(text.trim());
  if (m == null) {
    throw const FormatException('Enter an amount with at most two decimals.');
  }
  final v = int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
  if (v > 100000000000 || (!allowZero && v == 0)) {
    throw const FormatException('Amount is outside the allowed range.');
  }
  return v;
}

bool _id(dynamic v) =>
    v is String &&
    v.isNotEmpty &&
    utf8.encode(v).length <= 512 &&
    !v.contains('/') &&
    v != '.' &&
    v != '..';
Never _review() => throw const FormatException(
  'This record needs review. No change was submitted.',
);
String _revision(dynamic v) => _id(v) ? v as String : _review();

class WorkspaceRows {
  WorkspaceRows(this.owner, this.collections);
  final String owner;
  final Map<String, Map<String, Json>> collections;
  Json row(String col, String id) {
    final d = collections[col]?[id];
    if (d == null ||
        d['user_id'] != owner ||
        (d['_id'] != null && d['_id'] != id)) {
      _review();
    }
    return d;
  }
}

class Proposal {
  Proposal(this.route, Json data, this.summary) : bytes = jsonEncode(data);
  final Route route;
  final String bytes, summary;
  Json get data => jsonDecode(bytes) as Json;
  String get owner => data['owner'] as String;
  String get id => data['operation'] as String;
  String serialize() => jsonEncode({
    'v': 1,
    'route': route.name,
    'body': bytes,
    'summary': summary,
  });
  static Proposal restore(String s, String owner) {
    final j = jsonDecode(s) as Json;
    if (j['v'] != 1) _review();
    final p = Proposal(
      Route.values.byName(j['route'] as String),
      jsonDecode(j['body']) as Json,
      j['summary'],
    );
    if (p.owner != owner || !_id(p.id) || s.length > 40000) _review();
    return p;
  }
}

class Entry {
  const Entry({
    required this.action,
    this.row = '',
    this.account = '',
    this.target = '',
    this.category = '',
    this.amount = '',
    this.text = '',
    this.kind = 'expense',
    this.accountType = 'cash',
    this.tag = 'daily_use',
    this.month = '',
    this.startDay = '',
    this.endDay = '',
    this.interval = 1,
  });
  final Action action;
  final String row,
      account,
      target,
      category,
      amount,
      text,
      kind,
      accountType,
      tag,
      month,
      startDay,
      endDay;
  final int interval;
}

class CommandBuilder {
  CommandBuilder({String Function()? id, int Function()? millis})
    : newID = id ?? const Uuid().v4,
      now = millis ?? (() => DateTime.now().millisecondsSinceEpoch);
  final String Function() newID;
  final int Function() now;
  int minor(dynamic n) {
    if (n is! num || !n.isFinite || n < 0) _review();
    final v = (n * 100).round();
    if ((n * 100 - v).abs() > 0.00001 || v > 100000000000) _review();
    return v;
  }

  String day(dynamic s) {
    final dt = DateTime.tryParse(s.toString());
    if (dt == null) _review();
    return dt
        .toUtc()
        .add(const Duration(hours: 8))
        .toIso8601String()
        .substring(0, 10);
  }

  Json posting(Json d) {
    final dt = DateTime.tryParse(d['datetime'].toString());
    final precision =
        RegExp(r'\.(\d+)').firstMatch(d['datetime'].toString())?.group(1) ?? '';
    if (dt == null ||
        !dt.isUtc ||
        dt.microsecond != 0 ||
        (precision.length > 3 &&
            precision.substring(3).contains(RegExp('[1-9]'))) ||
        d['note'] is! String) {
      _review();
    }
    Json split(dynamic v) => v == null
        ? {}
        : {for (final e in (v as Map).entries) e.key as String: minor(e.value)};
    final a = split(d['splits']), b = split(d['split_details']);
    if (a.length != b.length || a.entries.any((e) => b[e.key] != e.value)) {
      _review();
    }
    return {
      'kind': d['type'],
      'amount': minor(d['amount']),
      'account': d['account_id'],
      'target': d['to_account_id'],
      'category': d['category_id'],
      'eventMillis': dt.millisecondsSinceEpoch,
      'note': d['note'],
      'allocations': a,
    };
  }

  Proposal prepare(WorkspaceRows rows, Entry e) {
    final owner = rows.owner, op = newID(), stamp = now();
    if (!_id(owner) || !_id(op)) _review();
    String nonempty(String x) {
      if (x.trim().isEmpty) {
        throw const FormatException('A name or reason is required.');
      }
      return x.trim();
    }

    Proposal make(Route r, Json d) =>
        Proposal(r, {'owner': owner, 'operation': op, ...d}, e.action.label);
    Json acc(String id, {bool source = false}) {
      final a = rows.row('accounts', id);
      if (a['archived'] == true ||
          (source &&
              (a['type'] == 'investment' || a['kind'] == 'investment'))) {
        _review();
      }
      return a;
    }

    void cat(String id, String type) {
      final c = rows.row('categories', id);
      if (c['archived'] == true || c['type'] != type) _review();
    }

    switch (e.action) {
      case Action.lazyExpense:
      case Action.lazyIncome:
        final kind = e.action == Action.lazyIncome ? 'income' : 'expense';
        cat(e.category, kind);
        if (!['daily_use', 'savings'].contains(e.tag)) _review();
        return make(Route.previewLazy, {
          'kind': kind,
          'amount': cents(e.amount),
          'category': e.category,
          'poolTag': e.tag,
          'note': e.text,
          'eventMillis': stamp,
        });
      case Action.expense:
      case Action.income:
      case Action.transfer:
        final type = e.action.name;
        acc(e.account, source: true);
        if (type == 'transfer') {
          acc(e.target);
          if (e.account == e.target) _review();
        } else {
          cat(e.category, type);
        }
        return make(Route.transaction, {
          'transaction': newID(),
          'expected': null,
          'desired': {
            'kind': type,
            'amount': cents(e.amount),
            'account': e.account,
            'target': type == 'transfer' ? e.target : null,
            'category': type == 'transfer' ? 'transfer' : e.category,
            'eventMillis': stamp,
            'note': e.text,
            'allocations': <String, int>{},
          },
        });
      case Action.editNote:
      case Action.editAmount:
      case Action.deleteTransaction:
        final d = rows.row('transactions', e.row), p = posting(d);
        if (!['income', 'expense', 'transfer'].contains(p['kind']) ||
            d['source'] != 'manual') {
          _review();
        }
        var updated = {...p, 'note': e.text};
        if (e.action == Action.editAmount) {
          final oldAllocations = p['allocations'] as Map;
          if (oldAllocations.length > 1 ||
              (oldAllocations.isNotEmpty &&
                  oldAllocations.keys.single != p['account'])) {
            throw const FormatException(
              'Multi-account amounts need an allocation review. Use note-only edit instead.',
            );
          }
          final minorAmount = cents(e.amount);
          updated = {
            ...p,
            'amount': minorAmount,
            'allocations': {
              if (oldAllocations.isNotEmpty) p['account']: minorAmount,
            },
          };
        }
        return make(Route.transaction, {
          'transaction': e.row,
          'expected': {
            'revision': _revision(d['command_revision']),
            'posting': p,
          },
          'desired': e.action == Action.deleteTransaction ? null : updated,
        });
      case Action.openAccount:
        final n = nonempty(e.text);
        return make(Route.balance, {
          'account': newID(),
          'action': 'opening',
          'expected': null,
          'target': cents(e.amount, allowZero: true),
          'metadata': {
            'name': n,
            'provider': '',
            'type': e.accountType,
            'isLiquid': e.accountType != 'investment',
            'accountNumber': '',
            'tag': e.accountType == 'investment' ? 'investment' : e.tag,
          },
          'note': 'Opening balance: $n',
        });
      case Action.adjustment:
      case Action.valuation:
        final a = acc(e.row),
            isInvestment =
                a['type'] == 'investment' || a['kind'] == 'investment';
        if (isInvestment != (e.action == Action.valuation)) _review();
        return make(Route.balance, {
          'account': e.row,
          'action': isInvestment ? 'investment' : 'adjustment',
          'expected': {
            'minor': minor(a['balance']),
            'revision': _revision(a['balance_revision']),
          },
          'target': cents(e.amount, allowZero: true),
          'metadata': null,
          'note': nonempty(e.text),
        });
      case Action.archiveAccount:
      case Action.deleteAccount:
        final a = acc(e.row);
        if (minor(a['balance']) != 0) _review();
        return make(Route.accountLifecycle, {
          'account': e.row,
          'action': e.action == Action.archiveAccount
              ? 'archive'
              : 'deleteUnused',
          'expectedBalanceRevision': _revision(a['balance_revision']),
        });
      case Action.newCategory:
      case Action.renameCategory:
        final d = e.action == Action.renameCategory
            ? rows.row('categories', e.row)
            : null;
        if (d?['archived'] == true) _review();
        return make(Route.categoryMetadata, {
          'category': d == null ? newID() : e.row,
          'expected': d == null ? null : _revision(d['mutation_revision']),
          'desired': {
            'name': nonempty(e.text),
            'type': d?['type'] ?? e.kind,
            'icon': d?['icon'] ?? 'category',
          },
        });
      case Action.archiveCategory:
      case Action.deleteCategory:
      case Action.reassignCategory:
        final d = rows.row('categories', e.row);
        if (e.action == Action.reassignCategory) {
          cat(e.target, d['type']);
          if (e.target == e.row) _review();
        }
        return make(Route.categoryLifecycle, {
          'category': e.row,
          'action': e.action == Action.archiveCategory
              ? 'archive'
              : e.action == Action.deleteCategory
              ? 'deleteUnused'
              : 'reassign',
          'target': e.action == Action.reassignCategory ? e.target : null,
        });
      case Action.setBudget:
      case Action.removeBudget:
        if (!RegExp(r'^\d{4}-(0[1-9]|1[012])$').hasMatch(e.month)) {
          throw const FormatException('Use a valid YYYY-MM month.');
        }
        final d = rows.collections['budgets']?[e.month];
        if (e.action == Action.removeBudget && d == null) _review();
        return make(Route.budget, {
          'month': e.month,
          'action': e.action == Action.setBudget ? 'upsert' : 'delete',
          'expected': d == null
              ? null
              : _revision(rows.row('budgets', e.month)['mutation_revision']),
          'amount': e.action == Action.removeBudget
              ? null
              : cents(e.amount, allowZero: true),
        });
      case Action.newShortcut:
      case Action.renameShortcut:
      case Action.removeShortcut:
        final d = e.action == Action.newShortcut
            ? null
            : rows.row('shortcuts', e.row);
        if (d == null) {
          acc(e.account, source: true);
          cat(e.category, e.kind);
        }
        final desired = e.action == Action.removeShortcut
            ? null
            : d == null
            ? {
                'label': nonempty(e.text),
                'category': e.category,
                'amount': cents(e.amount),
                'type': e.kind,
                'useDefault': true,
                'defaultAccount': e.account,
                'poolTag': null,
                'detailedAccount': e.account,
                'reconfirm': false,
                'icon': null,
              }
            : {
                'label': nonempty(e.text),
                'category': d['category_id'],
                'amount': minor(d['amount']),
                'type': d['type'],
                'useDefault': d['use_default_account'],
                'defaultAccount': d['default_account_id'],
                'poolTag': d['default_pool_tag'],
                'detailedAccount': d['detailed_default_account_id'],
                'reconfirm': d['require_detailed_reconfirm'],
                'icon': d['icon'],
              };
        return make(Route.shortcut, {
          'shortcut': d == null ? newID() : e.row,
          'action': desired == null ? 'delete' : 'upsert',
          'expected': d == null ? null : _revision(d['mutation_revision']),
          'desired': desired,
        });
      case Action.newRecurring:
      case Action.pauseRecurring:
      case Action.runDue:
        final d = e.action == Action.newRecurring
            ? null
            : rows.row('recurring_plans', e.row);
        if (d != null &&
            (d['gateway_recurrence_reviewed'] != true ||
                d['version'] is! int)) {
          _review();
        }
        if (e.action == Action.runDue) {
          final businessDay = day(d!['nextRunAt']);
          final key = sha256.convert(
            utf8.encode(jsonEncode(['recurring-v1', e.row, businessDay])),
          );
          return make(Route.dueOccurrence, {
            'operation': 'recurring_$key',
            'plan': e.row,
            'version': d['version'],
            'businessDay': businessDay,
          });
        }
        if (d == null) {
          acc(e.account, source: true);
          cat(e.category, e.kind);
        }
        final desired = d == null
            ? {
                'type': e.kind,
                'label': nonempty(e.text),
                'amount': cents(e.amount),
                'account': e.account,
                'target': null,
                'category': e.category,
                'note': e.text,
                'intervalDays': e.interval,
                'startDay': e.startDay,
                'endDay': e.endDay,
                'active': true,
              }
            : {
                'type': d['type'],
                'label': d['label'],
                'amount': minor(d['amount']),
                'account': d['accountId'],
                'target': d['toAccountId'],
                'category': d['categoryId'],
                'note': d['note'],
                'intervalDays': d['intervalDays'],
                'startDay': day(d['startDate']),
                'endDay': day(d['endDate']),
                'active': false,
              };
        return make(Route.recurringPlan, {
          'plan': d == null ? newID() : e.row,
          'expectedVersion': d?['version'],
          'desired': desired,
        });
      case Action.checkBackup:
        return make(Route.backupPreview, {});
    }
  }
}
