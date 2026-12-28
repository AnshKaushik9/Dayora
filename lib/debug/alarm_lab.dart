import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/tokens.dart';
import '../shared/content.dart';
import '../shared/controls.dart';
import '../shared/layout.dart';

enum AlarmOp {
  getCapabilities,
  schedule,
  replace,
  cancel,
  getAlarm,
  listAlarms,
  snooze,
  stop,
  reconcile,
  getPendingEvents,
  acknowledgeEvents,
  cancelAll,
  notifications,
  exactAccess,
  screenAccess,
}

typedef Data = Map<String, dynamic>;

class AlarmClient {
  static const channel = MethodChannel('com.dayora.app/alarms');
  Future<Data> send(AlarmOp op, [Data args = const {}]) async {
    final reply = await channel.invokeMapMethod<String, dynamic>(op.name, {
      ...args,
      'version': 1,
    });
    if (reply?['version'] != 1) throw const FormatException('version');
    if (reply?['ok'] != true) {
      throw PlatformException(code: reply?['code'] as String? ?? 'unavailable');
    }
    return jsonDecode(reply!['data'] as String) as Data;
  }
}

class AlarmLab extends StatefulWidget {
  const AlarmLab({super.key});
  @override
  State<AlarmLab> createState() => _Lab();
}

class _Lab extends State<AlarmLab> with WidgetsBindingObserver {
  final client = AlarmClient();
  Data data = {};
  String slot = 'A',
      title = 'Sample',
      message = 'One-time delivery',
      feedback = '';
  int delay = 30, snooze = 5, timeout = 300;
  DateTime? custom;
  bool persistent = false, vibrate = false, fallback = false, busy = false;
  Data? get record => data['records']?[slot] as Data?;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    run(AlarmOp.getCapabilities);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) run(AlarmOp.getCapabilities);
  }

  Future<void> run(AlarmOp op) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      data = await client.send(op, {
        'id': slot,
        'generation': record?['generation'] ?? 0,
        'title': title,
        'message': message,
        'persistent': persistent,
        'fallback': !persistent && fallback,
        'vibrate': vibrate,
        'timeout': timeout,
        'snooze': snooze,
        'through': data['seq'] ?? 0,
        'at': (custom ?? DateTime.now().add(Duration(seconds: delay)))
            .millisecondsSinceEpoch,
      });
      feedback = 'Native response · ${op.name}';
    } on PlatformException catch (e) {
      feedback = 'Request failed · ${e.code}';
      try {
        data = await client.send(AlarmOp.listAlarms);
      } catch (_) {
        data = {};
      }
    } catch (_) {
      feedback = 'Native response unavailable';
      data = {};
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choose() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 364)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (t != null && mounted) {
      setState(
        () => custom = DateTime(d.year, d.month, d.day, t.hour, t.minute),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget button(String label, AlarmOp op) => ActionButton(
      label,
      busy ? null : () => run(op),
      kind: ActionKind.outlined,
    );
    Widget choices(List<Widget> items) =>
        Wrap(spacing: Space.sm, runSpacing: Space.sm, children: items);
    final r = record;
    String stamp(dynamic ms) => ms is int && ms > 0
        ? DateTime.fromMillisecondsSinceEpoch(ms).toString()
        : '—';
    final events = (data['events'] as List? ?? []).reversed;
    return DayPage(
      'Alarm Test Lab',
      [
        const Text(
          'Debug only · synthetic data only. Persistent tests loop alarm audio until stopped or timed out. Check volume first.',
        ),
        if (busy) const Busy(),
        Semantics(liveRegion: true, child: Text(feedback)),
        button('Refresh native state', AlarmOp.listAlarms),
        button('Cancel all test alarms', AlarmOp.cancelAll),
        choices([
          for (final id in ['A', 'B'])
            Choice('Test $id', id == slot, () => setState(() => slot = id)),
        ]),
        if (r != null) ...[
          Text(
            'Test $slot · ${r["status"]} · ${r["mode"]}\n${r["occurrence"]} · generation ${r["generation"]}\nTarget ${stamp(r["at"])}\nAttempts ${r["attempts"]} · trigger ${stamp(r["trigger"])}',
          ),
          choices([
            button('Stop', AlarmOp.stop),
            button('Snooze', AlarmOp.snooze),
            button('Cancel', AlarmOp.cancel),
          ]),
        ],
        const Section('Access'),
        Text(
          'Standard notifications ${data["standard"]} · Persistent controls ${data["persistent"]}\nExact ${data["exact"]} · Full screen ${data["fullScreen"]}',
        ),
        const Text(
          'Notifications are required for delivery and Stop. Exact access enables precise alarms. Optional full-screen access allows lock-screen presentation, otherwise use notification actions.',
        ),
        choices([
          button('Notifications', AlarmOp.notifications),
          button('Exact access', AlarmOp.exactAccess),
          button('Full screen', AlarmOp.screenAccess),
        ]),
        const Section('One-time test'),
        choices([
          for (final mode in [false, true])
            Choice(
              mode ? 'Persistent' : 'Standard',
              mode == persistent,
              () => setState(() => persistent = mode),
            ),
        ]),
        DayField(
          'Synthetic title',
          helper: 'Default: Sample',
          onChanged: (s) => title = s,
        ),
        DayField(
          'Synthetic message',
          helper: 'Default: One-time delivery',
          onChanged: (s) => message = s,
        ),
        choices([
          for (final n in [30, 60])
            Choice(
              '$n seconds',
              custom == null && delay == n,
              () => setState(() {
                custom = null;
                delay = n;
              }),
            ),
          ActionButton(
            custom?.toString() ?? 'Custom time',
            choose,
            kind: ActionKind.text,
          ),
        ]),
        if (persistent) ...[
          const Text(
            'System alarm tone · timeout in seconds (15 is test only)',
          ),
          choices([
            for (final n in [15, 60, 180, 300, 600])
              Choice('$n s', timeout == n, () => setState(() => timeout = n)),
          ]),
          Choice(
            'Vibration',
            vibrate,
            () => setState(() => vibrate = !vibrate),
          ),
        ] else
          Choice(
            'Allow inexact fallback (may be late)',
            fallback,
            () => setState(() => fallback = !fallback),
          ),
        const Text('Snooze duration'),
        choices([
          for (final n in [5, 10, 15, 30])
            Choice('$n min', snooze == n, () => setState(() => snooze = n)),
        ]),
        button('Schedule test $slot', AlarmOp.schedule),
        button('Replace test $slot', AlarmOp.replace),
        button('Reconcile', AlarmOp.reconcile),
        const Section('Native events'),
        for (final e in events)
          Text(
            '${e["seq"]} · ${e["id"]}/${e["generation"]} · ${e["status"]} · ${e["mode"]}\n${stamp(e["at"])}\nTarget ${stamp(e["target"])} · Trigger ${stamp(e["trigger"])} ${e["trigger"] > 0 ? "Δ ${e["trigger"] - e["target"]} ms" : ""}',
          ),
        button('Acknowledge displayed events', AlarmOp.acknowledgeEvents),
      ],
      form: true,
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
