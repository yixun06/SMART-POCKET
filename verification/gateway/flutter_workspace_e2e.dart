import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:smart_pocket/demo_gateway/commands.dart';
import 'package:smart_pocket/demo_gateway/workspace.dart';

void check(bool ok, String name) {
  if (!ok) throw StateError(name);
}

class ResponseDrop extends http.BaseClient {
  final base = http.Client();
  bool drop = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest req) async {
    final response = await base.send(req);
    if (drop &&
        req.url.path.endsWith('/submitLedgerCommand') &&
        response.statusCode == 200) {
      drop = false;
      await response.stream.drain<void>();
      throw const SocketException('Synthetic transport loss');
    }
    return response;
  }

  @override
  void close() => base.close();
}

class Journal implements DemoJournal {
  Journal(this.dir);
  final Directory dir;
  File file(Proposal p) => File('${dir.path}/${p.owner}-${p.id}.json');
  @override
  Future<void> save(Proposal p) =>
      file(p).writeAsString(p.serialize(), flush: true);
  @override
  Future<void> remove(Proposal p) => file(p).delete();
  @override
  Future<List<Proposal>> load(String id) async => [
    for (final f in dir.listSync().whereType<File>().where(
      (f) => f.uri.pathSegments.last.startsWith('$id-'),
    ))
      Proposal.restore(await f.readAsString(), id),
  ];
}

