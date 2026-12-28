import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/account_runtime.dart';
import '../../core/failures.dart';
import '../../core/palette.dart';
import '../../shared/controls.dart';
import '../../shared/layout.dart';
import '../../shared/live.dart';
import '../../shared/prompt.dart';
import '../../shared/surface.dart';
import '../notes/account_store.dart';
import '../reminders/schedules.dart';
import 'alarm_device.dart';
import 'sessions.dart';

typedef _Data = ({
  List<Document> devices,
  AlarmDevice? choice,
  String? waiting,
});

/// Devices that deliver reminders and alarms, and which one rings the alarms.
class DevicesPage extends StatefulWidget {
  const DevicesPage(this.runtime, this.store, {super.key});
  final AccountRuntime runtime;
  final AccountStore store;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  /// Who is signed in, from the server. Null while that is not known.
  List<DeviceSession>? _sessions;
  bool _reading = false;
  String? _choosing;

  AccountStore get _store => widget.store;
  bool get _online => widget.runtime.session.access?.online == true;

  @override
  void initState() {
    super.initState();
    widget.runtime.addListener(_connected);
    _readSessions();
  }

  @override
  void dispose() {
    widget.runtime.removeListener(_connected);
    super.dispose();
  }

  void _connected() {
    if (!mounted) return;
    if (_online) {
      _readSessions();
    } else {
      setState(() => _sessions = null);
    }
  }

  /// The page works without it, and then only cannot tell who signed out.
  Future<void> _readSessions() async {
    final service = widget.runtime.sessions;
    if (_reading || service == null || !_online) return;
    _reading = true;
    try {
      await widget.runtime.announceSession();
      final sessions = await service.list();
      if (mounted) setState(() => _sessions = sessions);
    } catch (error) {
      if (_store.active) reportFailure('session list', error);
    } finally {
      _reading = false;
    }
  }

  Future<_Data> _load() async => (
    devices: await _store.list('device'),
    choice: await AlarmDevice.read(_store),
    waiting: await AlarmDevice.waiting(_store),
  );

  DeviceSession? _session(Document device) =>
      _sessions?.where((s) => s.device == device['id']).firstOrNull;

  /// A session that never named its device could belong to any of them.
  bool _signedOut(Document device) =>
      device['id'] != Schedules.instances[_store]?.info['device'] &&
      _sessions != null &&
      _session(device) == null &&
      _sessions!.every((s) => s.device != null);

