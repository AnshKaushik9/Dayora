import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/account_runtime.dart';
import '../../core/failures.dart';
import '../../core/palette.dart';
import '../../shared/content.dart';
import '../../shared/controls.dart';
import '../../shared/layout.dart';
import '../../shared/live.dart';
import '../../shared/prompt.dart';
import '../../shared/surface.dart';
import '../notes/account_store.dart';
import 'alarm_device.dart';
import 'sessions.dart';

/// Devices that are signed in to this account right now, from the server.
class SessionsPage extends StatefulWidget {
  const SessionsPage(this.runtime, this.store, {super.key});
  final AccountRuntime runtime;
  final AccountStore store;

  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  List<DeviceSession>? _sessions;
  Object? _primary;

  /// Registrations for reminders and alarms, by their device.
  Map<Object?, Document> _registrations = {};
  String? _error;

  /// The server has no session list yet. Ending the others still works.
  bool _unsupported = false;
  bool _reading = false;
  String? _ending;
  bool _endingOthers = false;

  DeviceSessions? get _service => widget.runtime.sessions;
  bool get _online => widget.runtime.session.access?.online == true;
  bool get _busy => _ending != null || _endingOthers;

  @override
  void initState() {
    super.initState();
    widget.runtime.addListener(_connected);
    _read();
  }

  @override
  void dispose() {
    widget.runtime.removeListener(_connected);
    super.dispose();
  }

  void _connected() {
    if (!mounted) return;
    setState(() {});
    if (_online && _sessions == null && !_unsupported) _read();
  }

