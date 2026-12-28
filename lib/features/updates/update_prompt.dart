import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/account_runtime.dart';
import '../../app/router.dart';
import '../../shared/surface.dart';
import 'update_view.dart';
import 'updater.dart';

/// Opens the update dialog by itself when a new version was found.
///
/// Only over Home or Settings at rest: never over another dialog, a sheet, the
/// keyboard, a note, a page of the sign-in or a ringing alarm. Until then the
/// offer waits, and the About page shows it all the same.
class UpdatePrompt extends ConsumerStatefulWidget {
  const UpdatePrompt({required this.child, super.key});
  final Widget child;

  @override
  ConsumerState<UpdatePrompt> createState() => _UpdatePromptState();
}

class _UpdatePromptState extends ConsumerState<UpdatePrompt> {
  late final Updater _updater;
  late final GoRouter _router;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _updater = ref.read(updaterProvider)..addListener(_look);
    _router = ref.read(routerProvider);
    _router.routerDelegate.addListener(_look);
  }

  @override
  void dispose() {
    _updater.removeListener(_look);
    _router.routerDelegate.removeListener(_look);
    super.dispose();
  }

  Future<void> _look() async {
    if (_asking || !_updater.announces) return;
    _asking = true;
    try {
      // The page that was just opened arrives first.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted || !_updater.announces || await _updater.ringing()) return;
      final context = _quietPage();
      if (context == null || !context.mounted) return;
      // Recorded before it is seen, so that it never returns with each start.
      unawaited(_updater.told());
      await showUpdate(context, _updater);
    } finally {
      _asking = false;
    }
  }

  /// The context for the dialog while nothing else has the attention.
  BuildContext? _quietPage() {
    final root = _router.routerDelegate.navigatorKey.currentState;
    final configuration = _router.routerDelegate.currentConfiguration;
    if (root == null ||
        !mounted ||
        !const [
          null,
          AppLifecycleState.resumed,
        ].contains(WidgetsBinding.instance.lifecycleState) ||
        !const ['/home', '/settings'].contains(configuration.uri.path) ||
        ref.read(accountRuntimeProvider)?.store == null ||
        View.of(context).viewInsets.bottom > 0) {
      return null;
    }
    bool rests(NavigatorState navigator) {
      Route<Object?>? top;
      navigator.popUntil((route) {
        top = route;
        return true;
      });
      return top?.settings is Page;
    }

    // Quick create opens above its own destination, everything else above all.
    final inner = switch (configuration.matches.lastOrNull) {
      ShellRouteMatch(:final navigatorKey) => navigatorKey.currentState,
      _ => null,
    };
    return rests(root) && (inner == null || rests(inner)) ? root.context : null;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The update dialog. It follows the updater until it is closed, and a download
/// goes on without it.
Future<void> showUpdate(BuildContext context, Updater updater) =>
    showDayDialog<void>(context, (_) => UpdateDialog(updater));