  Future<void> _choose(Document device, String name, bool local) async {
    if (_choosing != null ||
        !await confirmAction(
          context,
          'Transfer alarms?',
          local
              ? 'This device will ring your alarms. The previous device may keep ringing until it synchronizes, for example while it’s offline.'
              : '$name will ring your alarms as soon as Dayora is open there and confirms. Until then the previous device keeps ringing. A device that’s offline may keep ringing until it synchronizes.',
          'Confirm transfer',
          kind: ActionKind.primary,
        ) ||
        !mounted ||
        !_store.active) {
      return;
    }
    final host = ScaffoldMessenger.of(context);
    final id = device['id']! as String;
    setState(() => _choosing = id);
    try {
      await AlarmDevice.choose(_store, id);
      await widget.runtime.resume(force: true);
      if (!_store.active) return;
      final now = await _load();
      final chosen = now.devices.where((d) => d['id'] == id).firstOrNull;
      showNotice(
        host,
        now.waiting != null
            ? 'Transfer saved. It’s sent when this device is online. Nothing changes until then.'
            : now.choice?.device != id
            ? 'The primary alarm device was changed on another device. Check the list and try again.'
            : local || now.choice!.confirmed(chosen)
            ? 'Alarms ring on ${local ? 'this device' : name} now.'
            : 'Transfer sent. Open Dayora on $name to finish it.',
      );
    } catch (error) {
      reportFailure('primary device', error);
      if (_store.active) {
        showNotice(
          host,
          'Couldn’t change the primary alarm device. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _choosing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final quiet = t.bodyMedium!.copyWith(color: p.body);
    return DayPage('Device management', [
      LiveQuery(
        source: _store,
        load: _load,
        builder: (context, snapshot) {
          final last = widget.runtime.sync?.lastSuccessfulSync;
          final current = Schedules.instances[_store]?.info['device'];
          final data = snapshot.data;
          final choice = data?.choice;
          final all = data?.devices ?? <Document>[];
          // Installing the app again registers the same phone once more.
          bool replaced(Document old) =>
              old['hardware'] != null &&
              old['id'] != current &&
              old['id'] != choice?.device &&
              old['id'] != data?.waiting &&
              all.any(
                (d) =>
                    d['id'] != old['id'] &&
                    d['hardware'] == old['hardware'] &&
                    (d['id'] == current ||
                        '${d['updated_at'] ?? ''}'.compareTo(
                              '${old['updated_at'] ?? ''}',
                            ) >
                            0),
              );
          final devices = [
            for (final device in all)
              if (!replaced(device)) device,
          ];
          final dates = MaterialLocalizations.of(context);
          String at(DateTime time) =>
              '${dates.formatMediumDate(time.toLocal())}, ${TimeOfDay.fromDateTime(time.toLocal()).format(context)}';

          Widget card(Document device) {
            final local = device['id'] == current;
            final session = _session(device);
            final label = device['label'] as String? ?? session?.label;
            final model = device['name'] as String? ?? session?.name;
            final os = device['os'] as String? ?? session?.os;
            final app = device['app'] as String? ?? session?.app;
            final name =
                label ??
                model ??
                (local
                    ? 'This device'
                    : 'Registered device ${devices.indexOf(device) + 1}');
            final active = device['active'] == true;
            final out = _signedOut(device);
            final chosen = choice?.device == device['id'];
            final confirmed = chosen && choice!.confirmed(device);
            final waiting = data?.waiting == device['id'];
            final reports = AlarmDevice.reports(device);
            // Only a device that still rang when it last synchronized.
            final previous =
                !chosen && !out && active && device['rings'] == true;
            final held = devices.any(
              (d) =>
                  d['id'] != device['id'] &&
                  d['rings'] == true &&
                  !_signedOut(d),
            );
            final until = held
                ? ' The previous device keeps ringing until then.'
                : '';
            String? hint() {
              if (waiting) {
                return 'The transfer to this device waits for a connection. Nothing changes until then.';
              }
              if (previous) {
                return 'May still ring alarms until it synchronizes.';
              }
              if (chosen && out) {
                return 'This device is signed out and can’t ring. Choose another device for your alarms.';
              }
              if (chosen && !active) {
                return 'Delivery is disabled on this device, so alarms can’t ring. Choose another device.';
              }
              if (chosen && !confirmed) {
                return choice!.applied(device)
                    ? 'Alarms can’t ring on this device yet. Allow notifications and exact alarms there.$until'
                    : local
                    ? 'This device is taking over your alarms.$until'
                    : 'Open Dayora on this device to finish the transfer.$until';
              }
              if (chosen || !active) return null;
              if (out) return 'Sign in on this device to choose it for alarms.';
              if (!reports && !local) {
                return 'Update and open Dayora on this device to choose it for alarms.';
              }
              return null;
            }

            return SurfaceCard(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  IconTile(
                    (device['kind'] ?? session?.kind) == 'tablet'
                        ? Icons.tablet_android
                        : Icons.smartphone,
                    size: 44,
                    iconSize: 22,
                    tone: local ? Tone.info : Tone.neutral,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Text(name, style: t.titleMedium),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (confirmed && !out)
                              const Pill('Primary alarm device')
                            else if (chosen)
                              const Pill(
                                'Primary · not confirmed',
                                tone: Tone.warning,
                              ),
                            Pill(
                              active ? 'Delivery enabled' : 'Delivery disabled',
                              tone: active ? Tone.success : Tone.neutral,
                            ),
                            if (local)
                              const Pill('This device', tone: Tone.success),
                            if (out)
                              const Pill('Signed out', tone: Tone.neutral)
                            else if (!local && session != null)
                              const Pill('Signed in', tone: Tone.neutral),
                          ],
                        ),
                        if (label != null && model != null)
                          Text(model, style: quiet),
                        if (os != null || app != null)
                          Text(
                            [?os, if (app != null) 'Dayora $app'].join(' · '),
                            style: quiet,
                          ),
                        if (session?.lastActive case final time?)
                          Text('Last active ${at(time)}', style: quiet),
                        if (hint() case final text?) Text(text, style: quiet),
                        if (active &&
                            !chosen &&
                            !waiting &&
                            !out &&
                            (reports || local))
                          ActionButton(
                            'Make primary alarm device',
                            _choosing != null
                                ? null
                                : () => _choose(device, name, local),
                            loading: _choosing == device['id'],
                            kind: ActionKind.tonal,
                            icon: Icons.alarm,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (last != null)
                Text('Last synchronized · ${at(last)}', style: quiet),
              if (snapshot.hasData && devices.isEmpty)
                const SurfaceCard(
                  child: RowTile(
                    icon: Icons.phone_android_outlined,
                    title: 'No registered devices available',
                  ),
                ),
              for (final local in [true, false])
                if (devices.any((d) => (d['id'] == current) == local)) ...[
                  Caption(
                    local ? 'Current device' : 'Other registered devices',
                  ),
                  for (final device in devices.where(
                    (d) => (d['id'] == current) == local,
                  ))
                    card(device),
                ],
            ],
          );
        },
      ),
      const InfoBox(
        'Standard reminders can appear on enabled devices. Persistent alarms ring on the primary device. A device that’s offline may keep ringing until it synchronizes. See Active sessions under Profile and account for who is signed in.',
      ),
    ], onBack: () => context.pop());
  }
}
