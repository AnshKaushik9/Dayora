import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/account_runtime.dart';
import '../../app/refresh.dart';
import '../../core/failures.dart';
import '../../core/palette.dart';
import '../../core/tokens.dart';
import '../../shared/controls.dart';
import '../../shared/duration_sheet.dart';
import '../../shared/layout.dart';
import '../../shared/legal_notice.dart';
import '../../shared/live.dart';
import '../../shared/motion.dart';
import '../../shared/prompt.dart';
import '../../shared/surface.dart';
import '../account/data_export.dart';
import '../account/profile.dart';
import '../appearance/appearance.dart';
import '../appearance/theme_picker.dart';
import '../devices/devices_page.dart';
import '../notes/account_store.dart';
import '../notes/notes_pages.dart';
import '../reminders/schedules.dart';
import '../synchronization/sync_page.dart';
import '../updates/about_page.dart';

const appearanceKeys = [
  'follow_system',
  'system_light',
  'system_dark',
  'raspberry_mint',
  'laser_lemon_night_shift',
  'indigo_mango',
];

class _AlarmLevel extends StatefulWidget {
  const _AlarmLevel();
  @override
  State<_AlarmLevel> createState() => _AlarmLevelState();
}

class _AlarmLevelState extends State<_AlarmLevel> with WidgetsBindingObserver {
  late Future<Document> read;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    read = nativeSchedule('info');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => read = nativeSchedule('info'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: read,
    builder: (c, s) {
      final level = s.data?['volume'], max = s.data?['maximum'];
      return RowTile(
        icon: Icons.volume_up_outlined,
        title: 'Alarm volume',
        subtitle: 'Open device sound settings',
        trailing: Pill(
          level is int && max is int && max > 0
              ? '${(level * 100 / max).round()}%'
              : 'Unavailable',
        ),
        onTap: () async {
          if (!await openSoundSettings() && c.mounted) {
            showNotice(
              ScaffoldMessenger.of(c),
              'Couldn’t open the sound settings. Open Android settings and choose Sound.',
            );
          }
        },
      );
    },
  );
}

String changes(int count) => count == 1 ? '1 change' : '$count changes';

class _PermissionSettings extends StatefulWidget {
  const _PermissionSettings();

  @override
  State<_PermissionSettings> createState() => _PermissionSettingsState();
}

