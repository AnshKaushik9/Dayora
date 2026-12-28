import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';
import 'motion.dart';

/// One choice in a [showFloatingMenu].
typedef MenuChoice<T> = ({T value, String label, IconData? icon});

/// Compact menu that grows out of the control owning [anchor] and shrinks back
/// into it. It opens below controls in the upper half of the screen and above
/// the others. A given [selected] shows a check beside that choice.
Future<T?> showFloatingMenu<T extends Object>(
  BuildContext anchor, {
  required String label,
  required List<MenuChoice<T>> choices,
  bool heading = false,
  T? selected,
  double inset = 0,
}) {
  final navigator = Navigator.of(anchor, rootNavigator: true);
  final box = anchor.findRenderObject()! as RenderBox;
  final origin = box.localToGlobal(
    Offset.zero,
    ancestor: navigator.context.findRenderObject(),
  );
  return navigator.push(
    _MenuRoute<T>(
      origin: Rect.fromLTRB(
        origin.dx,
        origin.dy,
        origin.dx + box.size.width - inset,
        origin.dy + box.size.height,
      ),
      label: label,
      heading: heading,
      choices: choices,
      selected: selected,
      still: MediaQuery.disableAnimationsOf(anchor),
      themes: InheritedTheme.capture(from: anchor, to: navigator.context),
    ),
  );
}

class _MenuRoute<T extends Object> extends PopupRoute<T> {
  _MenuRoute({
    required this.origin,
    required this.label,
    required this.heading,
    required this.choices,
    required this.selected,
    required this.still,
    required this.themes,
  });
  final Rect origin;
  final String label;
  final bool heading, still;
  final List<MenuChoice<T>> choices;
  final T? selected;
  final CapturedThemes themes;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Close menu';
  @override
  Duration get transitionDuration => still ? Duration.zero : Motion.modal;
  @override
  Duration get reverseTransitionDuration =>
      still ? Duration.zero : Motion.toggle;

  void _pick(T value) {
    if (isCurrent) navigator!.pop(value);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
  ) {
    final media = MediaQuery.of(context);
    final below = origin.center.dy < media.size.height / 2;
    final right = origin.center.dx > media.size.width / 2;
    final curve = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return themes.wrap(
      CustomSingleChildLayout(
        delegate: _Beside(origin, media.padding, below: below, right: right),
        child: Arriving(
          child: AnimatedBuilder(
            animation: curve,
            child: _panel(),
            builder: (context, child) => Opacity(
              opacity: curve.value.clamp(0, 1),
              child: Transform.scale(
                scale: .92 + .08 * curve.value,
                alignment: Alignment(right ? 1 : -1, below ? -1 : 1),
                child: _Surface(
                  child: ClipRect(
                    child: Align(
                      alignment: below
                          ? Alignment.topCenter
                          : Alignment.bottomCenter,
                      widthFactor: 1,
                      heightFactor: curve.value.clamp(0, 1),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel() => Builder(
    builder: (context) {
      final p = context.palette, t = Theme.of(context).textTheme;
      return Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: label,
        child: IntrinsicWidth(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 148),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (heading)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                      child: Text(
                        label,
                        style: t.titleSmall!.copyWith(color: p.body),
                      ),
                    ),
                  for (final choice in choices)
                    Semantics(
                      button: true,
                      selected: selected == null
                          ? null
                          : choice.value == selected,
                      child: InkWell(
                        onTap: () => _pick(choice.value),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Row(
                              spacing: 14,
                              children: [
                                if (choice.icon != null)
                                  Icon(choice.icon, size: 22, color: p.action),
                                Expanded(
                                  child: Text(
                                    choice.label,
                                    style: t.titleMedium,
                                  ),
                                ),
                                if (selected != null)
                                  Icon(
                                    Icons.check,
                                    size: 20,
                                    color: choice.value == selected
                                        ? p.action
                                        : Colors.transparent,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _Surface extends StatelessWidget {
  const _Surface({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.elevated,
      elevation: 6,
      shadowColor: Colors.black54,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: Space.card,
        side: BorderSide(color: p.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Keeps the menu beside its control and inside the screen.
class _Beside extends SingleChildLayoutDelegate {
  const _Beside(
    this.origin,
    this.padding, {
    required this.below,
    required this.right,
  });
  final Rect origin;
  final EdgeInsets padding;
  final bool below, right;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints box) => BoxConstraints(
    maxWidth: max(0, min(320, box.maxWidth - 2 * _margin)),
    maxHeight: max(
      0,
      below
          ? box.maxHeight - origin.bottom - padding.bottom - 2 * _margin
          : origin.top - padding.top - 2 * _margin,
    ),
  );

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    (right ? origin.right - child.width : origin.left).clamp(
      _margin,
      max(_margin, size.width - child.width - _margin),
    ),
    below ? origin.bottom + _margin : origin.top - _margin - child.height,
  );

  @override
  bool shouldRelayout(_Beside old) =>
      old.origin != origin || old.padding != padding;
}
