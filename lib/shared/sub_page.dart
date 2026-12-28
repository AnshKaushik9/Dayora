import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Takes Android's back gesture only while nothing is in front of the page.
///
/// Flutter offers a back gesture to the pages of all destinations, also to the
/// hidden ones and to a page below a dialog. Each of them closed. A hidden page
/// closed unnoticed while the router still counted on it: its destination then
/// opened with the main page, but without the bottom bar. A page that declines
/// makes Flutter treat the gesture as the Back button, which reaches the right
/// one.
mixin _InFront<T> on PageRoute<T> {
  @override
  bool get popGestureEnabled => super.popGestureEnabled && _inFront;

  /// Another page can open while the finger is still down, for example from a
  /// notification. This one then stays open behind it.
  @override
  void handleCommitBackGesture() => _inFront
      ? super.handleCommitBackGesture()
      : super.handleCancelBackGesture();

  bool get _inFront {
    final own = navigator!.context;
    // Hidden destinations have their animations switched off.
    if (!TickerMode.getValuesNotifier(own).value.enabled) return false;
    // A swipe shows two destinations. Until it arrives the first one is open.
    final root = Navigator.of(own, rootNavigator: true);
    final match = GoRouter.of(own)
        .routerDelegate
        .currentConfiguration
        .matches
        .lastOrNull;
    final open = match is ShellRouteMatch
        ? match.navigatorKey.currentState
        : root;
    if (navigator != open) return false;
    Route<Object?>? top;
    root.popUntil((route) {
      top = route;
      return true;
    });
    // Dialogs, menus and sheets lie above the pages of the app.
    return top?.settings is Page;
  }
}

/// A page behind a main page. It slides in and follows Android's back gesture.
class SubPage extends MaterialPage<void> {
  const SubPage({required super.child, super.key, super.name});

  @override
  Route<void> createRoute(BuildContext context) => _SubPageRoute(this);
}

class _SubPageRoute extends PageRoute<void>
    with MaterialRouteTransitionMixin<void>, _InFront<void> {
  _SubPageRoute(SubPage page) : super(settings: page);

  SubPage get _page => settings as SubPage;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  bool get maintainState => _page.maintainState;
}

/// Like [SubPage], for a page with its own transition.
class OwnMotionPage extends CustomTransitionPage<void> {
  const OwnMotionPage({
    required super.child,
    required super.transitionsBuilder,
    super.transitionDuration,
    super.reverseTransitionDuration,
    super.key,
  });

  @override
  Route<void> createRoute(BuildContext context) => _OwnMotionRoute(this);
}

class _OwnMotionRoute extends PageRoute<void> with _InFront<void> {
  _OwnMotionRoute(OwnMotionPage page) : super(settings: page);

  OwnMotionPage get _page => settings as OwnMotionPage;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => _page.transitionDuration;
  @override
  Duration get reverseTransitionDuration => _page.reverseTransitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _page.child,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _page.transitionsBuilder(context, animation, secondaryAnimation, child);
}

/// Like [SubPage], for a page that is opened to return an answer.
class SubPageRoute<T> extends MaterialPageRoute<T> with _InFront<T> {
  SubPageRoute({required super.builder});
}
