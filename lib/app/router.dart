import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/theme.dart';
import '../core/tokens.dart';
import '../debug/alarm_lab.dart';
import '../debug/gallery.dart';
import '../features/account/deletion_page.dart';
import '../features/appearance/appearance.dart';
import '../features/auth/auth_page.dart';
import '../features/auth/session.dart';
import '../features/dashboard/dashboard.dart';
import '../features/devices/sessions_page.dart';
import '../features/notes/notes_pages.dart';
import '../features/reminders/pages.dart';
import '../features/settings/settings_pages.dart';
import '../features/updates/about_page.dart';
import '../shared/motion.dart';
import '../shared/sub_page.dart';
import '../shared/tab_pages.dart';
import 'account_runtime.dart';
import 'destinations.dart';
import 'missing_page.dart';
import 'shell.dart';

/// Speaks up only when the answer of the redirect below can change.
///
/// Every refresh makes the router read its last reported address again. After a
/// system Back that address is one frame old, so a routine session check in
/// that frame brought the closed page's address back: the main page was on
/// screen, with the bar still hidden for the page that was gone.
class _Gate extends ChangeNotifier {
  _Gate(this.session, this.runtime, this.intro) {
    _last = _state;
    _sources.addListener(_check);
  }
  final SessionController session;
  final AccountRuntime? runtime;
  final ValueNotifier<bool> intro;
  late final _sources = Listenable.merge([session, runtime, intro]);
  late Object _last;

  Object get _state => (
    session.phase,
    session.signedIn,
    runtime?.deleting,
    runtime?.opening,
    intro.value,
  );

  void _check() {
    if (_state == _last) return;
    _last = _state;
    notifyListeners();
  }

