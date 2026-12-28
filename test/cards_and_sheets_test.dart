// Notes grid, note colours, alarms, reminders and bright theme headers.
import 'package:dayora/app/account_runtime.dart';
import 'package:dayora/app/router.dart';
import 'package:dayora/core/palette.dart';
import 'package:dayora/features/notes/account_store.dart';
import 'package:dayora/features/notes/notes_pages.dart';
import 'package:dayora/features/reminders/pages.dart';
import 'package:dayora/features/reminders/schedules.dart';
import 'package:dayora/shared/masonry.dart';
import 'package:dayora/shared/motion.dart';
import 'package:dayora/shared/surface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/pages.dart';

void main() {
  prepare();

  group('note colours', () {
    for (final p in Palette.values) {
      test('${p.name} are vivid and readable', () {
        for (final color in NoteColor.values) {
          final n = p.noteStyle(color);
          final why = '${p.name} ${color.name}';
          for (final ink in [n.ink, n.soft, n.accent]) {
            expect(
              contrastRatio(ink, n.fill),
              greaterThanOrEqualTo(4.5),
              reason: why,
            );
          }
          if (color == NoteColor.plain) continue;
          for (final ink in [n.ink, n.soft, n.accent]) {
            expect(
              contrastRatio(ink, n.tint),
              greaterThanOrEqualTo(4.5),
              reason: '$why chip',
            );
          }
          expect(n.edge, isNot(n.fill), reason: why);
          if (color == NoteColor.gray) continue;
          final tone = HSVColor.fromColor(n.fill);
          expect(
            tone.saturation,
            greaterThan(p.darkMode ? .6 : .2),
            reason: why,
          );
        }
        final fills = NoteColor.values.map(p.note).toSet();
        expect(fills, hasLength(NoteColor.values.length));
        expect(fills, isNot(contains(p.background)));
      });
    }

    testWidgets('a coloured note uses its own ink in the editor', (t) async {
      shape(t, const Size(393, 852));
      final scope = await seeded(t);
      await visit(t, scope.read(routerProvider), '/notes/edit/b');
      final p = t.element(find.byType(Scaffold).last).palette;
      final n = p.noteStyle(NoteColor.blue);
      final page = t.widget<Scaffold>(
        find
            .ancestor(
              of: find.byTooltip('Note colour'),
              matching: find.byType(Scaffold),
            )
            .first,
      );
      expect(page.backgroundColor, n.fill);
      final title = t.widget<TextField>(find.byType(TextField).first);
      expect(title.style!.color, n.ink);
      final hint = Theme.of(t.element(find.byType(TextField).first)).hintColor;
      expect(hint, n.soft);
    });
  });

  group('notes grid', () {
    for (final size in const [
      Size(320, 568),
      Size(393, 852),
      // The owner's phone, which used to show three narrow columns.
      Size(452.27, 985.6),
      Size(852, 393),
      Size(1200, 800),
    ]) {
      testWidgets('two equal columns at ${size.width}', (t) async {
        shape(t, size);
        final scope = await seeded(t);
        final store = scope.read(accountRuntimeProvider)!.store!;
        for (var i = 0; i < 7; i++) {
          await createNote(
            store,
            title: 'Note $i',
            body: List.filled(i == 0 ? 9 : i % 3 + 1, 'line').join('\n'),
          );
        }
        await visit(t, scope.read(routerProvider), '/notes');
        final grid = t.renderObject<RenderMasonry>(
          find.byType(MasonryGrid).last,
        );
        final origin = grid.localToGlobal(Offset.zero);
        final column = (grid.size.width - 8) / 2;
        final cells = <Rect>[];
        grid.visitChildren((child) {
          final box = child as RenderBox;
          cells.add(box.localToGlobal(Offset.zero, ancestor: grid) & box.size);
        });
        expect(cells, hasLength(8));
        expect(cells.map((c) => c.width), everyElement(closeTo(column, .01)));
        final lefts = cells.map((c) => c.left.round()).toSet();
        expect(lefts, {0, (column + 8).round()});
        // No gap opens beside a taller card.
        for (final left in lefts) {
          final stack = cells.where((c) => c.left.round() == left).toList()
            ..sort((a, b) => a.top.compareTo(b.top));
          expect(stack.first.top, 0);
          for (var i = 1; i < stack.length; i++) {
            expect(stack[i].top - stack[i - 1].bottom, closeTo(8, .01));
          }
        }
        // Equal outer margins. A wide window also shows the side navigation.
        final pane = t.getRect(
          find.byKey(const ValueKey('screen-scroll')).last,
        );
        expect(origin.dx - pane.left, 12);
        expect(pane.right - origin.dx - grid.size.width, closeTo(12, .01));
        expect(t.takeException(), isNull);
      });
    }
  });

  Future<(AccountStore, GoRouter)> open(WidgetTester t, [String? page]) async {
    shape(t, const Size(393, 852));
    final scope = await seeded(t);
    final router = scope.read(routerProvider);
    if (page != null) await visit(t, router, page);
    return (scope.read(accountRuntimeProvider)!.store!, router);
  }

  Future<void> alter(AccountStore store, String id, Document changes) async {
    final key = NoteKey('schedule', id);
    await store.put('records', key, {...?await store.read(key), ...changes});
    store.changed();
  }

  group('alarms', () {
    test('all seven days read Every Day', () {
      String label(String repeat, List<int> days) =>
          repeatLabel({'repeat': repeat, 'days': days});
      expect(label('CUSTOM', [7, 1, 2, 3, 4, 5, 6]), 'Every Day');
      expect(label('DAILY', []), 'Every Day');
      expect(label('CUSTOM', [1, 2, 3, 4, 5, 6]), isNot('Every Day'));
    });

    testWidgets('the card drops the default name and keeps others', (t) async {
      final (store, router) = await open(t, '/reminders?show=alarms');
      expect(find.text('Morning workout'), findsOneWidget);
      final label = t.getRect(find.text('Mon, Wed, Fri'));
      final time = t.getRect(find.textContaining('6:30'));
      // The repeat days stand below the time with room above them.
      expect(label.top - time.bottom, greaterThanOrEqualTo(12));
      await alter(store, 'r0', {
        'title': 'Alarm',
        'days': [1, 2, 3, 4, 5, 6, 7],
      });
      await t.pumpAndSettle();
      expect(find.text('Alarm'), findsNothing);
      expect(find.text('Every Day'), findsOneWidget);
      router.go('/reminders');
    });

    testWidgets('choosing seven days updates the form', (t) async {
      await open(t, '/reminders/edit/r0');
      expect(find.text('Mon, Wed, Fri'), findsWidgets);
      for (final day in ['Tuesday', 'Thursday', 'Saturday', 'Sunday']) {
        await t.tap(find.bySemanticsLabel(day));
        await t.pumpAndSettle();
      }
      expect(find.text('Every Day'), findsOneWidget);
      expect(find.textContaining('Next ·'), findsNothing);
    });

    testWidgets('a tap takes one day out of Every Day', (t) async {
      final (store, router) = await open(t, '/reminders?show=alarms');
      await alter(store, 'r0', {'repeat': 'DAILY', 'days': <int>[]});
      router.go('/reminders/edit/r0');
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('Sunday'));
      await t.pumpAndSettle();
      expect(find.text('Mon, Tue, Wed, Thu, Fri, Sat'), findsWidgets);
    });

    testWidgets('neither do reminders', (t) async {
      await open(t, '/reminders/edit/r1');
      expect(find.text('Edit reminder'), findsOneWidget);
      expect(find.textContaining('Next ·'), findsNothing);
    });
  });

  group('sheet', () {
    final handle = find.byType(SheetHandle);

    testWidgets('follows the finger and returns after a short drag', (t) async {
      await open(t, '/reminders/edit/r0');
      final rest = t.getCenter(handle).dy;
      final finger = await t.startGesture(Offset(196, rest - 40));
      await finger.moveBy(const Offset(0, 20));
      await t.pump();
      var last = t.getCenter(handle).dy;
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(0, 20));
        await t.pump();
        expect(t.getCenter(handle).dy - last, closeTo(20, .5));
        last = t.getCenter(handle).dy;
      }
      await t.pump(const Duration(milliseconds: 300));
      await finger.up();
      await t.pumpAndSettle();
      expect(t.getCenter(handle).dy, closeTo(rest, .5));
    });

    for (final (name, above) in [('handle', 0.0), ('area above', 60.0)]) {
      testWidgets('dragging the $name closes it without a jump', (t) async {
        await open(t, '/reminders/edit/r0');
        final start = t.getCenter(handle) - Offset(0, above);
        final finger = await t.startGesture(start);
        for (var i = 0; i < 12; i++) {
          await finger.moveBy(const Offset(0, 30));
          await t.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
        var last = t.getCenter(handle).dy;
        await t.pump();
        for (var i = 0; i < 30 && handle.evaluate().isNotEmpty; i++) {
          final y = t.getCenter(handle).dy;
          expect(y, greaterThanOrEqualTo(last - .5));
          expect(y - last, lessThan(180));
          last = y;
          await t.pump(const Duration(milliseconds: 16));
        }
        await t.pumpAndSettle();
        expect(handle, findsNothing);
        expect(find.byType(ScheduleHub), findsOneWidget);
      });
    }

    testWidgets('a tap on the handle or above it closes it', (t) async {
      final (_, router) = await open(t, '/reminders/edit/r0');
      await t.tap(handle);
      await t.pumpAndSettle();
      expect(handle, findsNothing);
      await visit(t, router, '/reminders/edit/r0');
      await t.tapAt(const Offset(196, 50));
      await t.pumpAndSettle();
      expect(handle, findsNothing);
      expect(find.byType(ScheduleHub), findsOneWidget);
    });
  });

  group('reminder card', () {
    testWidgets('has a bell and no delivery text', (t) async {
      final (store, _) = await open(t, '/reminders?show=reminders');
      final engine = Schedules.instances[store]!;
      expect(find.byIcon(Icons.notifications_outlined), findsOneWidget);
      final ring = t.widget<CompletionRing>(find.byType(CompletionRing));
      expect(ring.done, isFalse);
      expect(find.byTooltip('Complete reminder'), findsOneWidget);
      engine.states.remove('r1');
      store.changed();
      await t.pumpAndSettle();
      expect(find.text('Study DBMS'), findsOneWidget);
      expect(find.text('Not scheduled on this device'), findsNothing);
      expect(find.byTooltip('Complete reminder'), findsNothing);
      // A real delivery problem is still shown.
      engine.states['r1'] = {
        'status': 'missed',
        'occurrence': 's2',
        'at': DateTime(2026, 12, 19, 19, 30).millisecondsSinceEpoch,
      };
      store.changed();
      await t.pumpAndSettle();
      expect(find.text('Missed'), findsOneWidget);
    });
  });

  test('selected tabs and destinations stand out in Lemon and Indigo', () {
    for (final p in [Palette.lemon, Palette.indigo]) {
      expect(contrastRatio(p.activeTab, p.track), greaterThan(3));
      expect(contrastRatio(p.activeNav, p.surface), greaterThan(3));
      expect(contrastRatio(p.activeTabInk, p.activeTab), greaterThan(4.5));
      expect(contrastRatio(p.activeNavInk, p.activeNav), greaterThan(4.5));
    }
  });
}
