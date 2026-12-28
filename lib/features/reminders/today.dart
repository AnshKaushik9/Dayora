import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/motion.dart';
import '../../shared/surface.dart';
import '../notes/account_store.dart';
import 'schedules.dart';

/// One occurrence of a reminder on the day being shown.
///
/// Every occurrence has its own id and record. A new day therefore starts with
/// new, unchecked entries, and the history of earlier days stays as it was.
class DayEntry {
  const DayEntry(this.schedule, this.id, this.due, this.done, this.completed);
  final Document schedule;

  /// Id of the occurrence, or null while Android has not announced one.
  final String? id;
  final DateTime due;
  final bool done;

  /// When it was completed.
  final DateTime? completed;

  /// Entry for an occurrence as it is stored.
  factory DayEntry.stored(Document schedule, Document event) {
    final done = event['state'] == 'completed', at = _moment(event['at']);
    return DayEntry(
      schedule,
      event['id'] as String?,
      _moment(event['target']) ?? at!,
      done,
      done ? at : null,
    );
  }

  String get reminder => schedule['id']! as String;
  String get title => schedule['title'] as String? ?? '';

  /// Only a reminder of today can be completed or taken back: one due today,
  /// or an overdue one that was completed today.
  bool actsOn(DateTime now) =>
      DateUtils.isSameDay(now, due) ||
      done && due.isBefore(now) && DateUtils.isSameDay(now, completed);
}

DateTime? _moment(Object? value) =>
    value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;

/// Reminders that belong to the day of [now], in order of time: everything due
/// that day, and everything completed that day.
///
/// A completed entry stays in the list. An unfinished reminder has one entry,
/// so moving it to another time does not leave the old time behind. A muted
/// reminder counts like any other. One that is off does not, but what was
/// completed today stays completed.
List<DayEntry> dayEntries({
  required DateTime now,
  required List<Document> schedules,
  required List<Document> history,
  Schedules? engine,
}) {
  bool today(DateTime? time) => time != null && DateUtils.isSameDay(now, time);
  final entries = <DayEntry>[];
  for (final row in schedules) {
    if (row['type'] != 'reminder' || row['deleted'] == true) continue;
    final id = row['id'];
    final past = {
      for (final e in history)
        if (e['parent'] == id) e['id']: e,
    };
    bool finished(Object? occurrence) =>
        past[occurrence]?['state'] == 'completed';
    final done = [
      for (final e in past.values)
        if (e['state'] == 'completed' &&
            (today(_moment(e['target'])) || today(_moment(e['at']))))
          DayEntry.stored(row, e),
    ];
    entries.addAll(done);
    if (row['enabled'] != true) continue;
    final deliveries = {
      ...?engine?.deliveries.where((s) => s['id'] == id),
      ?engine?.states[id],
    };
    bool delivers(Document s) =>
        s['status'] != 'cancelled' && s['status'] != 'replaced';
    bool open(Document? e) =>
        e != null && e['state'] != 'completed' && e['state'] != 'cancelled';
    final plan = engine?.due[id];
    if (plan != null) {
      entries.addAll([
        for (final time in plan)
          if (today(_moment(time['at'])) &&
              !finished(time['occurrence']) &&
              // A time from before the reminder was set or turned on is not
              // due, unless it was announced.
              (time['counts'] == true ||
                  open(past[time['occurrence']]) ||
                  deliveries.any(
                    (s) => s['occurrence'] == time['occurrence'] && delivers(s),
                  )))
            _planned(row, time),
      ]);
      continue;
    }
    // Android has not answered yet: use what is known about deliveries.
    final known = [
      for (final state in deliveries)
        if (today(_moment(state['at'])) &&
            !finished(state['occurrence']) &&
            delivers(state))
          _planned(row, state),
    ];
    if (known.isEmpty) {
      known.addAll([
        for (final e in past.values)
          if (open(e) && today(_moment(e['target']))) DayEntry.stored(row, e),
      ]);
      // A completion also settles the times before it.
      known.removeWhere((e) => done.any((d) => !d.due.isBefore(e.due)));
    }
    if (known.isEmpty) continue;
    entries.add(known.reduce((a, b) => b.due.isAfter(a.due) ? b : a));
  }
  return entries..sort((a, b) {
    final order = a.due.compareTo(b.due);
    return order == 0 ? a.reminder.compareTo(b.reminder) : order;
  });
}

/// Unfinished entry for a time announced by Android.
DayEntry _planned(Document row, Document time) => DayEntry(
  row,
  time['occurrence'] as String?,
  _moment(time['at'])!,
  false,
  null,
);

