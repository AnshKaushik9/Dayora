import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../features/appearance/appearance.dart';
import '../features/auth/session.dart';
import '../features/notes/account_store.dart';
import '../features/reminders/schedules.dart';
import '../features/settings/settings_pages.dart';
import '../features/updates/update_prompt.dart';
import '../features/updates/updater.dart';
import '../shared/day_clock.dart';
import 'account_runtime.dart';
import 'router.dart';

class DayoraApp extends ConsumerStatefulWidget {
  const DayoraApp({super.key});

  @override
  ConsumerState<DayoraApp> createState() => _DayoraAppState();
}

class _DayoraAppState extends ConsumerState<DayoraApp>
    with WidgetsBindingObserver {
  AccountRuntime? _runtime;
  AccountStore? _store;
  late final SessionController _session;
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _runtime = ref.read(accountRuntimeProvider);
    _runtime?.addListener(_observeScope);
    _session = ref.read(sessionProvider)..addListener(_observeSession);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _observeScope();
    });
  }

  void _observeScope() {
    final next = _runtime?.store;
    if (identical(next, _store)) return;
    _store?.removeListener(_readAppearance);
    if (_store != null) _forgetPrevious();
    _store = next;
    _store?.addListener(_readAppearance);
    // Within this frame, so the workspace never shows in another theme first.
    if (next != null) {
      _show(appearanceKeys.indexOf(next.appearance ?? ''));
    }
    _readAppearance();
  }

  /// Signed-out pages follow the system again.
  void _observeSession() {
    if (_session.signedIn || _session.phase == SessionPhase.starting) return;
    _show(-1);
  }

  void _show(int index) {
    final look = index < 0 ? Appearance.system : Appearance.values[index];
    ref.read(appearanceProvider.notifier).select(look);
    unawaited(LastAppearance.save(look));
  }

  /// Messages and decoded pictures belong to the account that just closed.
  void _forgetPrevious() {
    _messenger.currentState?.clearSnackBars();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }

  Future<void> _readAppearance() async {
    final store = _store;
    final schedules = store == null ? null : Schedules.instances[store];
    final open = schedules?.openSchedule;
    if (open != null && store != null && store.active && mounted) {
      schedules!.openSchedule = null;
      unawaited(
        openFromOutside(ref.read(routerProvider), '/reminders/edit/$open'),
      );
    }
    try {
      final value = await store?.read(const NoteKey('preferences', ''));
      if (!mounted || !identical(store, _store)) return;
      final index = appearanceKeys.indexOf(
        value?['appearance'] as String? ?? '',
      );
      if (store != null && index >= 0) _show(index);
    } catch (_) {
      // An older account scope may close while its preference is being read.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_runtime?.resume());
    unawaited(ref.read(updaterProvider).resumed());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _runtime?.removeListener(_observeScope);
    _session.removeListener(_observeSession);
    _store?.removeListener(_readAppearance);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Dayora',
      scaffoldMessengerKey: _messenger,
      builder: (context, child) {
        final dark = Theme.of(context).brightness == Brightness.dark;
        final icons = dark ? Brightness.light : Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            statusBarIconBrightness: icons,
            systemNavigationBarIconBrightness: icons,
          ),
          child: DayClock(
            onNewDay: () {
              final store = _store;
              if (store != null) Schedules.instances[store]?.refresh();
            },
            child: UpdatePrompt(child: child!),
          ),
        );
      },
      debugShowCheckedModeBanner: false,
      theme: dayoraTheme(
        ref
            .watch(appearanceProvider)
            .resolve(MediaQuery.platformBrightnessOf(context)),
      ),
      themeAnimationDuration: Duration.zero,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
