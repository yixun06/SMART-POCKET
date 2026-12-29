import 'package:flutter/material.dart' hide Action, Route;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:smart_pocket/main.dart' as actual_app;
import 'package:http/http.dart' as http;
import 'package:smart_pocket/demo_gateway/app.dart';
import 'package:smart_pocket/demo_gateway/commands.dart';
import 'package:smart_pocket/demo_gateway/workspace.dart';

class MemoryJournal implements DemoJournal {
  final by = <String, Proposal>{};
  @override
  Future<List<Proposal>> load(String owner) async =>
      by.values.where((x) => x.owner == owner).toList();
  @override
  Future<void> save(Proposal p) async {
    by[p.id] = p;
  }

  @override
  Future<void> remove(Proposal p) async {
    by.remove(p.id);
  }
}

class FixtureApi extends DemoGatewayApi {
  FixtureApi() : super(http.Client());
  String? uid = 'owner';
  int version = 0;
  final sent = <Proposal>[];
  @override
  String? get owner => uid;
  @override
  int get generation => version;
  @override
  void logout() {
    uid = null;
    version++;
  }

  @override
  Future<WorkspaceRows> read() async => WorkspaceRows(uid!, {
    'accounts': {
      'cash': {
        'user_id': uid,
        'name': 'Fixture purse',
        'type': 'cash',
        'balance': 10,
        'balance_revision': 'a',
      },
    },
    'categories': {
      'food': {
        'user_id': uid,
        'name': 'Fixture food',
        'type': 'expense',
        'mutation_revision': 'r1',
      },
    },
    'transactions': {},
    'shortcuts': {},
    'recurring_plans': {},
    'budgets': {},
  });
  @override
  Future<CallResult> invoke(Proposal p) async {
    sent.add(p);
    return const CallResult(CallState.accepted, 'Synthetic test accepted');
  }
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });
  tearDown(() {
    SharedPreferencesAsyncPlatform.instance = null;
  });
  test(
    'fixture journal opens exact saved command only under original identity',
    () async {
      final j = FixtureJournal();
      final p = Proposal(Route.transaction, {
        'owner': 'fake-one',
        'operation': 'demo-one',
      }, 'Fixture');
      await j.save(p);
      expect((await FixtureJournal().load('fake-one')).single.bytes, p.bytes);
      expect(await j.load('fake-two'), isEmpty);
      await j.remove(p);
      expect(await j.load('fake-one'), isEmpty);
    },
  );
  testWidgets(
    'real main selects the isolated emulator before Firebase initialization',
    (t) async {
      await actual_app.main();
      await t.pumpAndSettle();
      expect(find.text('Sign in to emulator'), findsOneWidget);
      expect(find.text('Shared emulator ledger'), findsOneWidget);
      expect(find.byKey(const Key('review-demo-command')), findsNothing);
    },
    skip: !const bool.fromEnvironment('SMART_POCKET_GATEWAY_DEMO'),
  );

  testWidgets(
    'actual Flutter shared expense screen reviews before send and cancel does not write',
    (t) async {
      final api = FixtureApi(), c = DemoEntryController(api, MemoryJournal());
      await c.refresh();
      await t.pumpWidget(SmartPocketGatewayDemo(controller: c));
      await t.pumpAndSettle();
      Future<void> pick(String label, String choice) async {
        final f = find.byWidgetPredicate(
          (w) =>
              w is DropdownButtonFormField<String> &&
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith(label),
        );
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
        await t.tap(find.text(choice).last);
        await t.pumpAndSettle();
      }

      await pick('Source account', 'Fixture purse · cash');
      await pick('Category', 'Fixture food · food');
      await t.enterText(find.byKey(const Key('demo-Amount (RM)')), '3.75');
      final review = find.byKey(const Key('review-demo-command'));
      await t.ensureVisible(review);
      await t.tap(review);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(find.textContaining('Amount: RM 3.75'), findsOneWidget);
      expect(api.sent, isEmpty);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(api.sent, isEmpty);
      await t.tap(review);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.tap(find.byKey(const Key('confirm-demo-command')));
      await t.pumpAndSettle();
      expect(api.sent.single.data['desired']['amount'], 375);
      expect(api.sent.single.route, Route.transaction);
    },
  );
  test(
    'cross-owner, stale, invalid currency, legacy identity and unsupported fractional timestamp fail closed',
    () async {
      final api = FixtureApi(),
          j = MemoryJournal(),
          c = DemoEntryController(api, j);
      await c.refresh();
      const e = Entry(
        action: Action.expense,
        account: 'cash',
        category: 'food',
        amount: '4.10',
        text: 'Fixture',
      );
      final p = c.review(e);
      expect(
        () => Proposal.restore(p.serialize(), 'foreign'),
        throwsFormatException,
      );
      expect(() => cents('0.001'), throwsFormatException);
      expect(() => cents('NaN'), throwsFormatException);
      final d = c.rows!.row('accounts', 'cash');
      d['user_id'] = 'foreign';
      expect(() => c.review(e), throwsFormatException);
      d['user_id'] = 'owner';
      final cat = c.rows!.row('categories', 'food');
      cat.remove('mutation_revision');
      expect(
        () => c.review(
          const Entry(
            action: Action.renameCategory,
            row: 'food',
            text: 'Rename',
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => c.builder.posting({
          'datetime': '2026-01-01T00:00:00.001000001Z',
          'note': 'x',
        }),
        throwsFormatException,
      );
      c.verifiedAt = DateTime.now().subtract(const Duration(minutes: 3));
      expect(() => c.review(e), throwsStateError);
      expect(
        (await c.confirm(p, userConfirmed: true)).state,
        CallState.blocked,
      );
      expect(api.sent, isEmpty);
    },
  );
  test(
    'immutable outbox requires original owner, request bytes and human replay',
    () async {
      final api = FixtureApi(),
          j = MemoryJournal(),
          c = DemoEntryController(api, j);
      await c.refresh();
      final p = c.review(
        const Entry(
          action: Action.newCategory,
          text: 'Demo food',
          kind: 'expense',
        ),
      );
      expect(p.data['desired']['name'], 'Demo food');
      await j.save(p);
      expect(
        (await c.confirm(p, userConfirmed: true)).state,
        CallState.blocked,
      );
      final changed = Proposal(p.route, {
        ...p.data,
        'desired': {'name': 'different'},
      }, p.summary);
      expect(
        (await c.confirm(changed, userConfirmed: true, retry: true)).state,
        CallState.blocked,
      );
      expect(
        (await c.confirm(p, userConfirmed: false, retry: true)).state,
        CallState.blocked,
      );
      expect(api.sent, isEmpty);
      api.logout();
      expect(
        (await c.confirm(p, userConfirmed: true, retry: true)).state,
        CallState.blocked,
      );
    },
  );
}