/// The occurrence that the card and the editor of a reminder act on.
///
/// That is the one of today, otherwise the next one, and for a single reminder
/// always its only one, even once it is overdue or completed. Completing it
/// does not move on to the following occurrence, so a second tap can only take
/// the completion back. Null while the reminder is off.
DayEntry? currentEntry({
  required DateTime now,
  required Document row,
  required List<Document> history,
  Schedules? engine,
}) {
  if (row['enabled'] != true) return null;
  final id = row['id'];
  final past = [
    for (final e in history)
      if (e['parent'] == id) e,
  ];
  DayEntry entry(Document time) {
    final event = past.where((e) => e['id'] == time['occurrence']).firstOrNull;
    return event?['state'] == 'completed'
        ? DayEntry.stored(row, event!)
        : _planned(row, time);
  }

  final once = row['repeat'] == 'ONCE';
  final plan = engine?.due[id];
  if (once && plan != null && plan.isNotEmpty) return entry(plan.first);
  final today = dayEntries(
    now: now,
    schedules: [row],
    history: past,
    engine: engine,
  ).where((e) => once || DateUtils.isSameDay(now, e.due)).toList();
  if (today.isNotEmpty) {
    return today.where((e) => !e.done).firstOrNull ?? today.last;
  }
  final next = plan
      ?.where((time) => !DateUtils.isSameDay(now, _moment(time['at'])))
      .where((time) => _moment(time['at'])!.isAfter(now))
      .firstOrNull;
  if (next != null) return entry(next);
  final state = engine?.states[id];
  if (state?['occurrence'] is String && state?['at'] is int) {
    return entry(state!);
  }
  final kept = past.where((e) => e['state'] != 'cancelled');
  if (!once || kept.isEmpty) return null;
  return DayEntry.stored(
    row,
    kept.reduce(
      (a, b) => (b['target'] as int? ?? 0) > (a['target'] as int? ?? 0) ? b : a,
    ),
  );
}

/// Whether a single reminder was completed before today. It then leaves the
/// Reminders page and stays in the completed history. A repeating one starts
/// again with its next occurrence instead.
bool isCleared({
  required DateTime now,
  required Document row,
  required List<Document> history,
  Schedules? engine,
}) {
  if (row['type'] != 'reminder' || row['repeat'] != 'ONCE') return false;
  final entry = currentEntry(
    now: now,
    // One that was turned off after it was completed is finished as well.
    row: {...row, 'enabled': true},
    history: history,
    engine: engine,
  );
  final today = DateTime(now.year, now.month, now.day);
  return entry != null &&
      entry.done &&
      entry.due.isBefore(today) &&
      (entry.completed?.isBefore(today) ?? true);
}

/// Reminders left unfinished on an earlier day, newest first.
///
/// Reading or swiping away a notification does not finish a reminder, so those
/// belong here too. A reminder is listed once, with its latest unfinished day,
/// and leaves the list when a later one is completed. Occurrences in [keep]
/// stay after they are completed here.
List<DayEntry> missedEntries({
  required DateTime now,
  required List<Document> schedules,
  required List<Document> history,
  Schedules? engine,
  Set<String?> keep = const {},
}) {
  final start = DateTime(now.year, now.month, now.day);
  final entries = <DayEntry>[];
  for (final row in schedules) {
    if (row['type'] != 'reminder' ||
        row['deleted'] == true ||
        row['enabled'] != true) {
      continue;
    }
    if (row['repeat'] == 'ONCE') {
      // A single reminder that was moved is no longer overdue.
      final entry = currentEntry(
        now: now,
        row: row,
        history: history,
        engine: engine,
      );
      if (entry != null &&
          entry.due.isBefore(start) &&
          (!entry.done || keep.contains(entry.id))) {
        entries.add(entry);
      }
      continue;
    }
    final past = [
      for (final e in history)
        if (e['parent'] == row['id'] &&
            e['state'] != 'cancelled' &&
            (_moment(e['target'])?.isBefore(start) ?? false))
          DayEntry.stored(row, e),
    ]..sort((a, b) => b.due.compareTo(a.due));
    final latest = past.firstOrNull;
    if (latest == null) continue;
    final settled =
        latest.done ||
        history.any(
          (e) =>
              e['parent'] == row['id'] &&
              e['state'] == 'completed' &&
              (_moment(e['target'])?.isAfter(latest.due) ?? false),
        );
    if (!settled || keep.contains(latest.id)) entries.add(latest);
  }
  return entries..sort((a, b) => b.due.compareTo(a.due));
}

/// Completes or reopens the occurrence of [entry], or null when it has none.
Future<void> Function(bool done)? completionOf(
  AccountStore store,
  DayEntry entry,
) {
  final engine = Schedules.instances[store], id = entry.id;
  if (engine == null || id == null) return null;
  final key = NoteKey('occurrence', id, entry.reminder);
  return (done) => done
      ? engine.outcome(
          key,
          'completed',
          DateTime.now().millisecondsSinceEpoch,
          entry.due.millisecondsSinceEpoch,
        )
      : engine.reopen(key);
}

/// Shows a completion at once and stores it behind the tap.
///
/// Quick taps are stored one after another, and only the last one counts. If
/// storing fails, the stored state comes back with a notice.
class Completion extends StatefulWidget {
  const Completion({
    required this.done,
    required this.save,
    required this.builder,
    super.key,
  });
  final bool done;
  final Future<void> Function(bool done)? save;
  final Widget Function(BuildContext context, bool done, VoidCallback? toggle)
  builder;

