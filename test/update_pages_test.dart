import 'dart:io';

import 'package:dayora/app/dayora_app.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/features/appearance/appearance.dart';
import 'package:dayora/features/updates/release.dart';
import 'package:dayora/features/updates/update_view.dart';
import 'package:dayora/features/updates/updater.dart';
import 'package:dayora/shared/surface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';
import 'support/capture.dart';
import 'support/releases.dart';

/// An updater whose state the test decides. What was tapped is only counted.
class Staged extends Updater {
  Staged(this.android) : super(android, UpdateSource.app) {
    installed = (
      name: '1.0.0',
      code: 1,
      sdk: 36,
      downloads: '${android.folder.path}/downloads',
      records: android.records.path,
    );
  }
  final FakeAndroid android;
  final taps = <String>[];
  bool news = false, kept = false;
  int tellings = 0;

  void show(
    UpdatePhase phase, {
    Release? offer,
    String? problem,
    int received = 0,
    bool asks = false,
  }) {
    this
      ..phase = phase
      ..offer = offer
      ..problem = problem
      ..received = received
      ..needsPermission = asks;
    notifyListeners();
  }

  @override
  bool get announces => news;
  @override
  bool get installable => kept;
  @override
  Future<void> told() async {
    news = false;
    tellings++;
  }

