import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../app/refresh.dart';
import '../../core/failures.dart';
import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/controls.dart';
import '../../shared/day_clock.dart';
import '../../shared/duration_sheet.dart';
import '../../shared/layout.dart';
import '../../shared/live.dart';
import '../../shared/motion.dart';
import '../../shared/page_scroll.dart';
import '../../shared/sub_page.dart';
import '../../shared/surface.dart';
import '../../shared/tab_pages.dart';
import '../notes/account_store.dart';
import '../notes/notes_pages.dart';
import 'clock_picker.dart';
import 'schedules.dart';
import 'today.dart';

String stamp(BuildContext context, int time) {
  final date = DateTime.fromMillisecondsSinceEpoch(time);
  return '${MaterialLocalizations.of(context).formatMediumDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}';
}

class ScheduleHub extends StatefulWidget {
  const ScheduleHub(this.store, {super.key});
  final AccountStore store;
  @override
  State<ScheduleHub> createState() => _HubState();
}

String repeatLabel(Document r) {
  const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  if (r['repeat'] == 'CUSTOM' && _everyDay(r['days'] as List? ?? [])) {
    return 'Every Day';
  }
  return switch (r['repeat']) {
    'DAILY' => 'Every Day',
    'WEEKLY' => 'Weekly',
    'MONTHLY' => 'Monthly',
    'CUSTOM' => [
      for (final i in (r['days'] as List? ?? []))
        if (i is int && i > 0 && i <= 7) names[i - 1],
    ].join(', '),
    _ => 'Once',
  };
}

class _HubState extends State<ScheduleHub> {
  /// Volume at which the warning was dismissed. Another one shows it again.
  int? dismissedAt;
  bool failed = false;
  bool adjusting = false;
  AccountStore get store => widget.store;

  Future<void> increase(Schedules engine) async {
    if (adjusting) return;
    setState(() => adjusting = true);
    try {
      final data = await nativeSchedule('increase');
      if (!mounted || !store.active) return;
      final max = data['maximum'] as int, level = data['volume'] as int;
      if (max <= 0 || data['fixed'] == true || level < (max * .8).round()) {
        setState(() => failed = true);
        return;
      }
      engine.info = {...engine.info, ...data};
      setState(() => failed = false);
      showNotice(
        ScaffoldMessenger.of(context),
        'Alarm volume increased to ${(100 * level / max).round()}%',
      );
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => adjusting = false);
    }
  }

  @override
  Widget build(BuildContext context) => LiveQuery(
    source: store,
    load: () => Future.wait([store.list('schedule'), store.list('occurrence')]),
    builder: (c, s) {
      final tabs = TabPages.of(c);
      final lists = [
        for (final alarms in const [true, false]) _list(c, s, alarms),
      ];
      final large = crowded(c);
      final pages = PageStrip(
        position: tabs.position,
        spans: const [(0, 2), (3, 4)],
        builder: (i, _) => lists[i].page,
      );
      return ValueListenableBuilder(
        valueListenable: tabs.current,
        child: pages,
        builder: (c, page, pages) {
          final alarms = page.index <= MainPage.alarms.index;
          return Scaffold(
            floatingActionButton: lists[alarms ? 0 : 1].empty
                ? null
                : AddButton(
                    tooltip: alarms ? 'Set an Alarm' : 'Create a Reminder',
                    inset: MediaQuery.paddingOf(c).bottom,
                    onPressed: () => _create(alarms),
                  ),
            body: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 728),
                      child: Row(
                        children: [
                          Expanded(
                            child: SegmentedTabs(
                              const ['Alarms', 'Reminders'],
                              alarms ? 0 : 1,
                              (i) => tabs.open(
                                i == 0 ? MainPage.alarms : MainPage.reminders,
                              ),
                              keys: const [
                                ValueKey('alarm-tab'),
                                ValueKey('reminder-tab'),
                              ],
                            ),
                          ),
                          if (!large) _ActivitySlot(tabs.position),
                        ],
                      ),
                    ),
                  ),
                  Expanded(child: pages!),
                ],
              ),
            ),
          );
        },
      );
    },
  );

  void _create(bool alarms) =>
      context.go(alarms ? '/reminders/alarm/new' : '/reminders/new');

  /// One of the two pages below the tabs.
  ({bool empty, Widget page}) _list(
    BuildContext c,
    AsyncSnapshot<List<List<Document>>> s,
    bool alarms,
  ) {
    final engine = Schedules.instances[store],
        p = c.palette,
        t = Theme.of(c).textTheme;
    final rows = (s.data?.first ?? <Document>[])
        .where(
          (r) =>
              r['deleted'] != true &&
              r['type'] == (alarms ? 'alarm' : 'reminder'),
        )
        .toList();
    final info = engine?.info ?? {};
    final volume = info['volume'] as int? ?? 0,
        maximum = info['maximum'] as int? ?? 0;
    final low = maximum > 0 && volume < maximum * .3;
    void create() => _create(alarms);
    // Large text leaves no room for this beside the tabs.
    final activity = !alarms && crowded(c);
    final now = watchTime(c);
    rows.removeWhere(
      (row) => isCleared(
        now: now,
        row: row,
        history: s.data?.last ?? [],
        engine: engine,
      ),
    );
    final current = {
      if (!alarms)
        for (final row in rows)
          row['id']: ?currentEntry(
            now: now,
            row: row,
            history: s.data?.last ?? [],
            engine: engine,
          ),
    };
    DateTime? due(Document r) {
      if (current[r['id']] case final entry?) return entry.due;
      final at = engine?.states[r['id']]?['at'];
      return at is int
          ? DateTime.fromMillisecondsSinceEpoch(at)
          : DateTime.tryParse(r['anchor'] as String? ?? '');
    }

    rows.sort(
      (a, b) => (due(a)?.millisecondsSinceEpoch ?? 0).compareTo(
        due(b)?.millisecondsSinceEpoch ?? 0,
      ),
    );
    String section(Document r) {
      if (alarms) return 'Upcoming';
      if (r['enabled'] != true) return 'Off';
      final d = due(r);
      if (d == null) return 'Upcoming';
      if (DateUtils.isSameDay(now, d)) return 'Today';
      if (d.isBefore(now)) {
        return current[r['id']]?.done == true ? 'Completed' : 'Overdue';
      }
      return DateUtils.isSameDay(DateTime(now.year, now.month, now.day + 1), d)
          ? 'Tomorrow'
          : 'Upcoming';
    }

    final missing =
        info['exact'] == false || info[alarms ? 'alarm' : 'standard'] == false;
    return (
      empty: rows.isEmpty,
      page: ScreenColumn(
        [
          if (activity) ...[
            const Align(
              alignment: Alignment.centerRight,
              child: _ActivityButton(),
            ),
            const SizedBox(height: 12),
          ],
          if (s.hasError)
            Text(
              'Couldn’t load your ${alarms ? 'alarms' : 'reminders'}. Pull down to try again.',
            ),
          if (alarms && low && volume != dismissedAt && engine != null)
            Reveal(
              key: const ValueKey('volume-warning'),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: _VolumeCard(
                  muted: volume == 0,
                  failed: failed,
                  busy: adjusting,
                  dismiss: () => setState(() => dismissedAt = volume),
                  increase: () => increase(engine),
                ),
              ),
            ),
          if (engine?.warning != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                engine!.warning!,
                style: t.bodyMedium!.copyWith(color: p.body),
              ),
            ),
          if (engine != null && alarms && !engine.primary)
            _AccessRow(
              'Review primary alarm device',
              Icons.phone_android_outlined,
              () => context.go('/settings/devices'),
            ),
          if (missing || alarms && info['full'] == false)
            _AccessRow(
              info[alarms ? 'alarm' : 'standard'] == false
                  ? 'Notifications are turned off. Enable them in Settings to receive ${alarms ? 'alarms' : 'reminders'}.'
                  : info['exact'] == false
                  ? 'Allow exact alarms so alerts arrive on time.'
                  : 'Allow full-screen alarms to see them on the lock screen.',
              Icons.notifications_active_outlined,
              () => context.go('/settings/permissions'),
            ),
          if (s.hasData && rows.isEmpty)
            Padding(
              padding: EdgeInsets.only(
                top: (MediaQuery.sizeOf(c).height * .22).clamp(24, 190),
              ),
              child: Reveal(
                key: ValueKey(alarms),
                child: Column(
                  children: [
                    IconTile(
                      alarms ? Icons.alarm : Icons.notifications_none,
                      size: 56,
                      radius: 28,
                      iconSize: 28,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      alarms ? 'No alarms yet' : 'No reminders yet',
                      style: t.rowTitle,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      alarms
                          ? 'Set an alarm to start your day on time.'
                          : 'Create a reminder for something upcoming.',
                      style: t.copy.copyWith(color: p.body),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    ActionButton(
                      alarms ? 'Set an Alarm' : 'Create a Reminder',
                      create,
                      icon: Icons.add,
                    ),
                  ],
                ),
              ),
            ),
          for (final label in const [
            'Overdue',
            'Today',
            'Tomorrow',
            'Upcoming',
            'Off',
            'Completed',
          ])
            if (rows.any((r) => section(r) == label)) ...[
              if (!alarms)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 0, 8),
                  child: Caption(
                    label,
                    color: label == 'Overdue' ? p.error : null,
                  ),
                ),
              for (final r in rows.where((r) => section(r) == label))
                Padding(
                  key: ValueKey(r['id']),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Reveal(
                    order: rows.indexOf(r),
                    child: ScheduleTile(store, r, entry: current[r['id']]),
                  ),
                ),
            ],
        ],
        top: activity ? 0 : 12,
        bottom: 80,
        onRefresh: () => refreshWorkspace(c),
      ),
    );
  }
}