Future<void> main(List<String> args) async {
  final f = File(args.single), fixture = jsonDecode(await f.readAsString());
  final net = ResponseDrop(), api = DemoGatewayApi(net);
  await api.login(fixture['email'], fixture['password']);
  final journal = Journal(f.parent);
  var c = DemoEntryController(api, journal);
  await c.refresh();
  double balance() =>
      (c.rows!.row('accounts', 'cash')['balance'] as num).toDouble();
  check(balance() == 100, 'original synthetic balance');
  if (Platform.environment['SP_ONLY_LAZY'] == '1') {
    final quote = await c.reviewForConfirmation(
      const Entry(
        action: Action.lazyExpense,
        category: 'food',
        amount: '2.25',
        tag: 'daily_use',
        text: 'Fixture',
      ),
    );
    check(
      quote.route == Route.lazy &&
          quote.data['preview']['allocation']['cash'] == 225 &&
          balance() == 100,
      'server quote',
    );
    check(
      (await c.confirm(quote, userConfirmed: true)).state == CallState.accepted,
      'explicit quote confirmed',
    );
    await c.refresh();
    check(balance() == 97.75, 'server balance');
    net.close();
    stdout.writeln(
      'PASS actual Flutter controller Lazy server quote -> manual confirmation -> canonical balance.',
    );
    return;
  }
  final create = c.review(
    const Entry(
      action: Action.expense,
      account: 'cash',
      category: 'food',
      amount: '12.35',
      text: 'Fixture',
    ),
  );
  check(
    (await c.confirm(create, userConfirmed: false)).state == CallState.blocked,
    'explicit confirmation gate',
  );
  net.drop = true;
  check(
    (await c.confirm(create, userConfirmed: true)).state == CallState.unknown,
    'response loss after server acceptance',
  );
  c = DemoEntryController(api, Journal(f.parent));
  await c.refresh();
  final retained = (await c.journal.load(api.owner!)).single;
  check(
    retained.bytes == create.bytes && balance() == 87.65,
    'durable saved bytes + exactly one booking',
  );
  check(
    (await c.confirm(retained, userConfirmed: true, retry: true)).state ==
        CallState.replay,
    'same ID replay after restart',
  );
  await c.refresh();
  check(balance() == 87.65, 'no double charge');
  final id = create.data['transaction'];
  final before = c.review(
    Entry(action: Action.editNote, row: id, text: 'stale'),
  );
  final edit = c.review(
    Entry(action: Action.editNote, row: id, text: 'updated'),
  );
  check(
    (await c.confirm(edit, userConfirmed: true)).state == CallState.accepted,
    'edit',
  );
  await c.refresh();
  check(
    c.rows!.row('transactions', id)['note'] == 'updated',
    'canonical projection',
  );
  check(
    (await c.confirm(before, userConfirmed: true)).state == CallState.rejected,
    'stale revision',
  );
  await c.refresh();
  final amountEdit = c.review(
    Entry(action: Action.editAmount, row: id, amount: '20.50'),
  );
  check(
    (await c.confirm(amountEdit, userConfirmed: true)).state ==
        CallState.accepted,
    'edit amount',
  );
  await c.refresh();
  check(
    balance() == 79.50 && c.rows!.row('transactions', id)['note'] == 'updated',
    'edit amount preserves note',
  );
  final del = c.review(Entry(action: Action.deleteTransaction, row: id));
  check(
    (await c.confirm(del, userConfirmed: true)).state == CallState.accepted,
    'delete',
  );
  await c.refresh();
  check(
    balance() == 100 && c.rows!.collections['transactions']!.isEmpty,
    'compensated balance',
  );
  check((await c.journal.load(api.owner!)).isEmpty, 'resolved journal');
  check(
    c.rows!.row('accounts', 'cash')['future'] == 'keep',
    'unknown account field survived',
  );
  Future<Proposal> post(Entry e, {bool reject = false}) async {
    final p = c.review(e);
    final r = await c.confirm(p, userConfirmed: true);
    check(
      r.state == (reject ? CallState.rejected : CallState.accepted),
      '${e.action.name} ${r.state.name} ${r.message}',
    );
    await c.refresh();
    return p;
  }

  await post(
    const Entry(action: Action.setBudget, month: '2026-12', amount: '90.50'),
  );
  check(
    c.rows!.row('budgets', '2026-12')['amount'] == 90.5,
    'monthly budget projection',
  );
  await post(const Entry(action: Action.removeBudget, month: '2026-12'));
  final shortcut = await post(
    const Entry(
      action: Action.newShortcut,
      account: 'cash',
      category: 'food',
      text: 'Tea fixture',
      amount: '1.20',
    ),
  );
  final sid = shortcut.data['shortcut'];
  await post(Entry(action: Action.renameShortcut, row: sid, text: 'Renamed'));
  await post(Entry(action: Action.removeShortcut, row: sid));
  final opened = await post(
    const Entry(
      action: Action.openAccount,
      text: 'Fixture bank',
      accountType: 'bank',
      amount: '15.00',
    ),
  );
  final a = opened.data['account'];
  await post(
    Entry(
      action: Action.adjustment,
      row: a,
      amount: '20.00',
      text: 'Fixture count',
    ),
  );
  final tr = await post(
    Entry(
      action: Action.transfer,
      account: 'cash',
      target: a,
      amount: '5.00',
      text: 'Fixture transfer',
    ),
  );
  check(
    balance() == 95 && c.rows!.row('accounts', a)['balance'] == 25,
    'two-sided transfer',
  );
  await post(
    Entry(action: Action.deleteTransaction, row: tr.data['transaction']),
  );
  await post(
    Entry(
      action: Action.adjustment,
      row: a,
      amount: '0',
      text: 'Fixture close',
    ),
  );
  await post(Entry(action: Action.deleteAccount, row: a), reject: true);
  await post(Entry(action: Action.archiveAccount, row: a));
  check(c.rows!.row('accounts', a)['archived'] == true, 'history preserved');
  await post(const Entry(action: Action.deleteAccount, row: 'unused'));
  final inv = await post(
    const Entry(
      action: Action.openAccount,
      amount: '10',
      text: 'Fixture fund',
      accountType: 'investment',
    ),
  );
  await post(
    Entry(
      action: Action.valuation,
      row: inv.data['account'],
      amount: '11.25',
      text: 'Fixture valuation',
    ),
  );
  await post(
    const Entry(action: Action.reassignCategory, row: 'extra', target: 'food'),
  );
  await post(const Entry(action: Action.deleteCategory, row: 'unused'));
  if (Platform.environment['SP_CATEGORY_METADATA'] == '1') {
    final cat = await post(
      const Entry(action: Action.newCategory, text: 'Fixture label'),
    );
    await post(
      Entry(
        action: Action.renameCategory,
        row: cat.data['category'],
        text: 'Fixture rename',
      ),
    );
    await post(
      Entry(action: Action.archiveCategory, row: cat.data['category']),
    );
  }
  final income = await post(
    const Entry(
      action: Action.income,
      amount: '1',
      account: 'cash',
      category: 'salary',
      text: 'Fixture income',
    ),
  );
  await post(
    Entry(action: Action.deleteTransaction, row: income.data['transaction']),
  );
  String day(DateTime t) => t.toIso8601String().substring(0, 10);
  final now = DateTime.now().toUtc().add(const Duration(hours: 8));
  final plan = await post(
    Entry(
      action: Action.newRecurring,
      amount: '1.50',
      account: 'cash',
      category: 'food',
      text: 'Fixture daily',
      startDay: day(now),
      endDay: day(now.add(const Duration(days: 3))),
    ),
  );
  final due = await post(Entry(action: Action.runDue, row: plan.data['plan']));
  // Directly recheck same immutable command (new schedule already advanced).
  check(
    (await api.invoke(due)).state == CallState.replay && balance() == 98.5,
    'same business-day receipt',
  );
  await post(Entry(action: Action.pauseRecurring, row: plan.data['plan']));
  final quote = await c.reviewForConfirmation(
    const Entry(
      action: Action.lazyExpense,
      category: 'food',
      tag: 'daily_use',
      amount: '2.25',
      text: 'Reviewed allocation',
    ),
  );
  check(
    quote.route == Route.lazy &&
        quote.data['preview']['allocation']['cash'] == 225,
    'server allocation quote',
  );
  check(balance() == 98.50, 'preview cannot post');
  check(
    (await c.confirm(quote, userConfirmed: true)).state == CallState.accepted,
    'approved exact allocation',
  );
  await c.refresh();
  check(balance() == 96.25, 'existing Flutter allocation semantics');
  final preview = c.review(const Entry(action: Action.checkBackup));
  final outcome = await c.confirm(preview, userConfirmed: true);
  check(
    [CallState.accepted, CallState.rejected].contains(outcome.state) &&
        outcome.message.contains('Nothing restored.'),
    'integrity result is explicit',
  );
  api.logout();
  check(!c.fresh, 'session generation expired');
  net.close();
  stdout.writeln(
    'PASS real authenticated app controller: create; transport loss; restart/same-ID replay; canonical edit; stale rejection; delete with balance reversal; two-sided transfer; budget, shortcut, category and account lifecycle; opening/adjustment/valuation; recurring stable date receipt; backup preview; owner session expiry.',
  );
}
