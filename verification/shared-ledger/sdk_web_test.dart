import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:smart_pocket/data/services/shared_ledger_command_contract.dart';
import 'package:smart_pocket/data/services/shared_ledger_sdk_adapter.dart';

// FlutterFire dynamically imports a gstatic CDN module and fails to resolve
// its promise on a blocked import. Preload the exact supported Firebase
// modular SDK from an isolated, locally served esbuild bundle in this test.
Future<void> loadSyntheticSDK() {
  final done = Completer<void>();
  final tag = web.document.createElement('script') as web.HTMLScriptElement;
  tag.src = 'http://127.0.0.1:8765/firebase-sdk.js';
  tag.crossOrigin = 'anonymous';
  tag.addEventListener(
    'load',
    ((web.Event _) {
      if (!done.isCompleted) done.complete();
    }).toJS,
  );
  tag.addEventListener(
    'error',
    ((web.Event _) {
      if (!done.isCompleted)
        done.completeError(StateError('Local synthetic SDK unavailable'));
    }).toJS,
  );
  web.document.head!.appendChild(tag);
  return done.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'actual Flutter Web SDK writes atomic receipt and balance, preserves unknown fields',
    () async {
      Future<T> stage<T>(String label, Future<T> work) async {
        debugPrint("Synthetic SDK stage: $label");
        final value = await work.timeout(
          const Duration(seconds: 60),
          onTimeout: () =>
              throw StateError("Synthetic SDK stage timed out: $label"),
        );
        debugPrint("Synthetic SDK stage PASS: $label");
        return value;
      }

      await stage('load local Firebase JS SDK', loadSyntheticSDK());
      final app = await stage(
        'initialize Firebase',
        Firebase.initializeApp(
          name: 'synthetic-command',
          options: const FirebaseOptions(
            apiKey: 'demo-placeholder',
            appId: '1:1234567890:web:123456',
            messagingSenderId: '1234567890',
            projectId: 'demo-smart-pocket',
          ),
        ),
      );
      final auth = FirebaseAuth.instanceFor(app: app),
          db = FirebaseFirestore.instanceFor(app: app);
      await stage(
        'configure Auth emulator',
        auth.useAuthEmulator('127.0.0.1', 9099, automaticHostMapping: false),
      );
      db.settings = const Settings(
        host: '127.0.0.1:8080',
        sslEnabled: false,
        persistenceEnabled: false,
      );
      final email =
          'fixture-${DateTime.now().microsecondsSinceEpoch}@example.invalid';
      final cred = await stage(
        'synthetic Auth signup',
        auth.createUserWithEmailAndPassword(
          email: email,
          password: 'synthetic-password',
        ),
      );
      final uid = cred.user!.uid, user = db.collection('users').doc(uid);
      final cash = user.collection('accounts').doc('default_cash'),
          cat = user.collection('categories').doc('food');
      await stage(
        'write synthetic account',
        cash.set({
          'user_id': uid,
          'balance': 100.0,
          'type': 'cash',
          'name': 'fixture',
          'future': 'preserve',
        }),
      );
      await stage(
        'write synthetic category',
        cat.set({'user_id': uid, 'type': 'expense', 'name': 'fixture food'}),
      );
      final adapter = SharedLedgerSDKAdapter(db, auth);
      const posting = SharedLedgerPosting(
        kind: 'expense',
        amount: 1250,
        account: 'default_cash',
        category: 'food',
        eventMillis: 1000,
        note: 'fixture',
        allocations: {},
      );
      final create = SharedLedgerCommand(
        owner: uid,
        operation: 'create1',
        transaction: 'fixture_tx',
        desired: posting,
      );
      final doubleResults = await stage(
        'concurrent duplicate transaction',
        Future.wait([adapter.execute(create), adapter.execute(create)]),
      );
      expect(doubleResults.where((b) => b).length, 1);
      final row = user.collection('transactions').doc('fixture_tx');
      expect(
        (await cash.get(
          const GetOptions(source: Source.server),
        )).data()!['balance'],
        87.5,
      );
      await stage(
        'update synthetic unknown field',
        row.update({'future_field': 'preserve'}),
      );
      const revised = SharedLedgerPosting(
        kind: 'expense',
        amount: 1500,
        account: 'default_cash',
        category: 'food',
        eventMillis: 1000,
        note: 'revised',
        allocations: {},
      );
      final expected = SharedLedgerRecord('create1', posting);
      expect(
        await adapter.execute(
          SharedLedgerCommand(
            owner: uid,
            operation: 'edit1',
            transaction: 'fixture_tx',
            expected: expected,
            desired: revised,
          ),
        ),
        false,
      );
      await expectLater(
        adapter.execute(
          SharedLedgerCommand(
            owner: uid,
            operation: 'stale1',
            transaction: 'fixture_tx',
            expected: expected,
            desired: posting,
          ),
        ),
        throwsA(anything),
      );
      expect(
        (await row.get(
          const GetOptions(source: Source.server),
        )).data()!['future_field'],
        'preserve',
      );
      expect(
        (await cash.get(
          const GetOptions(source: Source.server),
        )).data()!['balance'],
        85,
      );
      expect(
        await adapter.execute(
          SharedLedgerCommand(
            owner: uid,
            operation: 'delete1',
            transaction: 'fixture_tx',
            expected: SharedLedgerRecord('edit1', revised),
          ),
        ),
        false,
      );
      expect(await adapter.execute(create), true);
      expect(
        (await row.get(const GetOptions(source: Source.server))).exists,
        false,
      );
      expect(
        (await cash.get(
          const GetOptions(source: Source.server),
        )).data()!['balance'],
        100,
      );
      final receipt =
          (await user
                  .collection('ledger_command_receipts')
                  .doc('create1')
                  .get(const GetOptions(source: Source.server)))
              .data()!;
      expect(receipt['digest'], isA<String>());
      expect(receipt.containsKey('note'), false);
      await auth.signOut();
      await expectLater(adapter.execute(create), throwsA(anything));
    },
    timeout: const Timeout(Duration(minutes: 6)),
    skip: !kIsWeb || !const bool.fromEnvironment('SHARED_COMMAND_EMULATOR'),
  );
}