class _ActivityButton extends StatelessWidget {
  const _ActivityButton();

  @override
  Widget build(BuildContext context) => HeaderButton(
    Icons.history,
    'Reminder activity',
    () => context.go('/reminders/activity'),
  );
}

/// The activity button beside the tabs. It makes room for itself on the way
/// from Alarms to Reminders.
class _ActivitySlot extends StatelessWidget {
  const _ActivitySlot(this.position);
  final Animation<double> position;
  static const _width = Space.target + 8;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: position,
    child: const Padding(
      padding: EdgeInsets.only(left: 8),
      child: _ActivityButton(),
    ),
    builder: (_, child) {
      final shown = (position.value - MainPage.alarms.index).clamp(0.0, 1.0);
      if (shown == 0) return const SizedBox.shrink();
      return SizedBox(
        width: _width * shown,
        height: Space.target,
        child: OverflowBox(
          alignment: AlignmentDirectional.centerStart,
          minWidth: _width,
          maxWidth: _width,
          child: Opacity(opacity: shown, child: child),
        ),
      );
    },
  );
}

class _AccessRow extends StatelessWidget {
  const _AccessRow(this.label, this.icon, this.open);
  final String label;
  final IconData icon;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: SurfaceCard(
      fill: context.palette.selected,
      edge: context.palette.action.withValues(alpha: .15),
      child: RowTile(
        title: label,
        icon: icon,
        iconColor: context.palette.action,
        onTap: open,
      ),
    ),
  );
}