  @override
  Future<void> check({bool manual = false}) async => taps.add('check');
  @override
  Future<void> download() async => taps.add('download');
  @override
  void cancelDownload() => taps.add('cancel');
  @override
  Future<void> install() async => taps.add('install');
  @override
  Future<void> openPermission() async => taps.add('settings');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const capture = bool.fromEnvironment('DAYORA_CAPTURE');
  late Staged updater;
  late FakeAndroid android;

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
    android = FakeAndroid(Directory('unused'));
    updater = Staged(android);
  });

  Future<GoRouter> open(
    WidgetTester t, [
    Size size = const Size(393, 852),
  ]) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(t.view.reset);
    await startWorkspace(t, updater: updater);
    return ProviderScope.containerOf(
      t.element(find.byType(DayoraApp)),
      listen: false,
    ).read(routerProvider);
  }

  /// Long enough for the page to rest and the dialog to arrive.
  Future<void> wait(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 700));
    await t.pumpAndSettle();
  }

  Finder dialog() => find.byType(UpdateDialog);

  testWidgets('the dialog names both versions and what is new', (t) async {
    await open(t);
    updater
      ..news = true
      ..show(UpdatePhase.available, offer: release(2));
    await wait(t);
    expect(find.text('New version available'), findsOneWidget);
    expect(find.text('Dayora 1.0.2'), findsOneWidget);
    expect(find.text('Installed: 1.0.0'), findsOneWidget);
    expect(find.text('Download: 67 MB'), findsOneWidget);
    expect(find.text('Notes open faster.'), findsOneWidget);
    expect(find.byType(AppIcon), findsOneWidget);
    expect(updater.tellings, 1);
    await t.tap(find.text('Update now'));
    expect(updater.taps, ['download']);

    updater.show(
      UpdatePhase.downloading,
      offer: release(2),
      received: 33550000,
    );
    await t.pumpAndSettle();
    expect(find.text('Downloading…'), findsOneWidget);
    expect(find.text('34 MB of 67 MB'), findsOneWidget);
    await t.tap(find.text('Cancel download'));
    updater.show(UpdatePhase.verifying, offer: release(2));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Cancel download'), findsNothing);

    updater
      ..kept = true
      ..show(UpdatePhase.ready, offer: release(2));
    await t.pumpAndSettle();
    expect(find.text('Ready to install'), findsOneWidget);
    await t.tap(find.text('Install'));
    updater.show(UpdatePhase.ready, offer: release(2), asks: true);
    await t.pumpAndSettle();
    expect(find.textContaining('Allow from this source'), findsOneWidget);
    await t.tap(find.text('Open settings'));
    updater.show(
      UpdatePhase.cancelled,
      offer: release(2),
      problem: 'Your installed version stays as it is.',
    );
    await t.pumpAndSettle();
    expect(find.text('Installation cancelled'), findsOneWidget);
    await t.tap(find.text('Install'));
    expect(updater.taps, [
      'download',
      'cancel',
      'install',
      'settings',
      'install',
    ]);
    updater
      ..kept = false
      ..show(UpdatePhase.failed, offer: release(2), problem: 'It broke off.');
    await t.pumpAndSettle();
    expect(find.text('Update failed'), findsOneWidget);
    expect(find.text('It broke off.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await t.tap(find.text('Remind me later'));
    await wait(t);
    expect(dialog(), findsNothing);
  });

  testWidgets('it opens once and never into something else', (t) async {
    final router = await open(t);
    Future<void> offered() async {
      updater
        ..news = true
        ..show(UpdatePhase.available, offer: release(2));
      await wait(t);
    }

    // A ringing alarm, a page of its own, another dialog, a sheet, the keyboard.
    android.alarm = true;
    await offered();
    expect(dialog(), findsNothing);
    android.alarm = false;
    router.go('/notes/new');
    await wait(t);
    await offered();
    expect(dialog(), findsNothing);
    router.go('/notes');
    await wait(t);
    expect(dialog(), findsNothing);
    updater.news = false;
    router.go('/home');
    await wait(t);
    final root = router.routerDelegate.navigatorKey.currentContext!;
    showDayDialog<void>(
      root,
      (_) => const DayDialog(
        title: 'Important',
        content: Text('Not now'),
        actions: [],
      ),
    );
    await t.pumpAndSettle();
    await offered();
    expect(dialog(), findsNothing);
    Navigator.pop(root);
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await offered();
    expect(dialog(), findsNothing);
    t.view.viewInsets = FakeViewPadding.zero;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await offered();
    expect(dialog(), findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // Back at rest it comes, exactly once.
    router.go('/settings');
    await wait(t);
    expect(dialog(), findsOneWidget);
    await t.tap(find.text('Remind me later'));
    await wait(t);
    router.go('/home');
    await wait(t);
    expect(dialog(), findsNothing);
    expect(updater.tellings, 1);
  });

  for (final look in Appearance.values) {
    for (final dark in look == Appearance.system ? [false, true] : [false]) {
      final name = '${look.name}${dark ? ' at night' : ''}';
      testWidgets('dialog and About fit and stay readable: $name', (t) async {
        final handle = t.ensureSemantics();
        t.platformDispatcher.platformBrightnessTestValue = dark
            ? Brightness.dark
            : Brightness.light;
        addTearDown(t.platformDispatcher.clearAllTestValues);
        final router = await open(t);
        ProviderScope.containerOf(t.element(find.byType(DayoraApp)))
            .read(appearanceProvider.notifier)
            .select(look);
        await t.pumpAndSettle();
        for (final (size, text) in [
          (const Size(393, 852), 1.0),
          (const Size(320, 568), 2.0),
          (const Size(1024, 600), 1.3),
        ]) {
          t.view.physicalSize = size;
          t.platformDispatcher.textScaleFactorTestValue = text;
          router.go('/home');
          await t.pumpAndSettle();
          updater
            ..news = true
            ..show(
              UpdatePhase.available,
              offer: release(2, {'minimumVersionCode': 2}),
            );
          await wait(t);
          expect(dialog(), findsOneWidget);
          expect(find.textContaining('sync is paused'), findsOneWidget);
          await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(t, meetsGuideline(androidTapTargetGuideline));
          final p = t.element(dialog()).palette;
          expect(p, look.resolve(dark ? Brightness.dark : Brightness.light));
          if (capture) await snap(t, 'update/$name-${size.width.round()}');
          updater.show(
            UpdatePhase.downloading,
            offer: updater.offer,
            received: 1000,
          );
          await t.pumpAndSettle();
          await t.ensureVisible(find.text('Hide'));
          await t.tap(find.text('Hide'));
          await t.pumpAndSettle();
          router.go('/settings/about');
          updater.show(
            UpdatePhase.failed,
            offer: updater.offer,
            problem: 'The download was interrupted.',
          );
          await t.pumpAndSettle();
          expect(find.text('Update failed'), findsOneWidget);
          await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
          if (capture) await snap(t, 'about/$name-${size.width.round()}');
          expect(t.takeException(), isNull);
        }
        handle.dispose();
      });
    }
  }

  testWidgets('About tells the state exactly and Settings points to it', (
    t,
  ) async {
    final router = await open(t);
    router.go('/settings');
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('About Dayora'),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    expect(find.widgetWithText(Pill, 'Update'), findsNothing);
    updater.show(UpdatePhase.available, offer: release(2));
    await t.pumpAndSettle();
    expect(find.widgetWithText(Pill, 'Update'), findsOneWidget);
    await t.tap(find.text('About Dayora'));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/settings/about');
    expect(find.text('Version 1.0.0 (1)'), findsOneWidget);
    expect(find.text('Dayora 1.0.2 · 67 MB'), findsOneWidget);
    await t.tap(find.text('Update now'));

    for (final phase in UpdatePhase.values) {
      updater.show(phase, problem: 'More about it');
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text(phase.label), findsWidgets, reason: phase.name);
      expect(
        find.text('You’re up to date'),
        phase == UpdatePhase.upToDate ? findsOneWidget : findsNothing,
      );
      expect(find.text('Update now'), findsNothing);
    }
    await t.tap(find.text('Check for updates'));
    expect(updater.taps, ['download', 'check']);

    expect(find.text('GitHub repository'), findsOneWidget);
    // Pages that do not exist are neither opened nor agreed to.
    await t.ensureVisible(find.text('Terms of Service'));
    await t.pumpAndSettle();
    expect(find.widgetWithText(Pill, 'Not available yet'), findsNWidgets(2));
    await t.tap(find.text('Terms of Service'));
    await t.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    // Back is at the top of the page and scrolls with it.
    await t.fling(find.text('Terms of Service'), const Offset(0, 900), 2000);
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Back'));
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/settings');
    expect(find.textContaining('you agree'), findsNothing);
  });

  testWidgets('What’s new opens the same dialog at any time', (t) async {
    final router = await open(t);
    updater.show(UpdatePhase.available, offer: release(2));
    router.go('/settings/about');
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('What’s new'));
    await t.pumpAndSettle();
    await t.tap(find.text('What’s new'));
    await t.pumpAndSettle();
    expect(dialog(), findsOneWidget);
    expect(find.text('Alarms show their label.'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(router.state.uri.path, '/settings/about');
  });
}
