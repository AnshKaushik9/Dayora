import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/refresh.dart';
import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/brand.dart';
import '../../shared/content.dart';
import '../../shared/day_clock.dart';
import '../../shared/live.dart';
import '../../shared/motion.dart';
import '../../shared/page_scroll.dart';
import '../../shared/surface.dart';
import '../account/profile.dart';
import '../notes/account_store.dart';
import '../notes/notes_pages.dart';
import '../reminders/schedules.dart';
import '../reminders/today.dart';

class AccountHome extends StatelessWidget {
  const AccountHome({super.key});
  @override
  Widget build(BuildContext context) => ScopedPage(
    'Home',
    (store) => LiveQuery(
      source: store,
      load: () => Future.wait([
        for (final k in [
          'note',
          'occurrence',
          'schedule',
          'label',
          'membership',
          'item',
        ])
          store.list(k),
      ]),
      builder: (c, s) {
        if (s.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(Space.page),
              child: FeedbackPanel(
                'Couldn’t load your workspace. Please try again.',
                retry: store.changed,
              ),
            ),
          );
        }
        if (!s.hasData) return const QuietProgress();
        return Dashboard(store, s.data!, watchTime(c));
      },
    ),
  );
}

/// Only the greeting is built again when the name changes.
class _Greeting extends ConsumerWidget {
  const _Greeting(this.now);
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(profileProvider).name;
    return Text(
      name.isEmpty ? greeting(now) : '${greeting(now)}, $name',
      style: Theme.of(context).textTheme.pageTitle,
    );
  }
}

