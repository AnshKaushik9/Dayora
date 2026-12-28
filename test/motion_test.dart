import 'dart:async';

import 'package:dayora/core/palette.dart';
import 'package:dayora/core/theme.dart';
import 'package:dayora/features/reminders/today.dart';
import 'package:dayora/shared/motion.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Cached so rebuilds do not start a theme transition.
final theme = dayoraTheme(Palette.light);

Widget host(Widget child, {bool reduced = false}) => MaterialApp(
  theme: theme,
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Scaffold(body: Center(child: child)),
  ),
);

Finder fade() => find.descendant(
  of: find.byType(Reveal),
  matching: find.byType(FadeTransition),
);

void main() {
  testWidgets('Reveal plays once and ignores refreshes and reordering', (
    t,
  ) async {
    await t.pumpWidget(host(const Reveal(child: Text('Card'))));
    expect(t.widget<FadeTransition>(fade()).opacity.value, 0);
    await t.pumpAndSettle();
    expect(fade(), findsNothing);
    await t.pumpWidget(host(const Reveal(order: 4, child: Text('Updated'))));
    await t.pump(const Duration(milliseconds: 20));
    expect(find.text('Updated'), findsOneWidget);
    expect(fade(), findsNothing);
  });

  testWidgets('Reveal keeps the state of its content when it finishes', (
    t,
  ) async {
    await t.pumpWidget(host(const Reveal(child: TextField())));
    await t.pump(const Duration(milliseconds: 20));
    await t.enterText(find.byType(TextField), 'Draft');
    final state = t.state(find.byType(TextField));
    await t.pumpAndSettle();
    expect(t.state(find.byType(TextField)), same(state));
    expect(find.text('Draft'), findsOneWidget);
  });

  testWidgets('reduced motion shows final states without animating', (t) async {
    Widget all(bool selected) => host(
      Column(
        children: [
          const Reveal(order: 3, child: Text('Card')),
          Pop(trigger: selected, child: const Text('Icon')),
          const PressScale(child: Text('Tile')),
        ],
      ),
      reduced: true,
    );
    await t.pumpWidget(all(false));
    await t.pumpWidget(all(true));
    expect(find.byType(Animate), findsNothing);
    expect(t.hasRunningAnimations, false);
  });

  testWidgets('Pop skips first build and plays only when selected', (t) async {
    Widget pop(bool selected) =>
        host(Pop(trigger: selected, play: selected, child: const Text('Icon')));
    await t.pumpWidget(pop(false));
    expect(find.byType(Animate), findsNothing);
    await t.pumpWidget(pop(true));
    expect(find.byType(Animate), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1));
    expect(t.hasRunningAnimations, true);
    await t.pumpAndSettle();
    await t.pumpWidget(pop(false));
    expect(t.hasRunningAnimations, false);
  });

  testWidgets('PressScale keeps taps and returns to full size', (t) async {
    var taps = 0;
    await t.pumpWidget(
      host(
        PressScale(
          child: InkWell(
            onTap: () => taps++,
            child: const SizedBox(width: 100, height: 100),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final tile = find.byType(InkWell);
    final gesture = await t.startGesture(t.getCenter(tile));
    await t.pumpAndSettle();
    expect(t.getRect(tile).width, closeTo(97, .01));
    await gesture.up();
    await t.pumpAndSettle();
    expect(t.getRect(tile).width, 100);
    expect(taps, 1);
  });

  testWidgets('Completion follows quick taps and comes back when it fails', (
    t,
  ) async {
    final saved = <bool>[];
    late Completer<void> result;
    var done = false;
    late StateSetter update;
    await t.pumpWidget(
      host(
        StatefulBuilder(
          builder: (_, set) {
            update = set;
            return Completion(
              done: done,
              save: (value) {
                saved.add(value);
                result = Completer<void>();
                return result.future;
              },
              builder: (_, done, toggle) =>
                  TextButton(onPressed: toggle, child: Text('$done')),
            );
          },
        ),
      ),
    );
    final button = find.byType(TextButton);
    await t.tap(button);
    await t.pump();
    expect(find.text('true'), findsOneWidget, reason: 'shown before stored');
    // Taps during the save are not lost: the last one is stored next.
    await t.tap(button);
    await t.pump();
    expect(find.text('false'), findsOneWidget);
    expect(saved, [true]);
    result.complete();
    await t.pump();
    expect(saved, [true, false]);
    result.complete();
    await t.pumpAndSettle();
    expect(find.text('false'), findsOneWidget);
    await t.tap(button);
    await t.pump();
    result.completeError(StateError('storage'));
    await t.pumpAndSettle();
    expect(find.text('false'), findsOneWidget);
    expect(
      find.text('Couldn’t save this change. Please try again.'),
      findsOneWidget,
    );
    // Once the stored value arrives, later changes from outside are shown.
    await t.tap(button);
    result.complete();
    update(() => done = true);
    await t.pumpAndSettle();
    expect(find.text('true'), findsOneWidget);
    update(() => done = false);
    await t.pumpAndSettle();
    expect(find.text('false'), findsOneWidget);
  });
}