  @override
  State<Completion> createState() => _CompletionState();
}

class _CompletionState extends State<Completion> {
  bool? _wanted;
  bool _saving = false;

  @override
  void didUpdateWidget(Completion old) {
    super.didUpdateWidget(old);
    if (!_saving && widget.done == _wanted) _wanted = null;
  }

  void _toggle() {
    setState(() => _wanted = !(_wanted ?? widget.done));
    if (!_saving) unawaited(_store());
  }

  Future<void> _store() async {
    _saving = true;
    final host = ScaffoldMessenger.of(context);
    try {
      bool? stored;
      while (mounted && _wanted != null && _wanted != stored) {
        final next = _wanted!;
        await widget.save!(next);
        stored = next;
      }
    } catch (_) {
      if (mounted) {
        setState(() => _wanted = null);
        showNotice(host, 'Couldn’t save this change. Please try again.');
      }
    } finally {
      _saving = false;
      if (mounted && _wanted == widget.done) setState(() => _wanted = null);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    _wanted ?? widget.done,
    widget.save == null ? null : _toggle,
  );
}

/// A reminder of the day. A tap completes it or takes that back, and it stays
/// in place, struck through. A long press opens it.
class ReminderRow extends StatelessWidget {
  const ReminderRow(
    this.store,
    this.entry, {
    required this.open,
    this.detail,
    this.editable = false,
    this.onToggle,
    super.key,
  });
  final AccountStore store;
  final DayEntry entry;
  final VoidCallback open;
  final VoidCallback? onToggle;

  /// Replaces the time and priority.
  final String? detail;

  /// Adds a visible button that opens the reminder.
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final priority = entry.schedule['priority'];
    final high = priority == 'High', low = priority == 'Low';
    final quiet = t.bodyMedium!.copyWith(color: p.muted);
    return Completion(
      done: entry.done,
      save: completionOf(store, entry),
      builder: (context, done, change) {
        final toggle = change == null
            ? null
            : () {
                onToggle?.call();
                change();
              };
        final motion = Motion.of(context, Motion.selection);
        return Row(
          children: [
            Expanded(
              child: MergeSemantics(
                child: Semantics(
                  checked: done,
                  child: Tooltip(
                    message: done ? 'Mark as not completed' : 'Mark as done',
                    // A long press opens the reminder instead.
                    triggerMode: TooltipTriggerMode.manual,
                    child: InkWell(
                      onTap: toggle ?? open,
                      onLongPress: open,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 72),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            12,
                            editable ? 0 : 6,
                            12,
                          ),
                          child: Row(
                            children: [
                              AnimatedOpacity(
                                duration: motion,
                                opacity: done ? .6 : 1,
                                child: IconTile(
                                  entry.schedule['muted'] == true
                                      ? Icons.notifications_off_outlined
                                      : Icons.notifications_none,
                                  size: 44,
                                  radius: 14,
                                  iconSize: 22,
                                  fill: high ? p.selected : p.containerSurface,
                                  ink: high ? p.focus : p.body,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 2,
                                  children: [
                                    StruckText(
                                      entry.title,
                                      done,
                                      style: t.rowTitle,
                                    ),
                                    if (detail != null)
                                      Text(detail!, style: quiet)
                                    else
                                      Text.rich(
                                        TextSpan(
                                          text:
                                              '${TimeOfDay.fromDateTime(entry.due).format(context)}  ',
                                          children: [
                                            WidgetSpan(
                                              alignment:
                                                  PlaceholderAlignment.middle,
                                              child: Container(
                                                width: 6,
                                                height: 6,
                                                margin:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 3,
                                                    ),
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: high
                                                      ? p.error
                                                      : low
                                                      ? p.outline
                                                      : p.action,
                                                ),
                                              ),
                                            ),
                                            TextSpan(
                                              text: high
                                                  ? ' High priority'
                                                  : low
                                                  ? ' Low priority'
                                                  : ' Medium priority',
                                            ),
                                          ],
                                        ),
                                        style: quiet,
                                      ),
                                  ],
                                ),
                              ),
                              SizedBox.square(
                                dimension: Space.target,
                                child: Center(
                                  child: Pop(
                                    trigger: done,
                                    play: done,
                                    child: CompletionRing(
                                      done: done,
                                      soft: true,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (editable)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: IconButton(
                  tooltip: 'Edit reminder',
                  onPressed: open,
                  icon: Icon(Icons.edit_outlined, size: 20, color: p.body),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Title that is struck through once its reminder is completed.
class StruckText extends StatelessWidget {
  const StruckText(this.text, this.done, {required this.style, super.key});
  final String text;
  final bool done;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final muted = context.palette.muted;
    return AnimatedDefaultTextStyle(
      duration: Motion.of(context, Motion.selection),
      style: done
          ? style.copyWith(
              color: muted,
              decoration: TextDecoration.lineThrough,
              decorationColor: muted,
            )
          : style,
      child: Text(text),
    );
  }
}