class Dashboard extends StatelessWidget {
  const Dashboard(this.store, this.data, this.now, {super.key});
  final AccountStore store;
  final List<List<Document>> data;
  final DateTime now;
  @override
  Widget build(BuildContext context) {
    final p = context.palette,
        t = Theme.of(context).textTheme,
        l = MaterialLocalizations.of(context);
    final notes = data[0].where(
      (n) => n['archived_at'] == null && n['trashed_at'] == null,
    );
    final pinned = notes.where((n) => n['pinned'] == true);
    final engine = Schedules.instances[store];
    final finished = {
      for (final e in data[1])
        if (e['state'] == 'completed') e['id'],
    };
    final events = <Document>[
      for (final r in data[2])
        if (r['deleted'] != true &&
            r['enabled'] == true &&
            engine?.nextAlert(r, now, finished) != null)
          r,
    ];
    DateTime time(Document r) => engine!.nextAlert(r, now, finished)!;
    events.sort((a, b) => time(a).compareTo(time(b)));
    final today = dayEntries(
      now: now,
      schedules: data[2],
      history: data[1],
      engine: engine,
    );
    final completed = today.where((e) => e.done).length;
    final pending = today.length - completed;
    final upcoming = events.where(
      (r) =>
          !DateUtils.isSameDay(now, time(r)) &&
          time(r).isAfter(now) &&
          time(r).isBefore(DateTime(now.year, now.month, now.day + 8)),
    );
    final large =
        MediaQuery.textScalerOf(context).scale(14) > 17 ||
        MediaQuery.sizeOf(context).width < 360;
    Widget trio(List<Widget> items, double gap) => large
        ? Column(
            spacing: gap,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items,
          )
        : Row(
            spacing: gap,
            children: [for (final w in items) Expanded(child: w)],
          );
    final fraction = today.isEmpty ? 0.0 : completed / today.length;
    final accent = p.action, contrast = p.onAction;
    // Dark ink on the bright accents needs more strength than white on blue.
    final soft = contrast.withValues(alpha: .82);
    final figure = t.headlineSmall!
        .sized(22, 28, FontWeight.w700)
        .copyWith(color: contrast);
    Widget metric(int n, String label, IconData icon, VoidCallback open) =>
        PressScale(
          child: Semantics(
            button: true,
            container: true,
            child: Material(
              color: contrast.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: open,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('$n', style: figure)),
                          Icon(icon, size: 16, color: soft),
                        ],
                      ),
                      Text(label, style: t.rowDetail.copyWith(color: soft)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
    Widget action(
      String label,
      IconData icon,
      VoidCallback run, {
      bool main = false,
    }) => Semantics(
      button: true,
      child: SurfaceCard(
        radius: 20,
        fill: main ? accent : p.surface,
        edge: main ? accent : p.hairline,
        shadow: main ? softShadow(10, 22, .28, accent) : softShadow(6, 18, .06),
        padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
        onTap: run,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            IconTile(
              icon,
              size: 36,
              radius: 18,
              fill: main ? contrast.withValues(alpha: 0) : p.selected,
              ink: main ? contrast : p.focus,
            ),
            Text(
              label,
              style: t.rowTitle.copyWith(color: main ? contrast : p.ink),
            ),
          ],
        ),
      ),
    );
    Widget heading(String label, String route) => Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Caption(label),
          ),
        ),
        Transform.translate(
          offset: const Offset(8, 0),
          child: TextButton(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: () => context.go(route),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Text('View all', style: t.link.copyWith(color: p.link)),
                Icon(Icons.chevron_right, size: 18, color: p.link),
              ],
            ),
          ),
        ),
      ],
    );
    Widget row({
      required Widget lead,
      required String title,
      required Widget detail,
      required VoidCallback open,
    }) => InkWell(
      onTap: open,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 72),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              lead,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: [
                    Text(title, style: t.rowTitle),
                    detail,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final quiet = t.rowDetail.copyWith(color: p.body);
    Widget upcomingRow(Document r, bool first) {
      final at = time(r);
      final ink = first ? p.focus : p.body;
      return row(
        lead: Container(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          alignment: Alignment.center,
          width: MediaQuery.textScalerOf(context).scale(48),
          decoration: BoxDecoration(
            color: first ? p.selected : p.containerSurface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l.formatMediumDate(at).split(',').first.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.labelSmall!.copyWith(color: ink, letterSpacing: 0),
              ),
              Text('${at.day}', style: t.titleLarge!.copyWith(color: ink)),
            ],
          ),
        ),
        title: r['title'] as String,
        detail: Text(
          "${TimeOfDay.fromDateTime(at).format(context)} · ${r['type'] == 'alarm' ? 'Alarm' : 'Reminder'}",
          style: quiet,
        ),
        open: () => context.go("/reminders/edit/${r['id']}"),
      );
    }

    Widget list(List<Widget> rows, String empty) => SurfaceCard(
      radius: 24,
      edge: p.hairline,
      shadow: softShadow(8, 24, .06),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(empty, style: quiet),
            ),
          for (final (i, w) in rows.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: p.hairline),
            w,
          ],
        ],
      ),
    );

    Widget card(Document n) {
      final id = n['note_id'];
      final labels = data[3].where(
        (q) => data[4].any(
          (m) =>
              m['note_id'] == id &&
              m['linked'] == true &&
              m['label_id'] == q['label_id'],
        ),
      );
      // An item without text only matters where the list is edited.
      final items = data[5]
          .where(
            (i) =>
                i['note_id'] == id && hasContent(i['content'] as String? ?? ''),
          )
          .toList();
      final ticked = items.where((i) => i['completed'] == true).length;
      final checklist = n['kind'] == 'checklist';
      final body = (n['body'] as String?)?.trim() ?? '';
      final updated = DateTime.tryParse(n['updated_at'] as String? ?? '')
          ?.toLocal();
      final color =
          NoteColor.values.where((c) => c.name == n['color_id']).firstOrNull ??
          NoteColor.plain;
      final plain = color == NoteColor.plain;
      final tone = p.noteStyle(color);
      final soft = plain ? p.muted : tone.soft;
      final small = quiet.copyWith(color: soft);
      return SurfaceCard(
        radius: 24,
        fill: tone.fill,
        edge: plain ? p.hairline : tone.edge,
        shadow: plain ? softShadow(8, 24, .06) : null,
        padding: const EdgeInsets.all(20),
        onTap: () => context.go('/notes/edit/$id'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Pill(
                    checklist
                        ? 'Checklist'
                        : labels.firstOrNull?['name'] as String? ?? 'Note',
                    fill: plain ? null : tone.tint,
                    ink: plain ? null : tone.ink,
                  ),
                ),
                Icon(Icons.push_pin, size: 18, color: tone.accent),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              (n['title'] as String?)?.isNotEmpty == true
                  ? n['title'] as String
                  : 'Untitled note',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.rowTitle.copyWith(color: tone.ink),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(54),
              child: Text(
                body.isEmpty && checklist
                    ? items.map((i) => i['content'] ?? '').join(', ')
                    : body,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: t.copy.copyWith(color: soft),
              ),
            ),
            const SizedBox(height: 16),
            Divider(height: 1, thickness: 1, color: tone.edge),
            const SizedBox(height: 12),
            Row(
              spacing: 12,
              children: [
                if (items.isNotEmpty) ...[
                  Expanded(
                    child: LinearProgressIndicator(
                      value: ticked / items.length,
                      minHeight: 6,
                      color: tone.accent,
                      backgroundColor: plain ? p.track : tone.edge,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  Text('$ticked of ${items.length} done', style: small),
                ] else ...[
                  Expanded(
                    child: Text(
                      updated == null
                          ? 'Note'
                          : DateUtils.isSameDay(updated, now)
                          ? 'Edited today'
                          : 'Edited ${l.formatMediumDate(updated)}',
                      style: small,
                    ),
                  ),
                  Icon(Icons.arrow_forward, size: 18, color: tone.accent),
                ],
              ],
            ),
          ],
        ),
      );
    }

    final date = Localizations.localeOf(context).languageCode == 'en'
        ? "${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][now.weekday - 1]}, ${now.day} ${const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][now.month - 1]}"
        : l.formatFullDate(now);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ScreenColumn(
          [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const DayoraWordmark(width: 110),
                HeaderButton(
                  Icons.person_outline,
                  'Profile',
                  () => context.go('/settings/profile'),
                  size: 40,
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(date, style: t.section.copyWith(color: p.body)),
            const SizedBox(height: 4),
            _Greeting(now),
            const SizedBox(height: 4),
            Text('Make every day count', style: t.copy.copyWith(color: p.body)),
            const SizedBox(height: 32),
            Reveal(
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: softShadow(14, 32, .3, const Color(0xff151a24)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(
                                "Today's progress",
                                style: t.link.copyWith(color: soft),
                              ),
                              Text(
                                '$completed of ${today.length} done',
                                style: t.pageTitle.copyWith(color: contrast),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '${(fraction * 100).round()}%',
                          style: t.rowTitle.copyWith(color: contrast),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: fraction),
                      duration: Motion.of(context, Motion.modal),
                      curve: enterCurve,
                      builder: (_, value, _) => LinearProgressIndicator(
                        value: value,
                        color: contrast,
                        backgroundColor: contrast.withValues(alpha: .18),
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    const SizedBox(height: 16),
                    trio([
                      metric(
                        pending,
                        'Pending',
                        Icons.schedule,
                        () => context.go('/home/activity?show=pending'),
                      ),
                      metric(
                        completed,
                        'Completed',
                        Icons.check_circle,
                        () => context.go('/home/activity?show=completed'),
                      ),
                      metric(
                        notes.length,
                        'Notes',
                        Icons.description_outlined,
                        () => context.go('/notes?label='),
                      ),
                    ], 10),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 32),
            Reveal(
              order: 1,
              child: trio([
                action(
                  'Set Alarm',
                  Icons.alarm_add,
                  () => context.go('/reminders/alarm/new'),
                  main: true,
                ),
                action(
                  'Reminder',
                  Icons.notifications_active_outlined,
                  () => context.go('/reminders/new'),
                ),
                action(
                  'Note',
                  Icons.edit_note,
                  () => startNote(context, 'text'),
                ),
              ], 12),
            ),
            const SizedBox(height: 30),
            heading("Today's Reminders", '/reminders?show=reminders'),
            const SizedBox(height: 6),
            Reveal(
              order: 2,
              child: list([
                for (final entry in today)
                  ReminderRow(
                    store,
                    entry,
                    key: ValueKey(entry.id ?? entry.reminder),
                    open: () => context.go('/reminders/edit/${entry.reminder}'),
                  ),
              ], 'No reminders today'),
            ),
            const SizedBox(height: 40),
            Row(
              children: [
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: Caption('Upcoming'),
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .36,
                  ),
                  child: Text(
                    'Next 7 days',
                    textAlign: TextAlign.end,
                    style: quiet,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Reveal(
              order: 3,
              child: list([
                for (final (i, r) in upcoming.take(5).indexed)
                  upcomingRow(r, i == 0),
              ], 'No upcoming alerts on this device'),
            ),
            const SizedBox(height: 30),
            heading('Pinned Notes', '/notes'),
            const SizedBox(height: 6),
            if (pinned.isEmpty)
              Text('No pinned notes', style: quiet)
            else
              LayoutBuilder(
                builder: (context, box) {
                  final width = (box.maxWidth * .81).clamp(220.0, 286.0);
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    child: Row(
                      spacing: 12,
                      children: [
                        for (final (i, n) in pinned.take(6).indexed)
                          SizedBox(
                            width: width,
                            child: Reveal(
                              key: ValueKey(n['note_id']),
                              order: 4 + i,
                              child: card(n),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
          ],
          top: 14,
          bottom: 30,
          onRefresh: () => refreshWorkspace(context),
        ),
      ),
    );
  }
}
