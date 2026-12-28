import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';
import '../features/appearance/appearance.dart';
import '../shared/brand.dart';
import '../shared/content.dart';
import '../shared/controls.dart';
import '../shared/layout.dart';

class Gallery extends ConsumerStatefulWidget {
  const Gallery({super.key});
  @override
  ConsumerState<Gallery> createState() => _Gallery();
}

class _Gallery extends ConsumerState<Gallery> {
  final days = {1, 3};
  final selections = {ChoiceKind.check};
  NoteColor note = NoteColor.blue;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = context.palette;
    final appearance = ref.watch(appearanceProvider);
    void demo() => notifyUser(context, 'Preview only');
    Widget group(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(top: Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [Section(title), ...children],
      ),
    );
    return DayPage(
      'Component gallery',
      [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Space.sm,
          children: [
            const DayoraWordmark(width: 160),
            Text(Window.of(context).name, style: t.labelLarge),
          ],
        ),
        Text('Make every day count.', style: t.bodyLarge),
        group('Appearance', [
          AdaptiveGrid([
            for (final a in Appearance.values)
              Choice(
                a.palette?.label ?? 'Follow system',
                appearance == a,
                () => ref.read(appearanceProvider.notifier).select(a),
                kind: ChoiceKind.radio,
                swatch: a.palette?.action,
              ),
          ]),
        ]),
        group('Previews', [
          AdaptiveGrid([
            NotePreview(
              'Study plan',
              body: 'Read the next chapter and review key ideas.',
              color: note,
            ),
            const NotePreview(
              'Packing list',
              items: [('Notebook', true), ('Water bottle', false)],
              color: NoteColor.green,
            ),
            const ReminderPreview(
              'Evening walk',
              'Today · 6:30 PM',
              Status.high,
            ),
          ]),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final n in NoteColor.values)
                Choice(
                  n.name,
                  note == n,
                  () => setState(() => note = n),
                  swatch: p.note(n),
                ),
            ],
          ),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [for (final s in Status.values) StatusBadge(s)],
          ),
        ]),
        group('Actions', [
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              for (final k in ActionKind.values)
                ActionButton(k.name, demo, kind: k),
              const ActionButton('Disabled', null),
              // A sample that never ends must not keep the page drawing.
              const TickerMode(
                enabled: false,
                child: ActionButton('Loading', null, loading: true),
              ),
              SymbolButton(Symbols.add, 'Add example', demo),
            ],
          ),
          ActionButton(
            'Open dialog',
            () => confirm(context, 'Confirm preview?'),
          ),
          ActionButton(
            'Quick create',
            () => quickCreate(context),
            kind: ActionKind.outlined,
          ),
        ]),
        group('Fields', [
          const DayField('Title', helper: 'Enter a short title'),
          const DayField('Password', kind: FieldKind.password),
          const DayField('Search', kind: FieldKind.search),
          const DayField('Details', kind: FieldKind.multiline),
          const DayField('Required', error: 'Enter a value'),
          const DayField('Disabled', enabled: false),
        ]),
        group('Selection', [
          for (final k in ChoiceKind.values)
            Choice(
              k.name,
              selections.contains(k),
              () => setState(() {
                if (!selections.add(k) && k != ChoiceKind.radio) {
                  selections.remove(k);
                }
              }),
              kind: k,
            ),
          Weekdays(
            days,
            (i) => setState(() {
              if (!days.add(i)) days.remove(i);
            }),
          ),
          SettingRow('Preview setting', 'Tap for feedback', demo),
        ]),
        group('Feedback', [
          const FeedbackPanel('No notes yet'),
          FeedbackPanel(
            'Couldn’t load this preview. Please try again.',
            retry: demo,
          ),
        ]),
        group('Typography', [
          for (final (label, style) in [
            ('Large headline', t.headlineLarge),
            ('Page headline', t.headlineMedium),
            ('Section', t.headlineSmall),
            ('Large title', t.titleLarge),
            ('Medium title', t.titleMedium),
            ('Small title', t.titleSmall),
            ('Primary body', t.bodyLarge),
            ('Secondary body', t.bodyMedium),
            ('Small body', t.bodySmall),
            ('Button label', t.labelLarge),
            ('Medium label', t.labelMedium),
            ('Small label', t.labelSmall),
          ])
            Text(label, style: style),
        ]),
      ],
      onBack: () {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/settings');
        }
      },
    );
  }
}