class _VolumeCard extends StatelessWidget {
  const _VolumeCard({
    required this.muted,
    required this.failed,
    required this.busy,
    required this.dismiss,
    required this.increase,
  });
  final bool muted, failed, busy;
  final VoidCallback dismiss, increase;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final tone = failed
        ? Tone.neutral
        : muted
        ? Tone.restricted
        : Tone.warning;
    final (fill, ink) = p.tone(tone);
    return SurfaceCard(
      fill: failed ? p.surface : Color.lerp(fill, p.surface, .55),
      edge: failed
          ? p.divider
          : (p.darkMode
                    ? ink
                    : muted
                    ? const Color(0xfff97316)
                    : const Color(0xfff59e0b))
                .withValues(alpha: .45),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              IconTile(
                failed
                    ? Icons.tune
                    : muted
                    ? Icons.volume_off_outlined
                    : Icons.volume_down_outlined,
                tone: tone,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      failed
                          ? 'Couldn’t adjust alarm volume'
                          : muted
                          ? 'Alarm volume is muted'
                          : 'Alarm volume is low',
                      style: t.titleMedium,
                    ),
                    Text(
                      failed
                          ? 'Change alarm volume in device sound settings.'
                          : 'You might not hear your alarm.',
                      style: t.bodyMedium!.copyWith(color: p.body),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              QuietButton('Dismiss', dismiss),
              if (failed)
                ActionButton(
                  'Open sound settings',
                  () async {
                    if (!await openSoundSettings() && context.mounted) {
                      showNotice(
                        ScaffoldMessenger.of(context),
                        'Couldn’t open the sound settings. Open Android settings and choose Sound.',
                      );
                    }
                  },
                  kind: ActionKind.tonal,
                  endIcon: Icons.open_in_new,
                ),
              ActionButton(
                failed ? 'Retry' : 'Increase volume',
                busy ? null : increase,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class ReminderActivity extends StatefulWidget {
  const ReminderActivity(
    this.store, {
    this.base = '/reminders',
    this.show,
    super.key,
  });
  final AccountStore store;

  /// Place it was opened from.
  final String base;

  /// Requested tab: pending, completed or missed.
  final String? show;
  @override
  State<ReminderActivity> createState() => _ActivityState();
}

class _ActivityState extends State<ReminderActivity> {
  static const _tabs = ['pending', 'completed', 'missed'];
  late int _tab = _requested ?? 0;

  /// Entries changed here. They stay in the list until the tab changes, so a
  /// tap can be taken back.
  final _touched = <String?>{};

  int? get _requested {
    final index = _tabs.indexOf(widget.show ?? '');
    return index < 0 ? null : index;
  }

  void _select(int tab) => setState(() {
    _tab = tab;
    _touched.clear();
  });

  @override
  void didUpdateWidget(ReminderActivity old) {
    super.didUpdateWidget(old);
    if (widget.show != old.show && _requested != null) {
      _tab = _requested!;
      _touched.clear();
    }
  }

  @override
  Widget build(BuildContext context) => LiveQuery(
    source: widget.store,
    load: () => Future.wait([
      widget.store.list('occurrence'),
      widget.store.list('schedule'),
    ]),
    builder: (c, s) {
      final now = watchTime(c);
      final records = {
        for (final r in s.data?.last ?? <Document>[])
          if (r['type'] == 'reminder' && r['deleted'] != true) r['id']: r,
      };
      final events =
          (s.data?.first ?? <Document>[])
              .where((e) => records.containsKey(e['parent']))
              .toList()
            ..sort((a, b) => (b['at'] as int).compareTo(a['at'] as int));
      final engine = Schedules.instances[widget.store];
      final p = c.palette, t = Theme.of(c).textTheme;
      final today = dayEntries(
        now: now,
        schedules: [...records.values],
        history: events,
        engine: engine,
      );
      final listed = {for (final entry in today) entry.id};
      final overdue = missedEntries(
        now: now,
        schedules: [...records.values],
        history: events,
        engine: engine,
        keep: _touched,
      );
      final earlier = [
        for (final e in events)
          if (e['state'] == 'completed' && !listed.contains(e['id'])) e,
      ];
      final local = MaterialLocalizations.of(c);
      String when(Object? time) {
        final at = DateTime.fromMillisecondsSinceEpoch(time! as int);
        final day = DateUtils.isSameDay(at, now)
            ? 'Today'
            : DateUtils.isSameDay(
                at,
                DateTime(now.year, now.month, now.day - 1),
              )
            ? 'Yesterday'
            : local.formatShortMonthDay(at);
        return '$day, ${TimeOfDay.fromDateTime(at).format(c)}';
      }

      void open(Object? id) =>
          c.go('${widget.base}/activity/edit/$id?show=${_tabs[_tab]}');
      Widget name(Document e) => StruckText(
        records[e['parent']]!['title'] as String,
        e['state'] == 'completed',
        style: t.titleMedium!,
      );
      Widget nothing(String text) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(text, style: t.bodyMedium!.copyWith(color: p.muted)),
      );
      Widget caption(String text, {Color? color}) => Padding(
        padding: const EdgeInsets.only(left: 4, top: 4),
        child: Caption(text, color: color),
      );
      List<Widget> day(bool done, String empty) {
        final rows = [
          for (final entry in today)
            if (entry.done == done || _touched.contains(entry.id)) entry,
        ];
        return [
          caption('Today · ${today.where((e) => e.done == done).length}'),
          if (s.hasData && rows.isEmpty) nothing(empty),
          if (rows.isNotEmpty)
            GroupCard([
              for (final entry in rows)
                ReminderRow(
                  widget.store,
                  entry,
                  key: ValueKey(entry.id ?? entry.reminder),
                  editable: true,
                  detail: entry.completed != null
                      ? 'Completed · ${when(entry.completed!.millisecondsSinceEpoch)}'
                      : entry.due.isBefore(now)
                      ? 'Overdue · ${when(entry.due.millisecondsSinceEpoch)}'
                      : null,
                  onToggle: () => _touched.add(entry.id),
                  open: () => open(entry.reminder),
                ),
            ]),
        ];
      }

      return DayPage(
        'Reminder activity',
        [
          SegmentedTabs(
            const ['Pending', 'Completed', 'Missed'],
            _tab,
            _select,
          ),
          if (_tab == 0) ...day(false, 'Nothing left for today'),
          if (_tab == 2) ...[
            caption(
              'Missed · ${overdue.where((e) => !e.done).length}',
              color: p.error,
            ),
            if (s.hasData && overdue.isEmpty) nothing('No missed reminders'),
            for (final e in overdue)
              Completion(
                key: ValueKey(e.id ?? e.reminder),
                done: e.done,
                save: completionOf(widget.store, e),
                builder: (_, done, toggle) => SurfaceCard(
                  edge: done ? p.divider : p.error.withValues(alpha: .3),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Icon(
                            done ? Icons.check_circle : Icons.error_outline,
                            size: 16,
                            color: done ? p.success : p.error,
                          ),
                          Expanded(
                            child: Text(
                              '${done ? 'Completed' : 'Overdue'} · ${when(e.due.millisecondsSinceEpoch)}',
                              style: t.labelMedium!.copyWith(
                                color: done ? p.muted : p.error,
                                letterSpacing: 0,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      StruckText(e.title, done, style: t.titleMedium!),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ActionButton(
                            done ? 'Undo' : 'Complete',
                            toggle == null
                                ? null
                                : () {
                                    _touched.add(e.id);
                                    toggle();
                                  },
                            kind: done ? ActionKind.tonal : ActionKind.primary,
                            icon: done ? Icons.undo : Icons.check,
                          ),
                          if (!done)
                            ActionButton(
                              'Reschedule',
                              () => open(e.reminder),
                              kind: ActionKind.tonal,
                              icon: Icons.schedule,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
          if (_tab == 1) ...[
            ...day(true, 'Nothing completed today'),
            if (earlier.isNotEmpty) ...[
              caption('Earlier · ${earlier.length}'),
              GroupCard([
                // The page of a finished reminder is only reached from here.
                for (final e in earlier)
                  InkWell(
                    onTap: () => open(e['parent']),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        spacing: 12,
                        children: [
                          Icon(Icons.check_circle, size: 20, color: p.success),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                name(e),
                                Text(
                                  'Completed · ${when(e['at'])}',
                                  style: t.rowDetail.copyWith(color: p.body),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ]),
            ],
          ],
        ],
        form: true,
        onBack: () => c.pop(),
      );
    },
  );
}

Widget _clockText(
  BuildContext context,
  String text, {
  bool enabled = true,
  bool large = false,
}) {
  final p = context.palette;
  final size = MediaQuery.sizeOf(context).width < 360
      ? 40.0
      : large
      ? 56.0
      : 48.0;
  final style = Theme.of(context).textTheme.headlineLarge!
      .sized(size, size * .86, enabled ? FontWeight.w700 : FontWeight.w400)
      .copyWith(letterSpacing: -2, color: enabled ? p.ink : p.body);
  final local = MaterialLocalizations.of(context);
  final suffix = [
    local.anteMeridiemAbbreviation,
    local.postMeridiemAbbreviation,
  ].where((v) => v.isNotEmpty && text.endsWith(v)).firstOrNull;
  return Text.rich(
    TextSpan(
      text: suffix == null
          ? text
          : text.substring(0, text.length - suffix.length),
      style: style,
      children: [
        if (suffix != null)
          TextSpan(
            text: suffix,
            style: style
                .sized(large ? 17 : 13, null, FontWeight.w600)
                .copyWith(letterSpacing: 0, color: enabled ? p.action : p.body),
          ),
      ],
    ),
  );
}

/// Alarm and reminder cards share one size.
const _cardRadius = 20.0;
const _cardPadding = EdgeInsets.fromLTRB(20, 16, 16, 16);
const _cardSize = BoxConstraints(minHeight: 88);

class ScheduleTile extends StatelessWidget {
  const ScheduleTile(this.store, this.row, {this.entry, super.key});
  final AccountStore store;
  final Document row;

  /// The occurrence this reminder is at, finished or not.
  final DayEntry? entry;
  @override
  Widget build(BuildContext c) {
    final p = c.palette,
        t = Theme.of(c).textTheme,
        engine = Schedules.instances[store],
        state = engine?.states[row['id']];
    final alarm = row['type'] == 'alarm', enabled = row['enabled'] == true;
    final at = state?['at'];
    final date = entry != null
        ? entry!.due
        : at is int
        ? DateTime.fromMillisecondsSinceEpoch(at)
        : DateTime.tryParse(row['anchor'] as String? ?? '');
    final time = date == null ? '—' : TimeOfDay.fromDateTime(date).format(c);
    void open() => c.go('/reminders/edit/${row['id']}');
    final delivery = entry == null
        ? state
        : engine?.deliveries
                  .where((s) => s['occurrence'] == entry!.id)
                  .firstOrNull ??
              (state?['occurrence'] == entry!.id ? state : null);
    final status = delivery?['status'] as String?;
    final trouble = status != null
        ? statusLabel(status)
        : alarm
        ? 'Not scheduled on this device'
        : null;
    if (alarm) {
      final name = (row['title'] as String).trim();
      return SurfaceCard(
        radius: _cardRadius,
        fill: enabled ? Color.lerp(p.surface, p.selected, .6) : p.surface,
        edge: enabled ? p.action.withValues(alpha: .25) : p.divider,
        padding: _cardPadding,
        onTap: open,
        child: ConstrainedBox(
          constraints: _cardSize,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // "Alarm" is the name given when none was typed.
                    if (name != 'Alarm') ...[
                      Text(
                        name,
                        style: t.titleMedium!.copyWith(
                          color: enabled ? p.ink : p.body,
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                    _clockText(c, time, enabled: enabled),
                    const SizedBox(height: 14),
                    Text(
                      repeatLabel(row),
                      style: t.rowDetail.copyWith(
                        color: enabled ? p.focus : p.body,
                      ),
                    ),
                    if ((row['message'] as String? ?? '').isNotEmpty)
                      Text(
                        row['message'] as String,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodyMedium!.copyWith(color: p.body),
                      ),
                    if (row['muted'] == true)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'Muted',
                          style: t.rowDetail.copyWith(color: p.body),
                        ),
                      )
                    else if (enabled && trouble != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          trouble,
                          style: t.rowDetail.copyWith(color: p.warning),
                        ),
                      ),
                  ],
                ),
              ),
              Completion(
                done: enabled,
                save: (on) async {
                  final host = ScaffoldMessenger.of(c);
                  final moved = await Schedules.enable(
                    store,
                    row['id'] as String,
                    on,
                    displayTime(c),
                  );
                  if (moved != null && c.mounted) {
                    showNotice(
                      host,
                      'Alarm set · ${stamp(c, moved.millisecondsSinceEpoch)}',
                    );
                  }
                },
                builder: (_, on, toggle) => DaySwitch(
                  on,
                  (_) => toggle?.call(),
                  label: '${row['title']}, $time',
                ),
              ),
            ],
          ),
        ),
      );
    }
    final now = watchTime(c);
    final isToday = DateUtils.isSameDay(now, date);
    final repeats = row['repeat'] != 'ONCE';
    final day = date == null
        ? ''
        : isToday
        ? 'Today, '
        : DateUtils.isSameDay(DateTime(now.year, now.month, now.day + 1), date)
        ? 'Tomorrow, '
        : '${MaterialLocalizations.of(c).formatShortMonthDay(date)}, ';
    return Completion(
      // The occurrence of the next day starts unchecked.
      key: ValueKey(entry?.id),
      done: entry?.done ?? false,
      save: entry == null ? null : completionOf(store, entry!),
      builder: (c, done, toggle) {
        final meta = isToday && enabled && !done ? p.action : p.body;
        return SurfaceCard(
          radius: _cardRadius,
          padding: _cardPadding,
          onTap: open,
          child: ConstrainedBox(
            constraints: _cardSize,
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 8,
                              children: [
                                // Same colour and optical size as the title.
                                Icon(
                                  enabled && row['muted'] != true
                                      ? Icons.notifications_outlined
                                      : Icons.notifications_off_outlined,
                                  size: MediaQuery.textScalerOf(c)
                                      .scale(t.titleMedium!.fontSize! * 1.25),
                                  color: done || !enabled
                                      ? p.muted
                                      : t.titleMedium!.color,
                                ),
                                Flexible(
                                  child: StruckText(
                                    row['title'] as String,
                                    done,
                                    style: t.titleMedium!.copyWith(
                                      color: enabled ? null : p.body,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (row['priority'] == 'High')
                              const Pill('High priority', tone: Tone.error),
                          ],
                        ),
                        if ((row['message'] as String? ?? '').isNotEmpty)
                          Text(
                            row['message'] as String,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: t.bodyMedium!.copyWith(color: p.body),
                          ),
                        Row(
                          spacing: 5,
                          children: [
                            Icon(
                              repeats ? Icons.repeat : Icons.schedule,
                              size: 15,
                              color: meta,
                            ),
                            Flexible(
                              child: Text(
                                '${repeats ? '${repeatLabel(row)}, ' : day}$time',
                                style: t.rowDetail.copyWith(color: meta),
                              ),
                            ),
                          ],
                        ),
                        if (enabled && row['muted'] == true)
                          Text(
                            'Muted',
                            style: t.rowDetail.copyWith(color: p.body),
                          )
                        else if (enabled && !done && trouble != null)
                          Text(
                            trouble,
                            style: t.rowDetail.copyWith(color: p.warning),
                          ),
                      ],
                    ),
                  ),
                ),
                if (toggle != null && entry!.actsOn(now))
                  IconButton(
                    tooltip: done ? 'Undo completion' : 'Complete reminder',
                    onPressed: toggle,
                    icon: Pop(
                      trigger: done,
                      play: done,
                      child: CompletionRing(
                        done: done,
                        soft: true,
                        clear: true,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Longest name and note. A note of this length takes about three lines.
const nameLimit = 160, noteLimit = 200;

class EditSchedule extends StatefulWidget {
  const EditSchedule(this.store, this.id, {super.key});
  final AccountStore store;
  final String id;

  @override
  State<EditSchedule> createState() => _EditScheduleState();
}

class _EditScheduleState extends State<EditSchedule> {
  late Future<Document?> _row = _read();
  Future<Document?> _read() =>
      widget.store.read(NoteKey('schedule', widget.id));

  @override
  void didUpdateWidget(EditSchedule old) {
    super.didUpdateWidget(old);
    // A notification can open another reminder while this page is open.
    if (old.id != widget.id) _row = _read();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _row,
    builder: (context, snapshot) {
      final row = snapshot.data;
      if (snapshot.connectionState != ConnectionState.done) {
        return const SizedBox.shrink();
      }
      if (row == null || row['deleted'] == true) {
        return DayPage('Schedule', [
          Text(
            snapshot.hasError
                ? 'Couldn’t open this schedule. Go back and try again.'
                : 'This alarm or reminder was deleted.',
          ),
        ], onBack: () => context.pop());
      }
      return ScheduleForm(
        widget.store,
        row['type'] == 'alarm',
        existing: row,
        key: ValueKey(widget.id),
      );
    },
  );
}

class CreateSchedule extends StatefulWidget {
  const CreateSchedule(this.store, this.alarm, {super.key});
  final AccountStore store;
  final bool alarm;

  @override
  State<CreateSchedule> createState() => _CreateScheduleState();
}

class _CreateScheduleState extends State<CreateSchedule> {
  late final _defaults = readDeliveryPreferences(widget.store);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _defaults,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const SizedBox.shrink();
      }
      return ScheduleForm(
        widget.store,
        widget.alarm,
        defaults: snapshot.data ?? {},
      );
    },
  );
}

class ScheduleForm extends StatefulWidget {
  const ScheduleForm(
    this.store,
    this.alarm, {
    this.existing,
    this.defaults = const {},
    super.key,
  });
  final AccountStore store;
  final bool alarm;
  final Document? existing;
  final Document defaults;
  @override
  State<ScheduleForm> createState() => _ScheduleFormState();
}

class _ScheduleFormState extends State<ScheduleForm> {
  late bool quickOpen = widget.alarm && widget.existing == null;
  late final engine = Schedules.instances[widget.store];
  late final row = <String, Object?>{
    'id': const Uuid().v4(),
    'type': widget.alarm ? 'alarm' : 'reminder',
    'repeat': 'ONCE',
    'days': <int>[],
    'enabled': true,
    'muted': false,
    'priority': 'Normal',
    'tone': 'alarm',
    'vibrate': true,
    'snooze': 5,
    'stop': 0,
    for (final key in ['tone', 'vibrate', 'stop', 'snooze'])
      if (widget.alarm && widget.defaults.containsKey(key))
        key: widget.defaults[key],
    'zone': engine?.info['zone'] ?? 'UTC',
    ...?widget.existing,
  };
  late final title = TextEditingController(text: row['title'] as String?);
  late final message = TextEditingController(text: row['message'] as String?);
  late DateTime date =
      DateTime.tryParse(row['anchor'] as String? ?? '') ??
      displayTime(context).add(const Duration(minutes: 5));
  bool busy = false;
  bool saved = false;
  bool dismissed = false;
  String? feedback;
  int? target;
  int revision = 0;
  @override
  void initState() {
    super.initState();
    preview();
    if (widget.alarm && widget.existing == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) pickTime(quick: true);
      });
    }
  }

  Future<void> preview() async {
    final token = ++revision;
    row['anchor'] = date.toIso8601String().substring(0, 16);
    try {
      final result = await nativeSchedule('next', {'row': row});
      if (mounted && token == revision) {
        setState(() {
          target = result['at'] as int?;
        });
      }
    } catch (_) {
      if (mounted && token == revision) {
        setState(() {
          target = null;
        });
      }
    }
  }

  @override
  void dispose() {
    title.dispose();
    message.dispose();
    noteFocus.dispose();

    super.dispose();
  }

  Future<void> pickTime({bool quick = false}) async {
    final picked = await showDayDialog<(TimeOfDay, bool)>(
      context,
      (_) => AlarmClockPicker(TimeOfDay.fromDateTime(date), quick: quick),
    );
    if (!mounted) return;
    if (picked == null) {
      if (quick) context.pop();
      return;
    }
    setState(() {
      quickOpen = false;
      date = DateTime(
        date.year,
        date.month,
        date.day,
        picked.$1.hour,
        picked.$1.minute,
      );
      if (widget.existing == null && date.isBefore(displayTime(context))) {
        date = DateTime(
          date.year,
          date.month,
          date.day + 1,
          date.hour,
          date.minute,
        );
      }
    });
    if (quick && !picked.$2) {
      title.text = 'Alarm';
      await save();
    } else {
      await preview();
    }
  }

  Future<void> options(String kind) async {
    final alarm = widget.alarm;
    var when = date;
    final draft = {...row};
    var days = List<int>.from(row['days'] as List);
    if (kind == 'Alarm sound') {
      String choice = row['tone'] == 'notification' ? 'notification' : 'alarm';
      try {
        final picked = await Navigator.of(context).push<String>(
          SubPageRoute(
            builder: (c) => StatefulBuilder(
              builder: (c, update) {
                final p = c.palette;
                const tones = {
                  'alarm': 'Device default',
                  'notification': 'System notification',
                };
                return DayPage('Alarm sound', [
                  SurfaceCard(
                    fill: p.selected,
                    edge: p.action.withValues(alpha: .15),
                    child: RowTile(
                      leading: IconTile(
                        Icons.music_note_outlined,
                        fill: p.surface,
                      ),
                      title: tones[choice]!,
                      subtitle: 'Current sound',
                    ),
                  ),
                  const Caption('Device alarm tones'),
                  GroupCard([
                    for (final item in tones.entries)
                      RowTile(
                        title: item.value,
                        selected: item.key == choice,
                        icon: item.key == choice
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        iconColor: item.key == choice ? p.action : p.outline,
                        onTap: () => update(() => choice = item.key),
                        trailing: IconButton(
                          tooltip: 'Preview ${item.value}',
                          icon: Icon(
                            Icons.play_circle_outline,
                            color: p.action,
                          ),
                          onPressed: () async {
                            try {
                              await nativeSchedule('preview', {
                                'tone': item.key,
                              });
                            } catch (_) {
                              if (c.mounted) {
                                showNotice(
                                  ScaffoldMessenger.of(c),
                                  'Couldn’t play this sound. You can still choose it.',
                                );
                              }
                            }
                          },
                        ),
                      ),
                  ]),
                  ActionButton('Save', () => Navigator.pop(c, choice)),
                ], onBack: () => Navigator.pop(c));
              },
            ),
          ),
        );
        if (mounted && picked != null) setState(() => row['tone'] = picked);
      } finally {
        if (engine != null) {
          try {
            await nativeSchedule('previewStop');
          } on PlatformException {
            /* Android also bounds each preview. */
          }
        }
      }
      return;
    }
    final repeat = kind == 'Repeat';
    final applied = await showDaySheet<bool>(
      context,
      (sheet) => StatefulBuilder(
        builder: (c, update) {
          final p = c.palette, t = Theme.of(c).textTheme;
          bool preset(String key) => switch (key) {
            'WK' => draft['repeat'] == 'CUSTOM' && _sameDays(days, 1, 5),
            'WE' => draft['repeat'] == 'CUSTOM' && _sameDays(days, 6, 7),
            'CUSTOM' =>
              draft['repeat'] == 'CUSTOM' &&
                  !_everyDay(days) &&
                  !_sameDays(days, 1, 5) &&
                  !_sameDays(days, 6, 7),
            'DAILY' =>
              draft['repeat'] == 'DAILY' ||
                  draft['repeat'] == 'CUSTOM' && _everyDay(days),
            _ => draft['repeat'] == key,
          };
          void choosePreset(String key) => update(() {
            draft['repeat'] = key == 'WK' || key == 'WE' ? 'CUSTOM' : key;
            days = switch (key) {
              'WK' => [1, 2, 3, 4, 5],
              'WE' => [6, 7],
              'CUSTOM' => days,
              _ => <int>[],
            };
          });
          void moveTo(DateTime d) => update(
            () =>
                when = DateTime(d.year, d.month, d.day, when.hour, when.minute),
          );
          final now = displayTime(c);
          return SheetFrame(
            title: repeat && alarm ? 'Repeat & date' : kind,
            footer: [
              QuietButton('Cancel', () => Navigator.pop(c, false)),
              ActionButton(
                'Apply',
                repeat && draft['repeat'] == 'CUSTOM' && days.isEmpty
                    ? null
                    : () => Navigator.pop(c, true),
                pill: true,
              ),
            ],
            children: [
              if (kind == 'Priority')
                for (final level in ['Low', 'Normal', 'High'])
                  _PriorityRow(
                    level,
                    draft['priority'] == level,
                    () => update(() => draft['priority'] = level),
                  ),
              if (repeat) ...[
                if (draft['repeat'] != 'CUSTOM' || days.isNotEmpty)
                  _NextBox({
                    ...draft,
                    'days': [...days],
                    'anchor': when.toIso8601String().substring(0, 16),
                  }),
                Caption('Custom weekdays', color: p.ink),
                WeekdayRow(
                  (i) => draft['repeat'] == 'DAILY' || days.contains(i),
                  (i) => update(() {
                    // Every day is a full week, so a tap takes one day out.
                    if (draft['repeat'] == 'DAILY') {
                      days = [1, 2, 3, 4, 5, 6, 7];
                    }
                    draft['repeat'] = 'CUSTOM';
                    if (!days.remove(i)) days.add(i);
                  }),
                ),
                if (alarm)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final e in _presets.entries)
                        _PresetPill(
                          e.value,
                          preset(e.key),
                          () => choosePreset(e.key),
                        ),
                    ],
                  )
                else
                  GroupCard(
                    [
                      for (final e in _presets.entries)
                        RowTile(
                          title: e.value,
                          selected: preset(e.key),
                          titleColor: preset(e.key) ? p.focus : null,
                          onTap: () => choosePreset(e.key),
                          trailing: Icon(
                            preset(e.key)
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            color: preset(e.key) ? p.action : p.outline,
                            size: 20,
                          ),
                        ),
                    ],
                    radius: 12,
                    fill: p.inset,
                  ),
              ],
              if (kind == 'Date & time' || alarm && repeat) ...[
                if (!alarm)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final n in [0, 1])
                        _PresetPill(
                          n == 0 ? 'Today' : 'Tomorrow',
                          DateUtils.isSameDay(
                            when,
                            DateTime(now.year, now.month, now.day + n),
                          ),
                          () => moveTo(
                            DateTime(now.year, now.month, now.day + n),
                          ),
                        ),
                    ],
                  ),
                if (alarm) Caption('Specific date', color: p.ink),
                SurfaceCard(
                  radius: 12,
                  fill: p.inset,
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                  child: Theme(
                    data: Theme.of(c).copyWith(
                      visualDensity: VisualDensity.compact,
                      datePickerTheme: DatePickerThemeData(
                        backgroundColor: p.inset,
                        dayShape: const WidgetStatePropertyAll(StadiumBorder()),
                        dayStyle: t.labelMedium!.copyWith(letterSpacing: 0),
                        weekdayStyle: t.labelSmall!.copyWith(color: p.body),
                      ),
                    ),
                    child: CalendarDatePicker(
                      key: ValueKey(DateUtils.dateOnly(when)),
                      initialDate: when,
                      currentDate: now,
                      firstDate: DateTime(1900),
                      lastDate: DateTime(2200),
                      onDateChanged: moveTo,
                    ),
                  ),
                ),
                if (!alarm)
                  SurfaceCard(
                    radius: 12,
                    fill: p.selected,
                    edge: p.action.withValues(alpha: .3),
                    child: RowTile(
                      title: 'Time',
                      icon: Icons.schedule,
                      iconColor: p.action,
                      value: TimeOfDay.fromDateTime(when).format(c),
                      valueColor: p.focus,
                      onTap: () async {
                        final v = await showDayDialog<(TimeOfDay, bool)>(
                          c,
                          (_) => AlarmClockPicker(TimeOfDay.fromDateTime(when)),
                        );
                        if (v != null && c.mounted) {
                          update(
                            () => when = DateTime(
                              when.year,
                              when.month,
                              when.day,
                              v.$1.hour,
                              v.$1.minute,
                            ),
                          );
                        }
                      },
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );

    if (applied != true || !mounted) return;
    setState(() {
      date = when;
      row.addAll(draft);
      row['days'] = days;
    });
    await preview();
  }

  Future<void> permission(String permission) async {
    final accepted = await showDaySheet<bool>(context, (c) {
      final p = c.palette, t = Theme.of(c).textTheme;
      final name = title.text.trim();
      return SheetFrame(
        spacing: 16,
        children: [
          Align(
            child: IconTile(
              permission == 'exact' ? Icons.alarm : Icons.notifications_none,
              size: 56,
              radius: 16,
              iconSize: 28,
            ),
          ),
          Text(
            permission == 'exact'
                ? 'Allow precise alarms'
                : 'Allow reminder notifications',
            textAlign: TextAlign.center,
            style: t.headlineSmall,
          ),
          Text(
            'Dayora needs this access to deliver alerts at the selected time. Your draft stays on this screen.',
            textAlign: TextAlign.center,
            style: t.bodyLarge!.copyWith(color: p.body),
          ),
          SurfaceCard(
            radius: 12,
            fill: p.inset,
            child: RowTile(
              title: name.isEmpty
                  ? (widget.alarm ? 'Alarm' : 'Reminder')
                  : name,
              subtitle: 'Draft',
              value: TimeOfDay.fromDateTime(date).format(c),
            ),
          ),
          ActionButton('Open settings', () => Navigator.pop(c, true)),
          QuietButton('Not now', () => Navigator.pop(c, false)),
        ],
      );
    });
    if (accepted == true && mounted) {
      var opened = false;
      try {
        opened =
            await const MethodChannel('dayora/private_storage')
                .invokeMethod<bool>('openOnboardingPermission', {
                  'permission': permission,
                }) ??
            false;
      } catch (_) {
        // Said below, as when no settings page opens.
      }
      if (mounted) {
        setState(
          () => feedback = opened ? null : 'Couldn’t open this permission. Open Android settings, then Apps and Dayora.',
        );
      }
    }
  }

  /// Whether the draft still has the saved date, time and repetition.
  bool get sameTimes => [
    'anchor',
    'zone',
    'repeat',
    'days',
  ].every((key) => '${widget.existing?[key]}' == '${row[key]}');

  bool get longNote => message.text.trim().characters.length > noteLimit;
  final noteFocus = FocusNode();

  Future<void> save() async {
    if (busy) return;
    // The field says what is wrong. Bring it into view.
    if (longNote) return noteFocus.requestFocus();
    setState(() {
      busy = true;
      feedback = null;
    });
    final now = displayTime(context);
    try {
      await preview();
      final name = title.text.trim();
      final unnamed = name.isEmpty
          ? 'Enter a name.'
          : name.length > nameLimit
          ? 'Name cannot exceed $nameLimit characters'
          : null;
      // An overdue reminder can be renamed, muted or turned off as it is. Only
      // a new time, or turning it on, needs one that is still to come.
      final before = widget.existing;
      final settled =
          before != null &&
          (row['enabled'] != true ||
              before['enabled'] == true && !widget.alarm && sameTimes);
      if (unnamed != null || target == null && !settled) {
        setState(
          () => feedback = unnamed ?? 'Choose a time that is still to come.',
        );
        return;
      }
      row['title'] = title.text.trim();
      row['message'] = message.text.trim();
      final store = widget.store;
      final alarm = widget.alarm;
      final id = row['id'];
      final editing = widget.existing != null;
      // A single reminder with a new time, or any reminder moved to a later
      // date, starts afresh. A new time for a repeating one keeps its history.
      final moved =
          before != null &&
          !alarm &&
          before['anchor'] != row['anchor'] &&
          (before['repeat'] == 'ONCE' ||
              DateUtils.dateOnly(date).isAfter(DateUtils.dateOnly(now)));
      await store.atomic(() async {
        await Schedules.save(store, row);
        if (moved) await Schedules.clearCompletions(store, id! as String);
      });
      // The page closes now. A second tap must not save again.
      saved = true;
      if (mounted) {
        final host = ScaffoldMessenger.of(context);
        final router = GoRouter.of(context);
        router.go(
          alarm ? '/reminders?show=alarms' : '/reminders?show=reminders',
        );
        showNotice(
          host,
          editing
              ? 'Changes saved'
              : alarm
              ? target != null && row['enabled'] == true
                    ? 'Alarm saved · ${stamp(context, target!)}'
                    : 'Alarm saved · checking delivery'
              : 'Reminder created',
          action: 'Edit',
          onAction: () {
            if (store.active) router.go('/reminders/edit/$id');
          },
        );
      }
    } catch (error) {
      reportFailure('schedule', error);
      if (mounted) {
        setState(
          () => feedback =
              'Couldn’t save this ${widget.alarm ? 'alarm' : 'reminder'}. Please try again.',
        );
      }
    } finally {
      if (mounted && !saved) setState(() => busy = false);
    }
  }

  /// Completes the reminder of today. Nothing is shown for another day, or
  /// while the draft has a time that is not saved yet.
  Widget _completion(BuildContext c, AsyncSnapshot<List<Document>> s) {
    final now = watchTime(c);
    final entry = s.data == null || !sameTimes
        ? null
        : currentEntry(
            now: now,
            row: widget.existing!,
            history: s.data!,
            engine: engine,
          );
    if (entry == null || !entry.actsOn(now)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Completion(
        key: ValueKey(entry.id),
        done: entry.done,
        save: completionOf(widget.store, entry),
        builder: (_, done, toggle) => ActionButton(
          done ? 'Mark as not completed' : 'Mark as completed',
          toggle,
          kind: done ? ActionKind.tonal : ActionKind.success,
          icon: done ? Icons.undo : Icons.check_circle_outline,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    if (quickOpen) return const SizedBox.shrink();
    final alarm = widget.alarm,
        editing = widget.existing != null,
        id = row['id'] as String;
    final info = engine?.info ?? {};
    final low =
        (info['volume'] as int? ?? 1) < (info['maximum'] as int? ?? 0) * .3;
    final large =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    // Shown once the end is near, so a short note stays free of extras.
    final length = message.text.trim().characters.length;
    final noteCount = length > noteLimit * 3 / 4 ? '$length/$noteLimit' : null;
    Widget panel(List<Widget> children) =>
        GroupCard(children, radius: 12, fill: p.inset);
    Widget field(String label, TextEditingController input) => TextField(
      controller: input,
      focusNode: input == message ? noteFocus : null,
      onChanged: input == message ? (_) => setState(() {}) : null,
      maxLines: input == message ? 3 : 1,
      minLines: input == message ? 2 : 1,
      textCapitalization: TextCapitalization.sentences,
      style: input == message ? t.bodyMedium : t.titleMedium,
      decoration: InputDecoration(
        labelText: label,
        // Floating labels are drawn at three quarters of this size.
        labelStyle: t.labelMedium!
            .sized(16)
            .copyWith(color: p.body, letterSpacing: 0),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        filled: false,
        errorText: input == message && longNote
            ? 'Note cannot exceed $noteLimit characters'
            : null,
        errorMaxLines: 3,
        errorStyle: t.bodySmall!.copyWith(color: p.error),
        counterText: input == message ? noteCount : null,
        counterStyle: t.bodySmall!.copyWith(
          color: longNote ? p.error : p.muted,
        ),
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 10,
        ),
      ),
    );
    Widget link(String label, IconData icon, String text, VoidCallback open) =>
        RowTile(title: label, icon: icon, value: text, onTap: open);
    final clock = TimeOfDay.fromDateTime(date).format(context);
    final dateLabel = DateUtils.isSameDay(date, displayTime(context))
        ? 'Today'
        : MaterialLocalizations.of(context).formatShortMonthDay(date);
    Future<void> remove() async {
      if (busy ||
          !await confirmAction(
            context,
            'Delete schedule?',
            'This will cancel upcoming alerts. Undo creates a new schedule with the same details.',
            'Delete',
          ) ||
          !mounted ||
          !widget.store.active) {
        return;
      }
      final store = widget.store;
      final original = widget.existing!;
      setState(() => busy = true);
      try {
        await store.edit(NoteKey('schedule', id), 'schedule.delete', {}, {
          'deleted': true,
          'enabled': false,
        });
      } catch (_) {
        if (mounted) {
          setState(() {
            busy = false;
            feedback =
                'Couldn’t delete this ${alarm ? 'alarm' : 'reminder'}. Please try again.';
          });
        }
        return;
      }
      if (!context.mounted) return;
      final host = ScaffoldMessenger.of(context);
      context.pop();
      showNotice(
        host,
        alarm ? 'Alarm deleted' : 'Reminder deleted',
        duration: const Duration(seconds: 6),
        action: 'Undo',
        onAction: () async {
          if (!store.active) return;
          try {
            await Schedules.save(store, {...original, 'id': const Uuid().v4()});
          } catch (_) {
            if (store.active) {
              showNotice(
                host,
                'Couldn’t restore this ${alarm ? 'alarm' : 'reminder'}.',
              );
            }
          }
        },
      );
    }

    final elements = <Widget>[
      if (alarm) ...[
        Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                child: InkWell(
                  onTap: () => pickTime(),
                  borderRadius: Space.control,
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      _clockText(context, clock, large: true),
                      Icon(Icons.edit_outlined, size: 18, color: p.body),
                    ],
                  ),
                ),
              ),
            ),
            DaySwitch(
              row['enabled'] == true,
              (v) => setState(() => row['enabled'] = v),
              label: 'Alarm enabled',
            ),
          ],
        ),
        WeekdayRow(
          (i) => (row['days'] as List).contains(i) || row['repeat'] == 'DAILY',
          (i) {
            setState(() {
              // Every day is a full week, so a tap takes one day out.
              final days = row['repeat'] == 'DAILY'
                  ? [1, 2, 3, 4, 5, 6, 7]
                  : List<int>.from(row['days'] as List);
              if (!days.remove(i)) days.add(i);
              row['days'] = days;
              row['repeat'] = days.isEmpty ? 'ONCE' : 'CUSTOM';
            });
            preview();
          },
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => options('Repeat'),
              child: Text(
                repeatLabel(row),
                style: t.bodyMedium!.copyWith(
                  color: p.focus,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                foregroundColor: p.body,
              ),
              onPressed: () => options('Repeat'),
              icon: const Icon(Icons.calendar_month_outlined, size: 18),
              label: Text(
                dateLabel,
                style: t.bodyMedium!.copyWith(
                  color: p.body,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ],
      panel([
        field(alarm ? 'Alarm name' : 'Reminder name', title),
        Padding(
          padding: EdgeInsets.only(bottom: noteCount == null ? 0 : 8),
          child: field('Note (optional)', message),
        ),
      ]),
      if (!alarm) ...[
        Row(
          spacing: 8,
          children: [
            for (final v in [dateLabel, clock])
              Expanded(
                child: SurfaceCard(
                  radius: 12,
                  fill: Color.lerp(p.sheet, p.selected, .75),
                  edge: p.action.withValues(alpha: .3),
                  padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
                  onTap: () => options('Date & time'),
                  child: Row(
                    spacing: 10,
                    children: [
                      Icon(
                        v == clock
                            ? Icons.schedule
                            : Icons.calendar_today_outlined,
                        color: p.action,
                        size: 20,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              v == clock ? 'Time' : 'Date',
                              style: t.labelSmall!.copyWith(
                                color: p.focus,
                                letterSpacing: 0,
                              ),
                            ),
                            Text(v, style: t.titleMedium),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            panel([
              link(
                'Repeat',
                Icons.repeat,
                repeatLabel(row),
                () => options('Repeat'),
              ),
              link(
                'Priority',
                Icons.flag_outlined,
                row['priority'] as String,
                () => options('Priority'),
              ),
              SwitchRow(
                title: 'Notifications',
                subtitle: 'Off: still counted today, without an alert',
                icon: Icons.notifications_none,
                value: row['muted'] != true,
                onChanged: (v) => setState(() => row['muted'] = !v),
              ),
              if (editing)
                SwitchRow(
                  title: 'Enabled',
                  subtitle: 'Off: paused, no alerts and not counted',
                  icon: Icons.toggle_on_outlined,
                  value: row['enabled'] == true,
                  onChanged: (v) => setState(() => row['enabled'] = v),
                ),
            ]),
            if (editing && engine != null)
              LiveQuery(
                source: widget.store,
                load: () => widget.store.list('occurrence', parent: id),
                builder: _completion,
              ),
          ],
        ),
      ] else ...[
        panel([
          link(
            'Alarm sound',
            Icons.music_note_outlined,
            row['tone'] == 'alarm' ? 'Device default' : 'Notification',
            () => options('Alarm sound'),
          ),
          SwitchRow(
            title: 'Vibration',
            icon: Icons.vibration,
            value: row['vibrate'] == true,
            onChanged: (v) => setState(() => row['vibrate'] = v),
          ),
        ]),
        const Caption('Advanced'),
        panel([
          for (final key in ['snooze', 'stop'])
            link(
              key == 'snooze' ? 'Snooze' : 'Auto-stop',
              key == 'snooze' ? Icons.snooze : Icons.timer_outlined,
              durationLabel(row[key] as int),
              () async {
                final value = await selectDuration(
                  context,
                  key == 'snooze',
                  row[key] as int,
                );
                if (value != null && mounted) setState(() => row[key] = value);
              },
            ),
        ]),
        if (low && !dismissed)
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                info['volume'] == 0
                    ? 'Alarm volume is muted. You won’t hear it.'
                    : 'Alarm volume is low. You might not hear it.',
                style: t.bodyMedium!.copyWith(color: p.tone(Tone.warning).$2),
              ),
              TextButton(
                onPressed: () async {
                  try {
                    final result = await nativeSchedule('increase');
                    if (mounted) {
                      setState(() {
                        feedback =
                            "Alarm volume · ${result['volume']} of ${result['maximum']}";
                        dismissed = true;
                      });
                    }
                  } catch (_) {
                    if (mounted) {
                      setState(
                        () => feedback = 'Couldn’t adjust the alarm volume. Change it in your device’s sound settings.',
                      );
                    }
                  }
                },
                child: const Text('Increase volume'),
              ),
              TextButton(
                onPressed: () => setState(() => dismissed = true),
                child: const Text('Dismiss'),
              ),
            ],
          ),
      ],
      if (info['exact'] == false || info[alarm ? 'alarm' : 'standard'] == false)
        TextButton(
          onPressed: () =>
              permission(info['exact'] == false ? 'exact' : 'notifications'),
          child: const Text('Review access'),
        ),
      if (!alarm && !editing && target != null)
        Text(
          'Next · ${stamp(context, target!)} · ${row['zone']}',
          style: t.bodySmall!.copyWith(color: p.muted),
        ),
      if (feedback != null) Text(feedback!, style: TextStyle(color: p.error)),
    ];
    return SheetSurface(
      maxHeight: alarm || editing ? .91 : .85,
      child: SheetFrame(
        title: alarm
            ? null
            : editing
            ? 'Edit reminder'
            : 'New reminder',
        leading: large && !alarm
            ? SymbolButton(Symbols.back, 'Back', () => context.pop())
            : null,
        trailing: large || alarm
            ? null
            : IconButton(
                tooltip: 'Back',
                onPressed: () => context.pop(),
                icon: Icon(Icons.close, size: 22, color: p.body),
              ),
        footer: [
          Expanded(
            child: !editing && !alarm
                ? ActionButton('Save reminder', busy ? null : save, pill: true)
                : Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      if (editing)
                        ActionButton(
                          'Delete',
                          busy ? null : remove,
                          kind: ActionKind.danger,
                          pill: true,
                          icon: Icons.delete_outline,
                        )
                      else
                        QuietButton('Cancel', () => context.pop()),
                      ActionButton(
                        alarm ? 'Save' : 'Save changes',
                        busy ? null : save,
                        pill: true,
                      ),
                    ],
                  ),
          ),
        ],
        children: elements,
      ),
    );
  }
}

const _presets = {
  'ONCE': 'Once',
  'DAILY': 'Every Day',
  'WK': 'Weekdays',
  'WE': 'Weekends',
  'WEEKLY': 'Weekly',
  'MONTHLY': 'Monthly',
  'CUSTOM': 'Custom weekdays',
};

bool _everyDay(List<Object?> days) =>
    {1, 2, 3, 4, 5, 6, 7}.difference(days.toSet()).isEmpty;

bool _sameDays(List<int> days, int from, int to) =>
    days.length == to - from + 1 && days.every((d) => d >= from && d <= to);

class _PresetPill extends StatelessWidget {
  const _PresetPill(this.label, this.selected, this.onTap);
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.selection),
          margin: const EdgeInsets.symmetric(vertical: 4),
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? p.selected : p.sheet,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              width: 1.5,
              color: selected ? p.action : p.divider,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium!.copyWith(
                  letterSpacing: 0,
                  color: selected ? p.focus : p.body,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PriorityRow extends StatelessWidget {
  const _PriorityRow(this.level, this.selected, this.onTap);
  final String level;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SurfaceCard(
      radius: 12,
      fill: selected ? p.selected : p.inset,
      edge: selected ? p.action : p.divider,
      stroke: selected ? 2 : 1,
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: RowTile(
        selected: selected,
        leading: IconTile(
          selected || level == 'High' ? Icons.flag : Icons.flag_outlined,
          radius: 16,
          fill: selected ? p.sheet : null,
          tone: switch (level) {
            'High' => Tone.error,
            'Low' => Tone.neutral,
            _ => Tone.info,
          },
        ),
        title: level,
        subtitle: switch (level) {
          'Low' => 'Flexible or non-urgent task',
          'High' => 'Time-sensitive or important',
          _ => 'Standard reminder priority',
        },
        onTap: onTap,
        trailing: Icon(
          selected ? Icons.check_circle : Icons.radio_button_off,
          size: 22,
          color: selected ? p.action : p.outline,
        ),
      ),
    );
  }
}

/// Next occurrence for the draft. Asks Android again only when it changes.
class _NextBox extends StatefulWidget {
  const _NextBox(this.row);
  final Document row;

  @override
  State<_NextBox> createState() => _NextBoxState();
}

class _NextBoxState extends State<_NextBox> {
  late Future<Document> _next = _ask();
  Future<Document> _ask() => nativeSchedule('next', {'row': widget.row});

  @override
  void didUpdateWidget(_NextBox old) {
    super.didUpdateWidget(old);
    if ('${old.row}' != '${widget.row}') _next = _ask();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _next,
    builder: (c, s) {
      final at = s.data?['at'];
      return InfoBox(
        s.connectionState != ConnectionState.done && !s.hasData
            ? 'Checking next occurrence…'
            : at is int
            ? 'Next occurrence · ${stamp(c, at)}'
            : 'No upcoming occurrence available',
        icon: Icons.event_available_outlined,
      );
    },
  );
}