  Future<void> _read() async {
    final service = _service;
    if (_reading || service == null || !_online) return;
    setState(() {
      _reading = true;
      _error = null;
    });
    try {
      await widget.runtime.announceSession();
      final sessions = await service.list();
      final choice = await AlarmDevice.read(widget.store);
      final registrations = {
        for (final row in await widget.store.list('device')) row['id']: row,
      };
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
        _registrations = registrations;
        _primary = choice?.confirmed(registrations[choice.device]) ?? false
            ? choice!.device
            : null;
        _unsupported = false;
      });
    } catch (error) {
      if (!mounted || !widget.store.active) return;
      reportFailure('session list', error);
      setState(() {
        _unsupported = failureOf(error) == Failure.unsupported;
        if (!_unsupported) {
          _error = explain(
            error,
            'Couldn’t load your active sessions. Please try again.',
          );
        }
      });
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _say(String text) {
    if (mounted) showNotice(ScaffoldMessenger.of(context), text);
  }

  Future<void> _end(DeviceSession target) async {
    if (_busy ||
        !await confirmAction(
          context,
          'Sign out this device?',
          'This device will need to sign in again to access your Dayora account.${target.device != null && target.device == _primary ? ' It’s your primary alarm device. Alarms won’t ring until you choose another one in Device management.' : ''}',
          'Sign out',
          kind: ActionKind.accountConfirm,
        ) ||
        !mounted) {
      return;
    }
    setState(() => _ending = target.id);
    try {
      var outcome = await widget.runtime.endSession(target.id);
      if (outcome == SessionOutcome.passwordNeeded) {
        if (!mounted) return;
        final confirmed = await askPassword(
          context,
          google: !widget.runtime.hasPassword,
          action: 'Continue',
          kind: ActionKind.accountConfirm,
          submit: widget.runtime.confirmPassword,
          failed: 'Couldn’t confirm that it’s you. Please try again.',
        );
        if (!confirmed || !mounted) return;
        outcome = await widget.runtime.endSession(target.id);
      }
      _say(switch (outcome) {
        SessionOutcome.done => 'Device signed out. If it’s offline, it signs out when it reconnects.',
        SessionOutcome.gone => 'This device was already signed out.',
        SessionOutcome.passwordNeeded =>
          'Couldn’t confirm that it’s you. Please try again.',
      });
      await _read();
    } catch (error) {
      if (!widget.store.active) return;
      reportFailure('session end', error);
      _say(explain(error, 'Couldn’t sign out this device. Please try again.'));
    } finally {
      if (mounted) setState(() => _ending = null);
    }
  }

  Future<void> _endOthers() async {
    if (_busy ||
        !await confirmAction(
          context,
          'Log out of all other devices?',
          'Every other device will need to sign in again. You’ll stay signed in on this one.',
          'Log out',
          kind: ActionKind.accountConfirm,
        ) ||
        !mounted) {
      return;
    }
    setState(() => _endingOthers = true);
    try {
      await _service!.endOthers();
      _say(
        'Other devices signed out. A device that’s offline signs out when it reconnects.',
      );
      await _read();
    } catch (error) {
      if (!widget.store.active) return;
      reportFailure('other sessions', error);
      _say(
        explain(
          error,
          'Couldn’t sign out the other devices. Please try again.',
        ),
      );
    } finally {
      if (mounted) setState(() => _endingOthers = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final dates = MaterialLocalizations.of(context);
    final sessions = _sessions;
    final quiet = t.bodyMedium!.copyWith(color: p.body);
    String at(DateTime time) =>
        '${dates.formatMediumDate(time)}, ${TimeOfDay.fromDateTime(time).format(context)}';

    Widget card(DeviceSession s) => SurfaceCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          IconTile(
            s.kind == 'tablet' ? Icons.tablet_android : Icons.smartphone,
            size: 44,
            iconSize: 22,
            tone: s.current ? Tone.info : Tone.neutral,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(
                  s.label ?? s.name ?? 'Unknown device',
                  style: t.titleMedium,
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (s.current)
                      const Pill('This device', tone: Tone.success),
                    Pill(
                      s.current ? 'Active now' : 'Signed in',
                      tone: Tone.neutral,
                    ),
                    if (s.device != null && s.device == _primary)
                      const Pill('Primary alarm device'),
                    if (_registrations[s.device] case final device?)
                      Pill(
                        device['active'] == true
                            ? 'Delivery enabled'
                            : 'Delivery disabled',
                        tone: device['active'] == true
                            ? Tone.success
                            : Tone.neutral,
                      ),
                  ],
                ),
                if (s.device != null &&
                    sessions!.indexWhere((o) => o.device == s.device) <
                        sessions.indexOf(s))
                  Text(
                    sessions.first.device == s.device && sessions.first.current
                        ? 'Another sign-in on this device'
                        : 'Another sign-in on the same device',
                    style: quiet,
                  ),
                if (s.model case final model?) Text(model, style: quiet),
                Text(
                  s.os == null && s.app == null
                      ? 'Device details unavailable'
                      : [
                          ?s.os,
                          if (s.app != null) 'Dayora ${s.app}',
                        ].join(' · '),
                  style: quiet,
                ),
                Text(
                  s.location == null
                      ? 'Location unavailable'
                      : '${s.location} (approximate location)',
                  style: quiet,
                ),
                if (s.signedIn case final time?)
                  Text('Signed in ${at(time)}', style: quiet),
                if (s.lastActive case final time?)
                  Text('Last active ${at(time)}', style: quiet),
                if (!s.current)
                  ActionButton(
                    'Sign out',
                    _busy ? null : () => _end(s),
                    loading: _ending == s.id,
                    kind: ActionKind.account,
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    return DayPage('Active sessions', [
      if (!_online)
        const InfoBox(
          'You’re offline. Connect to the internet to see and manage your active sessions.',
          icon: Icons.cloud_off_outlined,
        )
      else if (_error case final error?)
        FeedbackPanel(error, retry: _read)
      else if (_unsupported)
        const InfoBox(
          'The list of devices isn’t available yet. You can still log out of all other devices.',
        )
      else if (sessions == null)
        const QuietProgress(),
      if (_online && sessions != null)
        for (final current in [true, false])
          if (sessions.any((s) => s.current == current)) ...[
            Caption(current ? 'Current session' : 'Other sessions'),
            for (final s in sessions.where((s) => s.current == current))
              card(s),
          ],
      if (_online &&
          (_unsupported || (sessions?.any((s) => !s.current) ?? false)))
        ActionButton(
          'Log out of all other devices',
          _busy ? null : _endOthers,
          loading: _endingOthers,
          kind: ActionKind.account,
          icon: Icons.logout,
        ),
      const InfoBox(
        'These are the devices signed in to your account. Devices that deliver reminders and alarms are listed in Device management.',
      ),
    ], onBack: () => context.pop());
  }
}