class _PermissionSettingsState extends State<_PermissionSettings>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('dayora/private_storage');
  static const _unread =
      'Couldn’t read the permission status. Check it in Android settings.';
  Map<String, bool> _status = {};
  String? _problem, _failed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final status = await _channel.invokeMapMethod<String, bool>(
        'onboardingPermissions',
      );
      if (mounted) {
        setState(() {
          _status = status ?? {};
          _problem = status == null ? _unread : null;
          _failed = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _problem = _unread);
    }
  }

  /// Whether this Android version has a settings page for the permission.
  bool _managed(String permission) => _status['${permission}Settings'] != false;

  Future<void> _open(String permission) async {
    var opened = false;
    try {
      opened =
          await _channel.invokeMethod<bool>('openOnboardingPermission', {
            'permission': permission,
          }) ??
          false;
    } catch (_) {
      // Said on the card, as when no settings page opens.
    }
    if (mounted) setState(() => _failed = opened ? null : permission);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    return Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_problem case final problem?)
          Text(problem, style: t.bodyMedium!.copyWith(color: p.body)),
        for (final (key, title, icon, detail) in const [
          (
            'notifications',
            'Notifications',
            Icons.notifications_none,
            'Show reminders and alarm controls.',
          ),
          (
            'exact',
            'Exact alarms',
            Icons.alarm,
            'Schedule reminders and alarms at the selected time.',
          ),
          (
            'fullscreen',
            'Full-screen alarms',
            Icons.smartphone,
            'Show the alarm screen when your phone is locked.',
          ),
        ])
          SurfaceCard(
            onTap: _managed(key) ? () => _open(key) : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 12,
                    children: [
                      IconTile(
                        icon,
                        tone: _status[key] == false ? Tone.warning : Tone.info,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(title, style: t.titleMedium),
                                Pill(
                                  switch (_status[key]) {
                                    true when !_managed(key) => 'Not required',
                                    true => 'Allowed',
                                    false => 'Needs access',
                                    null => 'Unknown',
                                  },
                                  tone: switch (_status[key]) {
                                    true => Tone.success,
                                    false => Tone.warning,
                                    null => Tone.neutral,
                                  },
                                ),
                              ],
                            ),
                            Text(
                              detail,
                              style: t.bodyMedium!.copyWith(color: p.body),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 1, color: p.divider),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: !_managed(key)
                      ? Text(
                          'This Android version needs no separate permission or setting for ${title.toLowerCase()}.',
                          style: t.bodyMedium!.copyWith(color: p.body),
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          spacing: 6,
                          children: [
                            Flexible(
                              child: Text(
                                'Manage in Android settings',
                                style: t.bodyMedium!.copyWith(
                                  color: p.focus,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Icon(Icons.open_in_new, size: 16, color: p.focus),
                          ],
                        ),
                ),
                if (_failed == key)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        'Couldn’t open this permission. Open Android settings, then Apps and Dayora.',
                        style: t.bodyMedium!.copyWith(color: p.error),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class AccountSettings extends ConsumerWidget {
  const AccountSettings({
    this.appearanceOnly = false,
    this.section = '',
    super.key,
  });
  final String section;
  final bool appearanceOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScopedPage(
    appearanceOnly ? 'Appearance' : 'Settings',
    (store) =>
        _SettingsBody(store, appearanceOnly: appearanceOnly, section: section),
  );
}

class _SettingsBody extends ConsumerWidget {
  const _SettingsBody(
    this.store, {
    required this.appearanceOnly,
    required this.section,
  });
  final String section;
  final AccountStore store;
  final bool appearanceOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = ref.watch(accountRuntimeProvider)!;
    final appearance = ref.watch(appearanceProvider);
    if (appearanceOnly) {
      return ThemePicker(appearance.index, (index) async {
        final key = appearanceKeys[index];
        ref.read(appearanceProvider.notifier).select(Appearance.values[index]);
        await store.edit(
          const NoteKey('preferences', ''),
          'preferences.update',
          {'appearance': key},
          {'appearance': key},
        );
      });
    }
    final p = context.palette, t = Theme.of(context).textTheme;
    Future<void> export() async {
      final format = await showDayDialog<ExportFormat>(
        context,
        (dialog) => DayDialog(
          title: 'Export data',
          content: const Text(
            'Includes data on this device, including Trash and unsynced changes.',
          ),
          actions: [
            QuietButton('Cancel', () => Navigator.pop(dialog)),
            ActionButton(
              'Markdown',
              () => Navigator.pop(dialog, ExportFormat.markdown),
              kind: ActionKind.text,
            ),
            ActionButton(
              'JSON',
              () => Navigator.pop(dialog, ExportFormat.json),
              kind: ActionKind.text,
            ),
          ],
        ),
      );
      if (format == null || !context.mounted || !store.active) return;
      try {
        final saved = await saveAccountExport(
          store,
          format,
          confirmShare: () async {
            if (!context.mounted || !store.active) return false;
            return await showDayDialog<bool>(
                  context,
                  (dialog) => DayDialog(
                    title: 'Export saved',
                    content: const Text(
                      'Share this file only with someone you trust. It includes private data and Trash.',
                    ),
                    actions: [
                      QuietButton('Done', () => Navigator.pop(dialog, false)),
                      ActionButton(
                        'Share file',
                        () => Navigator.pop(dialog, true),
                      ),
                    ],
                  ),
                ) ??
                false;
          },
        );
        if (saved && context.mounted && store.active) {
          showNotice(ScaffoldMessenger.of(context), 'Export saved');
        }
      } catch (error) {
        reportFailure('export', error);
        if (context.mounted && store.active) {
          showNotice(ScaffoldMessenger.of(context), exportProblem(error));
        }
      }
    }

    // Settings arrives like the other main pages. Its subpages slide in whole.
    Widget group(List<Widget> rows) =>
        Reveal(order: 1, play: section.isEmpty, child: GroupCard(rows));
    Widget link(
      String label,
      IconData icon,
      VoidCallback open, [
      String? sub,
    ]) => RowTile(
      title: label,
      icon: icon,
      iconColor: p.action,
      subtitle: sub,
      onTap: open,
    );
    Widget caption(String label) => Padding(
      padding: const EdgeInsets.only(top: 8, left: 4),
      child: Caption(label),
    );
    final person = ref.watch(profileProvider);
    final Widget profile = Builder(
      builder: (c) {
        final account = section.isNotEmpty;
        final face = account ? 80.0 : 72.0;
        return SurfaceCard(
          shadow: softShadow(6, 24, .06, const Color(0xff191c1e)),
          child: Column(
            children: [
              SizedBox(
                height: 84 + face / 2,
                child: Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: 88,
                      child: CustomPaint(painter: _Banner(p)),
                    ),
                    Positioned(
                      bottom: 0,
                      child: SizedBox.square(
                        dimension: face,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: p.selected,
                            border: Border.all(color: p.surface, width: 4),
                          ),
                          child: Center(
                            child: MediaQuery.withNoTextScaling(
                              child: person.initials == null
                                  ? Icon(
                                      Icons.person_outline,
                                      size: 32,
                                      color: p.focus,
                                    )
                                  : Text(
                                      person.initials!,
                                      style: t.headlineSmall!
                                          .sized(22, 28, FontWeight.w700)
                                          .copyWith(color: p.focus),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      right: 12,
                      child: Pill(
                        'Signed in',
                        icon: Icons.check_circle_outline,
                        ink: p.bannerInk,
                        fill: p.bannerInk.withValues(alpha: .14),
                        edge: p.bannerInk.withValues(alpha: .28),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                child: Text(
                  person.label,
                  textAlign: TextAlign.center,
                  style: account
                      ? t.headlineSmall!.sized(22, 28, FontWeight.w700)
                      : t.titleLarge!.sized(17, 24, FontWeight.w700),
                ),
              ),
              if (runtime.email != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    runtime.email!,
                    textAlign: TextAlign.center,
                    style: t.bodyMedium!.copyWith(color: p.body),
                  ),
                ),
              if (account)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: ActionButton(
                    'Edit display name',
                    () => _editProfile(context, runtime),
                    kind: ActionKind.tonal,
                    icon: Icons.edit_outlined,
                    pill: true,
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () => context.go('/settings/profile'),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                            decoration: BoxDecoration(
                              color: p.selected,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Manage account',
                                  style: t.labelMedium!.copyWith(
                                    color: p.focus,
                                    letterSpacing: 0,
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right,
                                  size: 16,
                                  color: p.focus,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (section == 'profile') {
      return DayPage('Profile and account', [
        profile,
        caption('Account security'),
        group([
          link(
            'Reset password',
            Icons.lock_outline,
            () => _resetPassword(context, runtime),
            'Get instructions by email',
          ),
          link(
            'Active sessions',
            Icons.devices_outlined,
            () => context.go('/settings/profile/sessions'),
            'Devices signed in to your account',
          ),
          if (runtime.googleState case final google?)
            RowTile(
              icon: Icons.account_circle_outlined,
              title: 'Google account',
              subtitle: google,
            ),
        ]),
        caption('Your data'),
        group([
          link(
            'Export your notes and reminders',
            Icons.upload_outlined,
            export,
            'JSON or Markdown',
          ),
        ]),
        caption('Account actions'),
        // The warning about unsynced changes is read before it is needed, so
        // that a tap opens the dialog at once.
        LiveQuery(
          source: store,
          load: _unsynced,
          builder: (context, unsynced) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.md,
            children: [
              for (final switching in [true, false])
                ActionButton(
                  switching ? 'Switch account' : 'Sign out',
                  () => _leave(
                    context,
                    runtime,
                    unsynced.data,
                    switching: switching,
                  ),
                  kind: ActionKind.account,
                  icon: switching ? Icons.swap_horiz : Icons.logout,
                ),
              ActionButton(
                'Delete account',
                () => _delete(context, runtime),
                kind: ActionKind.account,
                icon: Icons.delete_outline,
              ),
            ],
          ),
        ),
      ], onBack: () => context.pop());
    }
    if (section == 'sync') {
      return SyncPage(runtime, store);
    }
    if (section == 'devices') {
      return DevicesPage(runtime, store);
    }
    if (section == 'preferences') {
      return DayPage(
        'Alarm preferences',
        [
          LiveQuery(
            source: store,
            load: () => readDeliveryPreferences(store),
            builder: (context, snapshot) {
              final data = snapshot.data ?? <String, Object?>{};
              Future<void> save(String key, Object value) async {
                try {
                  await updateDeliveryPreferences(store, {key: value});
                } catch (_) {
                  if (context.mounted && store.active) {
                    showNotice(
                      ScaffoldMessenger.of(context),
                      'Couldn’t save this setting. Please try again.',
                    );
                  }
                }
              }

              Widget duration(String key, String label, IconData icon) {
                final value = data[key] as int? ?? (key == 'snooze' ? 5 : 0);
                return RowTile(
                  title: label,
                  icon: icon,
                  value: durationLabel(value),
                  onTap: () async {
                    final next = await selectDuration(
                      context,
                      key == 'snooze',
                      value,
                    );
                    if (next != null && store.active) await save(key, next);
                  },
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  const Caption('Sound and vibration', overline: true),
                  group([
                    const _AlarmLevel(),
                    SwitchRow(
                      title: 'Reminder notifications',
                      icon: Icons.notifications_none,
                      value: data['reminders_enabled'] != false,
                      onChanged: (value) => save('reminders_enabled', value),
                    ),
                    SwitchRow(
                      title: 'Vibrate by default',
                      icon: Icons.vibration,
                      value: data['vibrate'] != false,
                      onChanged: (value) => save('vibrate', value),
                    ),
                    RowTile(
                      title: 'Default tone',
                      icon: Icons.music_note_outlined,
                      trailing: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: (MediaQuery.sizeOf(context).width * .42)
                              .clamp(96, 200),
                        ),
                        child: DropdownButton<String>(
                          isExpanded: true,
                          itemHeight: null,
                          selectedItemBuilder: (_) => [
                            for (final label in [
                              'System alarm',
                              'System notification',
                            ])
                              Align(
                                alignment: Alignment.centerRight,
                                child: Text(label, textAlign: TextAlign.end),
                              ),
                          ],
                          value: data['tone'] == 'notification'
                              ? 'notification'
                              : 'alarm',
                          underline: const SizedBox.shrink(),
                          borderRadius: Space.control,
                          dropdownColor: p.elevated,
                          style: t.bodyMedium!.copyWith(color: p.body),
                          onChanged: (value) {
                            if (value != null) save('tone', value);
                          },
                          items: const [
                            DropdownMenuItem(
                              value: 'alarm',
                              child: Text('System alarm'),
                            ),
                            DropdownMenuItem(
                              value: 'notification',
                              child: Text('System notification'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  const Caption('Alarm behaviour', overline: true),
                  group([
                    duration('snooze', 'Default snooze', Icons.snooze),
                    duration('stop', 'Automatic stop', Icons.timer_outlined),
                  ]),
                ],
              );
            },
          ),
          const InfoBox(
            'Automatic stop off keeps an alarm ringing until you stop or snooze it.',
          ),
        ],
        overline: 'Settings',
        onBack: () => context.pop(),
      );
    }
    if (section == 'permissions') {
      return DayPage('Permission management', overline: 'Settings', [
        Text(
          'Review permissions that support reminders and alarms. Changes open Android settings.',
          style: t.bodyMedium!.copyWith(color: p.body),
        ),
        const _PermissionSettings(),
      ], onBack: () => context.pop());
    }
    return DayPage('Settings', [
      profile,
      caption('Personalization'),
      group([
        link(
          'Appearance',
          Icons.palette_outlined,
          () => context.go('/settings/appearance'),
          appearance.palette?.label ?? 'Follow system',
        ),
        link(
          'Alarm preferences',
          Icons.alarm_outlined,
          () => context.go('/settings/preferences'),
        ),
      ]),
      caption('Devices and permissions'),
      group([
        link(
          'Device management',
          Icons.devices_outlined,
          () => context.go('/settings/devices'),
        ),
        link(
          'Permission management',
          Icons.shield_outlined,
          () => context.go('/settings/permissions'),
        ),
      ]),
      caption('Data'),
      group([
        link(
          'Synchronization',
          Icons.sync_outlined,
          () => context.go('/settings/sync'),
          runtime.session.access?.online == true
              ? 'Review sync status'
              : 'Offline · local access',
        ),
        link('Export data', Icons.upload_outlined, export),
      ]),
      caption('Account and support'),
      group([
        link(
          'Profile and account',
          Icons.person_outline,
          () => context.go('/settings/profile'),
        ),
        const AboutRow(),
      ]),
      const SettingsFooter(),
    ], onRefresh: () => refreshWorkspace(context));
  }

  Future<void> _editProfile(
    BuildContext context,
    AccountRuntime runtime,
  ) async {
    final current = await store.read(const NoteKey('profile', ''));
    if (!context.mounted) return;
    final before = (current?['display_name'] as String?)?.trim() ?? '';
    final entered = await askText(
      context,
      title: 'Display name',
      label: 'Name',
      initial: before,
      maxLength: 120,
      submit: (text) async {
        final problem = nameProblem(text);
        if (problem != null || text.trim() == before) return problem;
        try {
          await saveDisplayName(store, text);
          return null;
        } catch (error) {
          reportFailure('display name', error);
          return 'Couldn’t save your name. Please try again.';
        }
      },
    );
    if (entered == null || entered.trim() == before || !context.mounted) return;
    showNotice(
      ScaffoldMessenger.of(context),
      runtime.session.access?.online == true
          ? 'Display name updated'
          : savedOfflineMessage,
    );
  }

  /// What signing out means for changes the server does not have yet.
  Future<String> _unsynced() async {
    final int count;
    try {
      count = await store.outstanding();
    } catch (error) {
      reportFailure('pending changes', error);
      return '\n\nCouldn’t check for unsynced changes. Anything unsynced stays on this device until you sign in to this account again.';
    }
    return switch (count) {
      0 => '',
      1 => '\n\n1 change hasn’t synced yet. It stays on this device and syncs when you sign in to this account again.',
      _ =>
        '\n\n$count changes haven’t synced yet. They stay on this device and sync when you sign in to this account again.',
    };
  }

  Future<void> _leave(
    BuildContext context,
    AccountRuntime runtime,
    String? known, {
    required bool switching,
  }) async {
    final unsynced = known ?? await _unsynced();
    if (!context.mounted || !store.active) return;
    if (await confirmAction(
      context,
      switching ? 'Switch account?' : 'Sign out?',
      '${switching ? 'Sign out of this account and continue with another one.' : 'You’ll need to sign in again to access your workspace.'}$unsynced',
      switching ? 'Switch account' : 'Sign out',
      kind: ActionKind.accountConfirm,
    )) {
      // The account closes at once and the sign-in pages take over.
      await runtime.logout(switching: switching);
    }
  }

  Future<void> _resetPassword(
    BuildContext context,
    AccountRuntime runtime,
  ) async {
    final session = runtime.session;
    final address = runtime.email;
    if (session.access?.online != true || address == null) {
      return showNotice(ScaffoldMessenger.of(context), offlineMessage);
    }
    final unsynced = await _unsynced();
    if (!context.mounted || !store.active) return;
    await askText(
      context,
      title: 'Reset password',
      label: 'Email address',
      initial: address,
      readOnly: true,
      detail:
          'We’ll email you instructions. To keep your workspace private, you’ll be signed out on this device while you choose a new password.$unsynced',
      action: 'Send instructions',
      submit: (_) async {
        // Afterwards the recovery page takes the place of the workspace.
        await session.forgot(address);
        final problem = session.error;
        if (problem != null) session.clear();
        return problem;
      },
    );
  }

  Future<void> _delete(BuildContext context, AccountRuntime runtime) async {
    if (runtime.session.access?.online != true) {
      return showNotice(
        ScaffoldMessenger.of(context),
        'Connect to the internet to delete your account.',
      );
    }
    if (!await confirmAction(
          context,
          'Delete your account?',
          'This permanently deletes your account with all notes, checklists, labels, reminders and alarms, on Dayora and on this device. It can’t be undone. Export your data first if you want to keep a copy.',
          'Continue',
          kind: ActionKind.accountConfirm,
        ) ||
        !context.mounted) {
      return;
    }
    // Once the server has taken the request, the deletion page replaces this
    // one. It never says that the account is gone before that is confirmed.
    await askPassword(
      context,
      google: !runtime.hasPassword,
      action: 'Delete account',
      kind: ActionKind.accountConfirm,
      detail: runtime.hasPassword
          ? 'Enter your password to permanently delete your account and all of its data.'
          : 'Choose your Google account again to permanently delete your Dayora account and all of its data. Your Google account isn’t affected.',
      submit: runtime.deleteAccount,
      failed: 'Couldn’t confirm the deletion request. Please try again.',
    );
  }
}

/// Approved wave banner behind the profile picture.
class _Banner extends CustomPainter {
  const _Banner(this.palette);
  final Palette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas
      ..clipRect(area)
      ..drawRect(
        area,
        Paint()
          ..shader = LinearGradient(
            colors: palette.banner,
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(area),
      )
      ..drawCircle(
        Offset(size.width * .05, size.height * .35),
        88,
        Paint()..color = palette.bannerCircles.$1,
      )
      ..drawCircle(
        Offset(size.width * .78, size.height * 1.05),
        64,
        Paint()..color = palette.bannerCircles.$2,
      );
  }

  @override
  bool shouldRepaint(_Banner old) => old.palette != palette;
}
