import 'dart:async';

import 'package:dayora/app/shell.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/core/tokens.dart';
import 'package:dayora/shared/live.dart';
import 'package:dayora/shared/surface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/account_fixture.dart';

void main() {
  Widget host(Widget child, {bool visible = true}) => MaterialApp(
    theme: dayoraTheme(Palette.light),
    home: Scaffold(
      body: TickerMode(
        enabled: visible,
        child: Center(child: child),
      ),
    ),
  );

  testWidgets('LiveQuery reads once per change and ignores rebuilds', (
    t,
  ) async {
    final source = ValueNotifier(0);
    var reads = 0;
    Widget query() => LiveQuery<int>(
      source: source,
      load: () async {
        reads++;
        return source.value;
      },
      builder: (_, s) => Text('${s.data}'),
    );
    await t.pumpWidget(host(query()));
    await t.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await t.pumpWidget(host(query()));
    }
    expect(reads, 1);
    source.value = 1;
    await t.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('1'), findsOneWidget);

    // Hidden: the change is remembered and read once on return.
    await t.pumpWidget(host(query(), visible: false));
    source
      ..value = 2
      ..value = 3;
    await t.pump();
    expect(reads, 2);
    await t.pumpWidget(host(query()));
    await t.pumpAndSettle();
    expect(reads, 3);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('LiveQuery keeps the last result while reading a burst', (
    t,
  ) async {
    final source = ValueNotifier(0);
    var gate = Completer<int>();
    var reads = 0;
    await t.pumpWidget(
      host(
        LiveQuery<int>(
          source: source,
          load: () {
            reads++;
            return gate.future;
          },
          builder: (_, s) => Text(s.hasData ? '${s.data}' : 'empty'),
        ),
      ),
    );
    gate.complete(7);
    await t.pumpAndSettle();
    gate = Completer<int>();
    source
      ..value = 1
      ..value = 2
      ..value = 3;
    await t.pump();
    expect(find.text('7'), findsOneWidget);
    expect(reads, 2);
    gate.complete(9);
    await t.pumpAndSettle();
    expect(find.text('9'), findsOneWidget);
    // The burst that arrived during the read shares one follow-up.
    expect(reads, lessThanOrEqualTo(3));
  });

  testWidgets('DaySwitch supports tap, drag, keyboard and semantics', (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    var on = false;
    await t.pumpWidget(
      host(
        StatefulBuilder(
          builder: (_, update) => DaySwitch(
            on,
            (v) => update(() => on = v),
            label: 'Morning alarm',
          ),
        ),
      ),
    );
    expect(t.getSize(find.byType(DaySwitch)), const Size(48, 48));
    await t.tap(find.byType(DaySwitch));
    await t.pumpAndSettle();
    expect(on, isTrue);
    expect(
      t.getSemantics(find.bySemanticsLabel('Morning alarm')),
      isSemantics(
        label: 'Morning alarm',
        hasToggledState: true,
        isToggled: true,
        hasTapAction: true,
        isFocusable: true,
      ),
    );
    await t.fling(find.byType(DaySwitch), const Offset(-40, 0), 800);
    await t.pumpAndSettle();
    expect(on, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    expect(on, isTrue);
    semantics.dispose();
  });

  test('Text styles carry the optical size of their font size', () {
    final style = typography(Palette.light.ink).headlineMedium!;
    expect(style.fontVariations, opticalSize(style.fontSize!));
    final small = style.sized(12, 16);
    expect(small.fontVariations, opticalSize(12));
    expect(small.height, 16 / 12);
    expect(opticalSize(56), opticalSize(40));
  });

  testWidgets('Schedule sheet keeps the hub and its tab beneath', (t) async {
    await startWorkspace(t);
    await t.tap(find.byKey(const ValueKey('nav-reminders')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('reminder-tab')));
    await t.pumpAndSettle();
    await t.tap(find.text('Create a Reminder'));
    await t.pumpAndSettle();
    expect(find.text('New reminder'), findsOneWidget);
    // The real page stays mounted under the sheet.
    expect(find.text('No reminders yet'), findsOneWidget);
    await t.tap(find.byTooltip('Back').last);
    await t.pumpAndSettle();
    expect(find.text('New reminder'), findsNothing);
    expect(find.text('No reminders yet'), findsOneWidget);
  });

  testWidgets('navigation returns only after a closing sheet has gone', (
    t,
  ) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(393, 852);
    addTearDown(t.view.reset);
    await startWorkspace(t);
    await t.tap(find.byKey(const ValueKey('nav-reminders')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('reminder-tab')));
    await t.pumpAndSettle();
    await t.tap(find.text('Create a Reminder'));
    await t.pumpAndSettle();
    final bar = find.byType(BranchNavigation);
    expect(bar, findsNothing);
    await t.binding.handlePopRoute();
    await t.pump();
    double shown() => t
        .widget<Opacity>(find.ancestor(of: bar, matching: find.byType(Opacity)))
        .opacity;
    await t.pump(const Duration(milliseconds: 120));
    expect(find.text('New reminder'), findsOneWidget);
    expect(shown(), 0);
    await t.pumpAndSettle();
    expect(find.text('New reminder'), findsNothing);
    expect(shown(), 1);
  });
}