  @override
  void dispose() {
    _sources.removeListener(_check);
    super.dispose();
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final session = ref.watch(sessionProvider);
  final runtime = ref.watch(accountRuntimeProvider);
  // Startup computation proceeds immediately. Only a cold signed-out reveal
  // shares the short logo timeline. Never delay callbacks or an admitted user.
  final intro = ValueNotifier(
    runtime != null &&
        session.phase == SessionPhase.starting &&
        !WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations,
  );
  final timer = intro.value
      ? Timer(Motion.logo, () => intro.value = false)
      : null;
  final gate = _Gate(session, runtime, intro);
  ref.onDispose(() {
    timer?.cancel();
    gate.dispose();
    intro.dispose();
  });
  final router = GoRouter(
    initialLocation: '/',
    refreshListenable: gate,
    redirect: (context, state) {
      final path = state.uri.path;
      if (runtime?.deleting == true) {
        return path == '/account-deletion' ? null : '/account-deletion';
      }
      if (path == '/account-deletion') return '/auth/welcome';
      if (kDebugMode && (path == '/gallery' || path == '/alarm-lab')) {
        return null;
      }
      if (path == '/auth/callback') return null;
      if (session.phase == SessionPhase.starting ||
          (intro.value &&
              session.phase == SessionPhase.signedOut &&
              (path == '/' || path == '/auth/splash'))) {
        return path == '/auth/splash' ? null : '/auth/splash';
      }
      if (session.phase == SessionPhase.verify) {
        return path == '/auth/verify' ? null : '/auth/verify';
      }
      if (session.phase == SessionPhase.recover) {
        return path == '/auth/recover' ? null : '/auth/recover';
      }
      if (session.phase == SessionPhase.reset) {
        return path == '/auth/reset' ? null : '/auth/reset';
      }
      if (session.signedIn) {
        // The page of the sign-in stays, with its progress, until the workspace
        // can be drawn completely.
        if (runtime?.opening ?? false) {
          if (path == '/') return '/auth/splash';
          if (path.startsWith('/auth/')) return null;
        }
        if (path == '/auth/verify') return '/auth/setup';
        return path == '/' ||
                (path.startsWith('/auth/') && path != '/auth/setup')
            ? '/home'
            : null;
      }
      return const [
            '/auth/welcome',
            '/auth/login',
            '/auth/register',
            '/auth/forgot',
          ].contains(path)
          ? null
          : session.entry;
    },
    errorBuilder: (context, state) => const MissingPage(),
    routes: [
      GoRoute(
        path: '/account-deletion',
        builder: (_, _) => DeletionPage(runtime!),
      ),
      GoRoute(
        path: '/',
        builder: (_, _) => const AuthenticationPage(AuthView.splash),
      ),
      for (final view in AuthView.values)
        GoRoute(
          path: '/auth/${view.name}',
          pageBuilder: (ctx, state) => CustomTransitionPage(
            key: state.pageKey,
            transitionDuration: Motion.of(
              ctx,
              view == AuthView.welcome ? Motion.through : Motion.auth,
            ),
            reverseTransitionDuration: Motion.of(ctx, Motion.auth),
            // The page before stays opaque below, so what both pages share does
            // not move or change its brightness. AuthSurface moves the rest.
            transitionsBuilder: (context, animation, _, child) =>
                MediaQuery.disableAnimationsOf(context)
                ? child
                : FadeTransition(
                    opacity: animation.drive(
                      CurveTween(curve: Curves.easeOutCubic),
                    ),
                    child: child,
                  ),
            child: _AuthLook(
              // The setup belongs to the account, and the start to the one that
              // was open last.
              own: view == AuthView.setup || view == AuthView.splash,
              child: AuthenticationPage(
                view,
                callback: view == AuthView.callback ? state.uri : null,
              ),
            ),
          ),
        ),
      if (kDebugMode)
        GoRoute(path: '/alarm-lab', builder: (_, _) => const AlarmLab()),
      if (kDebugMode)
        GoRoute(path: '/gallery', builder: (_, _) => const Gallery()),
      StatefulShellRoute(
        navigatorContainerBuilder: (_, _, branches) => BranchPages(branches),
        pageBuilder: (context, state, shell) => CustomTransitionPage<void>(
          key: state.pageKey,
          transitionDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : Motion.page,
          transitionsBuilder: (c, a, _, child) =>
              MediaQuery.disableAnimationsOf(c)
              ? child
              : FadeTransition(opacity: a, child: child),
          child: _Workspace(
            runtime,
            child: DayoraShell(
              shell,
              uri: state.uri,
              fullScreen:
                  state.uri.path.startsWith('/notes/') ||
                  state.uri.path.contains('/edit/') ||
                  (state.uri.path.startsWith('/settings/') &&
                      !const [
                        '/settings/preferences',
                        '/settings/permissions',
                      ].contains(state.uri.path)) ||
                  state.uri.path.endsWith('/new') ||
                  state.uri.path.endsWith('/activity'),
            ),
          ),
        ),
        branches: [
          for (final destination in Destination.values)
            StatefulShellBranch(
              // A swipe can show the next page before it is opened.
              preload: true,
              routes: [
                GoRoute(
                  path: destination.path,
                  pageBuilder: (_, state) => NoTransitionPage(
                    key: state.pageKey,
                    child: switch (destination) {
                      Destination.home => const AccountHome(),
                      Destination.notes => ScopedPage(
                        'Notes',
                        (store) => NotesLibrary(
                          store,
                          initialLabel: state.uri.queryParameters['label'],
                        ),
                      ),
                      Destination.settings => const AccountSettings(),
                      Destination.reminders => const ScopedPage(
                        'Reminders',
                        ScheduleHub.new,
                      ),
                    },
                  ),
                  routes: [
                    // The same page from both places, so Back returns to the
                    // one it was opened from.
                    if (destination == Destination.home ||
                        destination == Destination.reminders)
                      GoRoute(
                        path: 'activity',
                        pageBuilder: (_, state) => _subPage(
                          state,
                          ScopedPage(
                            'Reminder activity',
                            (store) => ReminderActivity(
                              store,
                              base: destination.path,
                              show: state.uri.queryParameters['show'],
                            ),
                          ),
                        ),
                        routes: [
                          GoRoute(
                            path: 'edit/:id',
                            pageBuilder: (c, state) => _sheetPage(
                              c,
                              state,
                              ScopedPage(
                                'Schedule',
                                (store) => EditSchedule(
                                  store,
                                  state.pathParameters['id']!,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    if (destination == Destination.notes) ...[
                      GoRoute(
                        path: 'edit/:id',
                        pageBuilder: (c, state) => _notePage(
                          c,
                          state,
                          ScopedPage(
                            'Note',
                            (store) => NoteEditor(
                              store,
                              state.pathParameters['id']!,
                              draft: state.uri.queryParameters['new'],
                              key: ValueKey(state.pathParameters['id']),
                            ),
                          ),
                        ),
                      ),
                      GoRoute(
                        path: 'archive',
                        pageBuilder: (c, state) => _collectionPage(
                          c,
                          state,
                          ScopedPage(
                            'Archive',
                            (store) => NotesLibrary(store, section: 'archived'),
                          ),
                        ),
                      ),
                      GoRoute(
                        path: 'trash',
                        pageBuilder: (c, state) => _collectionPage(
                          c,
                          state,
                          ScopedPage(
                            'Deleted',
                            (store) => NotesLibrary(store, section: 'trash'),
                          ),
                        ),
                      ),
                      GoRoute(
                        path: 'labels',
                        pageBuilder: (c, state) => _collectionPage(
                          c,
                          state,
                          ScopedPage(
                            'Edit labels',
                            (store) => LabelsPage(
                              store,
                              create: state.uri.queryParameters['new'] == '1',
                            ),
                          ),
                        ),
                      ),
                      GoRoute(
                        path: 'conflicts',
                        pageBuilder: (_, state) => _subPage(
                          state,
                          const ScopedPage('Conflicts', ConflictsPage.new),
                        ),
                      ),
                    ],
                    if (destination == Destination.settings)
                      for (final section in [
                        'profile',
                        'devices',
                        'sync',
                        'permissions',
                        'preferences',
                      ])
                        GoRoute(
                          path: section,
                          pageBuilder: (_, state) => _subPage(
                            state,
                            AccountSettings(section: section),
                          ),
                          routes: [
                            // Back returns to Synchronization, not to Notes.
                            if (section == 'sync')
                              GoRoute(
                                path: 'conflicts',
                                pageBuilder: (_, state) => _subPage(
                                  state,
                                  const ScopedPage(
                                    'Conflicts',
                                    ConflictsPage.new,
                                  ),
                                ),
                              ),
                            if (section == 'profile')
                              GoRoute(
                                path: 'sessions',
                                pageBuilder: (_, state) => _subPage(
                                  state,
                                  ScopedPage(
                                    'Active sessions',
                                    (store) => SessionsPage(runtime!, store),
                                  ),
                                ),
                              ),
                          ],
                        ),
                    if (destination == Destination.settings)
                      GoRoute(
                        path: 'about',
                        pageBuilder: (_, state) => _subPage(
                          state,
                          ScopedPage('About Dayora', (_) => const AboutPage()),
                        ),
                      ),
                    if (destination == Destination.settings)
                      GoRoute(
                        path: 'appearance',
                        pageBuilder: (_, state) => _subPage(
                          state,
                          const AccountSettings(appearanceOnly: true),
                        ),
                      ),
                    if (destination == Destination.reminders) ...[
                      GoRoute(
                        path: 'new',
                        pageBuilder: (c, state) => _sheetPage(
                          c,
                          state,
                          ScopedPage(
                            'New reminder',
                            (store) => CreateSchedule(store, false),
                          ),
                        ),
                      ),
                      GoRoute(
                        path: 'alarm/new',
                        pageBuilder: (c, state) => _sheetPage(
                          c,
                          state,
                          ScopedPage(
                            'Set an Alarm',
                            (store) => CreateSchedule(store, true),
                          ),
                        ),
                      ),
                      GoRoute(
                        path: 'edit/:id',
                        pageBuilder: (c, state) => _sheetPage(
                          c,
                          state,
                          ScopedPage(
                            'Schedule',
                            (store) => EditSchedule(
                              store,
                              state.pathParameters['id']!,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

/// Signed-out pages follow the system. They keep that look while a workspace
/// with its own theme opens over them.
class _AuthLook extends StatelessWidget {
  const _AuthLook({required this.own, required this.child});
  final bool own;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = Appearance.system.resolve(
      MediaQuery.platformBrightnessOf(context),
    );
    return Theme(
      data: own || context.palette == look
          ? Theme.of(context)
          : dayoraTheme(look),
      child: child,
    );
  }
}

/// A closed account leaves an empty page, without its navigation, below the
/// page that takes over. The page keeps its colour, although the theme already
/// is that of a signed-out app.
class _Workspace extends StatefulWidget {
  const _Workspace(this.runtime, {required this.child});
  final AccountRuntime? runtime;
  final Widget child;

  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> {
  Color? _page;

  @override
  Widget build(BuildContext context) {
    final runtime = widget.runtime;
    if (runtime == null) return widget.child;
    final page = Theme.of(context).scaffoldBackgroundColor;
    return ListenableBuilder(
      listenable: runtime,
      builder: (context, child) {
        if (runtime.store == null &&
            (runtime.deleting || !runtime.session.signedIn)) {
          return ColoredBox(
            color: _page ?? page,
            child: const SizedBox.expand(),
          );
        }
        _page = page;
        return child!;
      },
      child: widget.child,
    );
  }
}

/// Opens a page from a notification. An open dialog, menu or sheet belongs to
/// the page that is left, so it closes first.
Future<void> openFromOutside(GoRouter router, String location) async {
  router.routerDelegate.navigatorKey.currentState?.popUntil(
    (route) => route.settings is Page,
  );
  // Whoever waited for its answer goes on first, and may close a page too. A
  // destination only remembers a page as closed after it was drawn without it.
  await WidgetsBinding.instance.endOfFrame;
  router.go(location);
}

Page<void> _subPage(GoRouterState state, Widget child) =>
    SubPage(key: state.pageKey, name: state.path, child: child);

/// The editor grows out of the card that opened it.
Page<void> _notePage(BuildContext context, GoRouterState state, Widget child) {
  final still = MediaQuery.disableAnimationsOf(context);
  return OwnMotionPage(
    key: state.pageKey,
    transitionDuration: still ? Duration.zero : Motion.open,
    reverseTransitionDuration: still ? Duration.zero : Motion.page,
    transitionsBuilder: (_, animation, secondary, child) => ContainerOpen(
      id: state.pathParameters['id']!,
      animation: animation,
      secondary: secondary,
      child: child,
    ),
    child: child,
  );
}

/// Archive, Deleted and labels replace the library with a fade through.
Page<void> _collectionPage(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  final still = MediaQuery.disableAnimationsOf(context);
  return CustomTransitionPage(
    key: state.pageKey,
    transitionDuration: still ? Duration.zero : Motion.through,
    reverseTransitionDuration: still ? Duration.zero : Motion.navigation,
    transitionsBuilder: fadeThroughPage,
    child: child,
  );
}

/// Keeps the page beneath visible. The child draws and moves the sheet.
Page<void> _sheetPage(BuildContext context, GoRouterState state, Widget child) {
  final still = MediaQuery.disableAnimationsOf(context);
  return CustomTransitionPage(
    key: state.pageKey,
    opaque: false,
    transitionDuration: still ? Duration.zero : Motion.sheet,
    reverseTransitionDuration: still ? Duration.zero : Motion.dismiss,
    transitionsBuilder: (_, _, _, child) => child,
    child: child,
  );
}
