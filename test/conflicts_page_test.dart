import 'dart:async';

import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/auth/session.dart';
import 'package:dayora/features/notes/note_actions.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/features/synchronization/compare.dart';
import 'package:dayora/features/synchronization/sync_worker.dart';
import 'package:dayora/shared/controls.dart';
import 'package:dayora/shared/surface.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';
import 'support/capture.dart';
import 'support/devices.dart';
import 'support/fake_cloud.dart';

const capture = bool.fromEnvironment('DAYORA_CAPTURE');
const _reminder = <String, Object?>{
  'id': 'r',
  'type': 'reminder',
  'title': 'Pay the rent',
  'message': '',
  'anchor': '2030-01-01T08:00',
  'zone': 'UTC',
  'repeat': 'DAILY',
  'days': <int>[],
  'enabled': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeCloud cloud;
  late Installation a, b;
  late AccountRuntime runtime;
  late ProviderContainer scope;

  setUpAll(() async {
    for (final (family, asset) in [
      ('DM Sans', 'assets/fonts/DMSans.ttf'),
      ('Symbols', 'assets/icons/Outlined.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
    ]) {
      await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
    }
  });
  setUp(() {
    cloud = FakeCloud(testOwner);
    a = Installation(cloud);
    b = Installation(cloud);
  });
  tearDown(() async {
    if (b.store.active) await b.store.closeScope();
  });

  /// Shows [path] of device A, which is signed in.
  Future<void> open(
    WidgetTester t,
    String path, {
    Size size = const Size(452, 985),
  }) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await startWorkspace(t, store: a.store);
    scope = ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    );
    runtime = scope.read(accountRuntimeProvider)!..sync = a.worker;
    runtime.session.access = const AccountAccess(testOwner, online: true);
    scope.read(routerProvider).go(path);
    await t.pumpAndSettle();
  }

  Future<void> go(WidgetTester t, String path) async {
    scope.read(routerProvider).go(path);
    await t.pumpAndSettle();
  }

  Future<void> everyone() async {
    for (final device in [a, b, a]) {
      await device.sync();
    }
  }

  Future<String> clash({
    String title = 'Trip',
    String here = 'By train',
    String there = 'By car',
  }) async {
    final id = await createNote(a.store, title: title, body: 'Plan');
    await everyone();
    await b.note(id, {'body': there});
    await b.sync();
    await a.note(id, {'body': here});
    await a.sync();
    return id;
  }

  Finder button(String label) => find.widgetWithText(ActionButton, label);
  Future<void> press(WidgetTester t, Finder button) async {
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester t, String label) => press(
    t,
    find.descendant(of: find.byType(DayDialog), matching: button(label)),
  );

  testWidgets('both versions are named, current and can be chosen', (t) async {
    final id = await clash();
    await open(t, '/settings/sync');
    expect(find.text('Conflict requires attention'), findsOneWidget);
    expect(find.text('Conflicts · 1'), findsOneWidget);
    await press(t, button('Review conflicts'));
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('Note'), findsOneWidget);
    expect(find.text('By train'), findsOneWidget);
    expect(find.text('By car'), findsOneWidget);
    expect(find.textContaining('Changed '), findsNWidgets(2));
    expect(find.textContaining('Cloud versions read on'), findsOneWidget);
    // Nothing technical is on the page.
    for (final raw in [id, '{', 'version:', 'note.update', 'expected']) {
      expect(find.textContaining(raw), findsNothing, reason: raw);
    }

    // A newer version appears by itself with the next exchange.
    await b.note(id, {'body': 'By plane'});
    await b.sync();
    await a.sync();
    await t.pumpAndSettle();
    expect(find.text('By car'), findsNothing);
    expect(find.text('By plane'), findsOneWidget);

    await press(t, button('Keep local version'));
    expect(find.textContaining('replaced by yours'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(await a.conflicts(), hasLength(1));
    await press(t, button('Keep local version'));
    await confirm(t, 'Keep local version');
    expect(find.text('Your version is now in the cloud'), findsOneWidget);
    expect(find.text('No conflicts to resolve'), findsOneWidget);
    expect(cloud.record('note', id)!['body'], 'By train');
    await go(t, '/settings/sync');
    expect(find.text('Up to date'), findsOneWidget);
    expect(find.text('Conflicts · 0'), findsOneWidget);
    expect(find.text('Waiting to upload · 0'), findsOneWidget);
    expect(find.textContaining('Last synchronized'), findsOneWidget);
  });

  testWidgets('a version that was not shown is never replaced', (t) async {
    final id = await clash();
    await open(t, '/settings/sync/conflicts');
    await b.note(id, {'body': 'By plane'});
    await b.sync();
    expect(find.text('By car'), findsOneWidget);
    await press(t, button('Keep local version'));
    await confirm(t, 'Keep local version');
    expect(find.textContaining('Nothing was decided'), findsOneWidget);
    expect(find.text('By plane'), findsOneWidget);
    expect(find.text('By train'), findsOneWidget);
    expect(cloud.record('note', id)!['body'], 'By plane');
    expect(button('Keep cloud version'), findsOneWidget);
  });

  testWidgets('offline nothing is claimed and a choice can be undone', (
    t,
  ) async {
    final id = await clash();
    await open(t, '/settings/sync/conflicts');
    a.online = false;
    await a.sync();
    await t.pumpAndSettle();
    expect(find.textContaining('You’re offline. The cloud versions'), findsOne);
    expect(find.text('In the cloud · last known'), findsOneWidget);
    await press(t, button('Keep cloud version'));
    expect(find.textContaining('nothing is discarded yet'), findsOneWidget);
    await confirm(t, 'Keep cloud version');
    expect(find.textContaining('Your decision is saved'), findsOneWidget);
    expect(find.text('Resolution pending synchronization'), findsOneWidget);
    expect(find.text('No conflicts to resolve'), findsOneWidget);
    expect((await a.read('note', id))!['body'], 'By train');
    await press(t, find.text('Undo'));
    expect(find.text('Resolution pending synchronization'), findsNothing);
    expect(button('Keep local version'), findsOneWidget);

    await press(t, button('Keep cloud version'));
    await confirm(t, 'Keep cloud version');
    await go(t, '/settings/sync');
    expect(find.text('Offline · local access'), findsOneWidget);
    expect(find.text('Resolutions pending · 1'), findsOneWidget);
    // The server answers again. Until the exchange it is still pending.
    a.online = true;
    a.worker.failure = null;
    a.worker.status = null;
    a.store.changed();
    await t.pumpAndSettle();
    expect(find.text('Resolution pending synchronization'), findsOneWidget);
    await press(t, button('Sync now'));
    expect(find.text('Up to date'), findsOneWidget);
    expect((await a.read('note', id))!['body'], 'By car');
  });

  testWidgets('the page works from the tap on and then names the time', (
    t,
  ) async {
    await clash();
    // As after an update of the app: a conflict, but no known time.
    await a.store.db.customStatement('UPDATE sync_state SET checked=NULL');
    await open(t, '/settings/sync');
    final late = _LateWorker(a.store, a.worker.rpc);
    runtime.sync = late;
    expect(find.text('Not checked with the cloud yet'), findsOneWidget);
    await t.ensureVisible(button('Sync now'));
    await t.pumpAndSettle();
    await t.tap(button('Sync now'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(late.synchronizing, isFalse);
    expect(find.text('Synchronizing…'), findsOneWidget);
    expect(find.text('Conflict requires attention'), findsNothing);
    late.gate.complete();
    await t.pumpAndSettle();
    expect(find.text('Conflict requires attention'), findsOneWidget);
    expect(find.textContaining('Last synchronized'), findsOneWidget);
    expect(find.text('Not checked with the cloud yet'), findsNothing);
  });

  testWidgets('a double tap decides once and shows its progress', (t) async {
    final id = await clash();
    await open(t, '/settings/sync/conflicts');
    final gate = Completer<void>();
    cloud.before = (_, _) => gate.future;
    final both = button('Keep both copies');
    await t.ensureVisible(both);
    await t.pumpAndSettle();
    await t.tap(both);
    await t.tap(both);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(t.widget<ActionButton>(both).loading, isTrue);
    for (final other in ['Keep local version', 'Keep cloud version']) {
      expect(t.widget<ActionButton>(button(other)).onTap, isNull);
    }
    gate.complete();
    await t.pumpAndSettle();
    expect(find.text('No conflicts to resolve'), findsOneWidget);
    expect(await a.store.list('note'), hasLength(2));
    expect(cloud.record('note', id)!['body'], 'By car');
  });

  testWidgets('two texts can be put together', (t) async {
    final id = await clash();
    await b.note(id, {'title': 'Trip to Rome'});
    await b.sync();
    await a.note(id, {'title': 'Summer trip'});
    await a.sync();
    await open(t, '/settings/sync/conflicts');
    expect(find.text('Summer trip'), findsNWidgets(2));
    expect(find.text('Trip to Rome'), findsOneWidget);
    await press(t, button('Review and merge changes'));
    await press(t, find.text('Both'));
    await press(t, find.text('Cloud').first);
    await press(t, button('Save'));
    expect(find.text('The merged version is now in the cloud'), findsOneWidget);
    final note = cloud.record('note', id)!;
    expect(note['title'], 'Trip to Rome');
    expect(note['body'], 'By car\n\nBy train');
  });

  testWidgets('a failed decision keeps both versions', (t) async {
    await clash();
    await open(t, '/settings/sync/conflicts');
    await a.store.db.customStatement('''
      CREATE TEMP TRIGGER fail BEFORE DELETE ON conflicts
      BEGIN SELECT RAISE(ABORT, 'full'); END
    ''');
    await press(t, button('Keep local version'));
    await confirm(t, 'Keep local version');
    expect(find.textContaining('Couldn’t save your choice'), findsOneWidget);
    expect(find.text('By train'), findsOneWidget);
    expect(t.widget<ActionButton>(button('Keep local version')).loading, false);
  });

  testWidgets('waiting and failed synchronization are told apart', (t) async {
    final id = await createNote(a.store, title: 'Trip');
    await everyone();
    await open(t, '/settings/sync');
    expect(find.text('Up to date'), findsOneWidget);
    await a.note(id, {'body': 'New'});
    await t.pumpAndSettle();
    expect(find.text('Changes waiting to upload'), findsOneWidget);
    expect(find.text('Waiting to upload · 1'), findsOneWidget);
    expect(find.text('Conflicts · 0'), findsOneWidget);
    await go(t, '/settings/sync/conflicts');
    expect(find.text('No conflicts to resolve'), findsOneWidget);
    expect(find.text('Edited note'), findsOneWidget);
    expect(find.text('Trip'), findsOneWidget);
    cloud.answer = (name, _, answer) =>
        name == 'mutate' ? {'status': 'retryable'} : answer;
    await a.sync();
    await go(t, '/settings/sync');
    expect(find.text('Synchronization failed'), findsOneWidget);
    expect(find.text('Waiting to upload · 1'), findsOneWidget);
    cloud.answer = null;
    await press(t, button('Sync now'));
    expect(find.text('Up to date'), findsOneWidget);
    expect(find.text('Everything is synchronized'), findsOneWidget);
  });

  test('a change far down in a long text is shown', () {
    final lines = [for (var i = 0; i < 40; i++) 'Line $i'];
    final (here, there) = changedLines(
      ([...lines]..[30] = 'Mine').join('\n'),
      ([...lines]..[30] = 'Theirs').join('\n'),
    );
    expect(here, '…\nLine 29\nMine\nLine 31\n…');
    expect(there, '…\nLine 29\nTheirs\nLine 31\n…');
    expect(changedLines('a', 'a\nb'), ('a', 'a\nb'));
    expect(changedLines('', 'b'), ('', 'b'));
  });

  /// One conflict of every kind.
  Future<void> everyKind() async {
    await clash(
      title: 'A trip with a rather long title that needs more than one line',
    );
    final list = await checklist(a, 'Groceries', ['Milk', 'Bread', 'Eggs']);
    final sorted = await checklist(a, 'Packing', ['Shoes', 'Shirts', '']);
    final trashed = await createNote(a.store, title: 'Old plan', body: 'Text');
    final purged = await checklist(a, 'Party', ['Cake']);
    final newer = await createNote(a.store, title: 'Letter', body: 'Text');
    await saveLabel(b.store, 'Work');
    await saveLabel(a.store, 'Family');
    await Schedules.save(a.store, _reminder);
    await everyone();
    final family = (await a.store.list('label'))
        .firstWhere((label) => label['name'] == 'Family')['label_id']!;
    await b.item(list, 'Milk', {'content': 'Oat milk'});
    await b.item(sorted, 'Shoes', {'position': '9000'});
    await b.trash(trashed);
    await b.purge(purged);
    await b.note(newer, {'body': 'A newer text'});
    await b.change('label', '$family', 'label.update', {'name': 'Relatives'});
    await saveLabel(b.store, 'Home');
    await Schedules.save(b.store, {
      ..._reminder,
      'repeat': 'WEEKLY',
      'message': 'By transfer',
    });
    await b.sync();
    await a.item(list, 'Milk', {'content': 'Soy milk'});
    await a.item(sorted, 'Shoes', {'position': '2500'});
    await a.note(trashed, {'body': 'A better text'});
    await a.item(purged, 'Cake', {'completed': true});
    await a.trash(newer);
    await a.change('label', '$family', 'label.update', {'name': 'Parents'});
    await saveLabel(a.store, 'home');
    await Schedules.save(a.store, {..._reminder, 'anchor': '2030-01-01T09:00'});
    await a.sync();
  }

  testWidgets('only what a record supports is offered', (t) async {
    await everyKind();
    final offered = {
      for (final conflict in await a.conflicts())
        (conflict.key.kind, conflict.clash): (
          conflict.canKeepLocal,
          conflict.canKeepBoth,
          conflict.canMerge,
        ),
    };
    expect(offered, {
      ('note', Clash.edited): (true, true, true),
      ('item', Clash.edited): (true, true, true),
      ('note', Clash.order): (true, false, false),
      ('note', Clash.trashed): (true, false, false),
      ('note', Clash.gone): (true, false, false),
      ('note', Clash.deletedHere): (true, false, false),
      ('label', Clash.edited): (true, false, false),
      ('label', Clash.sameName): (true, false, false),
      ('schedule', Clash.edited): (true, false, false),
    });
    await open(t, '/settings/sync/conflicts', size: const Size(452, 9000));
    expect(button('Keep local version'), findsNWidgets(9));
    expect(button('Keep cloud version'), findsNWidgets(9));
    expect(button('Keep both copies'), findsNWidgets(2));
    expect(button('Review and merge changes'), findsNWidgets(2));
    for (final name in [
      'Groceries',
      'Packing',
      'Old plan',
      'Party',
      'Letter',
      'Pay the rent',
    ]) {
      expect(find.text(name), findsWidgets, reason: name);
    }
    expect(find.textContaining('Note.'), findsOneWidget);
    if (capture) await snap(t, 'conflicts/all');
  });

  for (final appearance in Appearance.values) {
    testWidgets('every kind fits in ${appearance.name}', (t) async {
      await everyKind();
      final handle = t.ensureSemantics();
      await open(t, '/settings/sync/conflicts');
      scope.read(appearanceProvider.notifier).select(appearance);
      final problems = <String>[];
      for (final (size, text, brightness) in [
        (const Size(452, 985), 1.0, Brightness.light),
        if (appearance == Appearance.system)
          (const Size(452, 985), 1.0, Brightness.dark),
        (const Size(320, 568), 2.0, Brightness.light),
        (const Size(852, 393), 1.3, Brightness.light),
      ]) {
        t.view.physicalSize = size;
        t.platformDispatcher
          ..textScaleFactorTestValue = text
          ..platformBrightnessTestValue = brightness;
        final shape =
            '${appearance.name}-${brightness.name}-${size.width.toInt()}-$text';
        for (final path in ['/settings/sync', '/settings/sync/conflicts']) {
          await go(t, path);
          final page = find.byKey(const ValueKey('screen-scroll')).last;
          for (var i = 0; i < 3; i++) {
            if (capture) {
              await snap(t, 'conflicts/$shape${path.replaceAll('/', '-')}-$i');
            }
            final named = await labeledTapTargetGuideline.evaluate(t);
            if (!named.passed) problems.add('$shape $path: ${named.reason}');
            await t.drag(page, Offset(0, -size.height));
            await t.pumpAndSettle();
            final error = t.takeException();
            if (error != null) problems.add('$shape $path: $error');
          }
        }
        // The merge sheet, also with an open keyboard.
        await go(t, '/settings/sync/conflicts');
        await press(t, button('Review and merge changes').first);
        t.view.viewInsets = FakeViewPadding(bottom: size.height / 3);
        await t.pumpAndSettle();
        final error = t.takeException();
        if (error != null) problems.add('$shape merge: $error');
        if (capture) await snap(t, 'conflicts/$shape-merge');
        t.view.viewInsets = FakeViewPadding.zero;
        await t.pumpAndSettle();
        await press(t, find.text('Cancel'));
      }
      handle.dispose();
      expect(problems, isEmpty);
    });
  }
}

/// The time between the tap and the exchange, while the sign-in is checked.
class _LateWorker extends SyncWorker {
  _LateWorker(super.store, super.rpc);
  final gate = Completer<void>();

  @override
  Future<void> run({bool force = false}) async {
    await gate.future;
    await super.run(force: force);
  }
}
