import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/account_runtime.dart';
import '../../core/palette.dart';
import '../../shared/controls.dart';
import '../../shared/layout.dart';
import '../../shared/live.dart';
import '../../shared/surface.dart';
import '../notes/account_store.dart';
import 'conflicts.dart';
import 'sync_status.dart';

/// Settings > Synchronization.
class SyncPage extends StatefulWidget {
  const SyncPage(this.runtime, this.store, {super.key});
  final AccountRuntime runtime;
  final AccountStore store;

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  bool _busy = false;
  AccountRuntime get runtime => widget.runtime;
  AccountStore get store => widget.store;

  void _conflicts() => context.go('/settings/sync/conflicts');

  Future<void> _syncNow() async {
    if (_busy) return;
    final host = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await runtime.resume(force: true);
      if (!store.active) return;
      final counts = await store.syncCounts();
      showNotice(host, switch (SyncState.of(runtime, counts)) {
        SyncState.offline =>
          'You are offline. Changes sync when you reconnect.',
        SyncState.failed => runtime.sync!.status!,
        SyncState.conflict =>
          '${countOf(counts.blocked, 'conflict')} ${counts.blocked == 1 ? 'needs' : 'need'} your decision',
        SyncState.waiting || SyncState.resolving =>
          '${countOf(counts.waiting + counts.resolving, 'change')} waiting to upload',
        _ => 'Everything is synchronized',
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final quiet = t.bodyMedium!.copyWith(color: p.body);
    return DayPage('Synchronization', [
      LiveQuery(
        source: store,
        load: () async => (
          counts: await store.syncCounts(),
          checked: await store.checkedAt(),
        ),
        builder: (context, snapshot) {
          final counts = snapshot.data?.counts;
          // The sign-in is checked before the exchange begins.
          final state = _busy && SyncState.connected(runtime)
              ? SyncState.synchronizing
              : SyncState.of(runtime, counts);
          final checked = snapshot.data?.checked;
          final detail = switch (state) {
            SyncState.failed => runtime.sync?.status,
            SyncState.offline when (counts?.waiting ?? 0) > 0 =>
              'Your changes are saved here and upload when you reconnect.',
            SyncState.conflict => 'The versions here and in the cloud differ. Nothing is lost until you choose.',
            SyncState.resolving =>
              'Your decision is saved and still has to reach the cloud.',
            _ => null,
          };
          return SurfaceCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                Row(
                  spacing: 12,
                  children: [
                    IconTile(
                      state.icon,
                      size: 44,
                      iconSize: 22,
                      tone: state.tone,
                    ),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(state.label, style: t.titleLarge),
                            // Always there, so that the page does not jump.
                            Text(
                              checked == null
                                  ? 'Not checked with the cloud yet'
                                  : 'Last synchronized · ${momentOf(context, checked)}',
                              style: quiet,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (detail != null) Text(detail, style: quiet),
                if (counts != null)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Pill(
                        'Waiting to upload · ${counts.waiting}',
                        tone: counts.waiting == 0 ? Tone.neutral : Tone.info,
                      ),
                      if (counts.resolving > 0)
                        Pill(
                          'Resolutions pending · ${counts.resolving}',
                          tone: Tone.info,
                        ),
                      Pill(
                        'Conflicts · ${counts.blocked}',
                        tone: counts.blocked == 0 ? Tone.neutral : Tone.warning,
                      ),
                    ],
                  ),
                if ((counts?.blocked ?? 0) > 0)
                  ActionButton(
                    'Review conflicts',
                    _conflicts,
                    kind: ActionKind.outlined,
                  ),
                ActionButton(
                  'Sync now',
                  _syncNow,
                  icon: Icons.sync,
                  loading: _busy,
                ),
              ],
            ),
          );
        },
      ),
      const Padding(
        padding: EdgeInsets.only(top: 8, left: 4),
        child: Caption('Storage'),
      ),
      GroupCard([
        const RowTile(
          icon: Icons.phone_android_outlined,
          title: 'Local storage',
          value: 'Saved on this device',
        ),
        RowTile(
          icon: Icons.cloud_outlined,
          title: 'Cloud synchronization',
          value: SyncState.connected(runtime) ? 'Online' : 'Offline',
        ),
        LiveQuery(
          source: store,
          load: () => Future.wait([store.list('note'), store.list('schedule')]),
          builder: (c, s) {
            final live = s.data?.last.where((r) => r['deleted'] != true);
            return RowTile(
              icon: Icons.bar_chart_outlined,
              title: 'Data summary',
              subtitle: s.hasData
                  ? '${s.data!.first.where((n) => n["trashed_at"] == null).length} notes · ${live!.where((r) => r["type"] == "reminder").length} reminders · ${live.where((r) => r["type"] == "alarm").length} alarms'
                  : s.hasError
                  ? 'Couldn’t count your data'
                  : 'Counting…',
            );
          },
        ),
        RowTile(
          icon: Icons.merge_outlined,
          title: 'Conflict management',
          onTap: _conflicts,
        ),
      ]),
      const InfoBox(
        'Notes and reminders stay available offline. Changes sync when you reconnect.',
      ),
    ], onBack: () => context.pop());
  }
}
