import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';
import 'controls.dart';
import 'layout.dart';
import 'motion.dart';

List<BoxShadow> softShadow(
  double y,
  double blur,
  double alpha, [
  Color color = const Color(0xff101828),
]) => [
  BoxShadow(
    color: color.withValues(alpha: alpha),
    blurRadius: blur,
    offset: Offset(0, y),
  ),
];

BoxDecoration tileBox(
  Palette p, {
  Color? fill,
  Color? edge,
  double radius = 18,
  bool lifted = false,
  double stroke = 1,
}) => BoxDecoration(
  color: fill ?? p.surface,
  boxShadow: lifted
      ? const [
          BoxShadow(
            color: Color(0x10101828),
            blurRadius: 16,
            offset: Offset(0, 5),
          ),
        ]
      : null,
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: edge ?? p.divider, width: stroke),
);

/// Rounded surface with the approved hairline and optional soft shadow.
/// Card of every page. One that can be tapped eases down while it is held, but
/// not for a scroll or for a button inside it.
class SurfaceCard extends StatefulWidget {
  const SurfaceCard({
    required this.child,
    this.radius = 16,
    this.padding = EdgeInsets.zero,
    this.fill,
    this.edge,
    this.stroke = 1,
    this.shadow,
    this.onTap,
    this.onLongPress,
    super.key,
  });
  final Widget child;
  final double radius, stroke;
  final EdgeInsets padding;
  final Color? fill, edge;
  final List<BoxShadow>? shadow;
  final VoidCallback? onTap, onLongPress;

  @override
  State<SurfaceCard> createState() => _SurfaceCardState();
}

class _SurfaceCardState extends State<SurfaceCard> {
  bool _held = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final corners = BorderRadius.circular(widget.radius);
    final content = Padding(padding: widget.padding, child: widget.child);
    final card = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: widget.shadow,
      ),
      child: Material(
        color: widget.fill ?? p.surface,
        animationDuration: Motion.of(context, Motion.content),
        shape: RoundedRectangleBorder(
          borderRadius: corners,
          side: BorderSide(
            color: widget.edge ?? p.divider,
            width: widget.stroke,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: widget.onTap == null
            ? content
            : InkWell(
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                onHighlightChanged: (held) => setState(() => _held = held),
                borderRadius: corners,
                child: content,
              ),
      ),
    );
    if (widget.onTap == null || MediaQuery.disableAnimationsOf(context)) {
      return card;
    }
    return AnimatedScale(
      scale: _held ? PressScale.held : 1,
      duration: Motion.state,
      curve: Curves.easeOut,
      child: card,
    );
  }
}

/// Rows in one card, separated by hairlines.
class GroupCard extends StatelessWidget {
  const GroupCard(this.children, {this.radius = 16, this.fill, super.key});
  final List<Widget> children;
  final double radius;
  final Color? fill;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    radius: radius,
    fill: fill,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, row) in children.indexed) ...[
          if (i > 0)
            Divider(height: 1, thickness: 1, color: context.palette.divider),
          row,
        ],
      ],
    ),
  );
}

class IconTile extends StatelessWidget {
  const IconTile(
    this.icon, {
    this.tone = Tone.info,
    this.size = 40,
    this.radius = 12,
    this.iconSize = 20,
    this.fill,
    this.ink,
    super.key,
  });
  final IconData icon;
  final Tone tone;
  final double size, radius, iconSize;
  final Color? fill, ink;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (bg, fg) = p.tone(tone);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fill ?? bg,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(
        icon,
        size: iconSize,
        color: ink ?? (tone == Tone.info ? p.action : fg),
      ),
    );
  }
}

/// Pill badge for a status, tag or count.
class Pill extends StatelessWidget {
  const Pill(
    this.text, {
    this.tone = Tone.info,
    this.icon,
    this.fill,
    this.ink,
    this.edge,
    super.key,
  });
  final String text;
  final Tone tone;
  final IconData? icon;
  final Color? fill, ink, edge;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = context.palette.tone(tone);
    final color = ink ?? fg;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: ShapeDecoration(
        color: fill ?? bg,
        shape: StadiumBorder(
          side: edge == null ? BorderSide.none : BorderSide(color: edge!),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (icon != null) Icon(icon, size: 13, color: color),
          Flexible(
            child: Text(
              text,
              style: Theme.of(context).textTheme.labelSmall!
                  .copyWith(color: color, letterSpacing: 0),
            ),
          ),
        ],
      ),
    );
  }
}

class InfoBox extends StatelessWidget {
  const InfoBox(this.text, {this.icon = Icons.info_outline, super.key});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.selected,
        borderRadius: Space.card,
        border: Border.all(color: p.action.withValues(alpha: .15)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Icon(icon, size: 20, color: p.action),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                height: 19 / 13,
                color: p == Palette.pink ? p.ink : p.body,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class Caption extends StatelessWidget {
  const Caption(this.text, {this.color, this.overline = false, super.key});
  final String text;
  final bool overline;
  final Color? color;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      overline ? text.toUpperCase() : text,
      semanticsLabel: text,
      style: overline
          ? Theme.of(context).textTheme.titleSmall!
                .sized(12, 16)
                .copyWith(
                  color: color ?? context.palette.body,
                  letterSpacing: .6,
                )
          : Theme.of(context).textTheme.section
                .copyWith(color: color ?? context.palette.body),
    ),
  );
}

/// One settings or form row with a right-aligned value.
class RowTile extends StatelessWidget {
  const RowTile({
    required this.title,
    this.icon,
    this.iconColor,
    this.leading,
    this.titleColor,
    this.subtitle,
    this.value,
    this.valueColor,
    this.trailing,
    this.onTap,
    this.arrow = true,
    this.selected,
    super.key,
  });
  final String title;
  final IconData? icon;
  final Color? iconColor, titleColor, valueColor;
  final Widget? leading, trailing;
  final String? subtitle, value;
  final VoidCallback? onTap;
  final bool arrow;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final below = crowded(context) && (value != null || trailing is Pill);
    return Semantics(
      container: true,
      button: onTap != null,
      selected: selected,
      child: PressSense(
        enabled: onTap != null,
        builder: (context, down) => InkWell(
          onTap: onTap,
          // The press shows below, without waiting for a possible scroll.
          highlightColor: Colors.transparent,
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.press),
            color: p.ink.withValues(alpha: down ? .07 : 0),
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  if (leading != null || icon != null) ...[
                    leading ?? Icon(icon, size: 20, color: iconColor ?? p.body),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: t.rowTitle.copyWith(color: titleColor),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: t.rowDetail.copyWith(color: p.body),
                          ),
                        if (below && value != null)
                          Text(
                            value!,
                            style: t.bodyMedium!.copyWith(
                              color: valueColor ?? p.body,
                            ),
                          ),
                        if (below && trailing != null) trailing!,
                      ],
                    ),
                  ),
                  if (value != null && !below) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: (MediaQuery.sizeOf(context).width * .46)
                            .clamp(96, 280),
                      ),
                      child: Text(
                        value!,
                        textAlign: TextAlign.end,
                        style: t.bodyMedium!.copyWith(
                          color: valueColor ?? p.body,
                          fontWeight: valueColor == null
                              ? null
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                  if (trailing != null && !below) ...[
                    const SizedBox(width: 8),
                    trailing!,
                  ] else if (onTap != null && arrow) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, size: 20, color: p.outline),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SwitchRow extends StatelessWidget {
  const SwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
    this.icon,
    this.subtitle,
    super.key,
  });
  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: RowTile(
      title: title,
      subtitle: subtitle,
      icon: icon,
      onTap: () => onChanged(!value),
      trailing: DaySwitch(value, onChanged),
    ),
  );
}

/// The approved 48 × 28 switch inside a 48 px touch target.
class DaySwitch extends StatefulWidget {
  const DaySwitch(this.value, this.onChanged, {this.label, super.key});
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? label;

  @override
  State<DaySwitch> createState() => _DaySwitchState();
}

class _DaySwitchState extends State<DaySwitch> {
  double _drag = 0;

  @override
  Widget build(BuildContext context) {
    final DaySwitch(:value, :onChanged, :label) = widget;
    final p = context.palette;
    final duration = Motion.of(context, Motion.toggle);
    void toggle() => onChanged(!value);
    return Semantics(
      toggled: value,
      label: label,
      onTap: toggle,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              toggle();
              return null;
            },
          ),
        },
        child: Builder(
          builder: (context) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: toggle,
            onHorizontalDragStart: (_) => _drag = 0,
            onHorizontalDragUpdate: (move) => _drag += move.delta.dx,
            onHorizontalDragEnd: (_) {
              final next = Directionality.of(context) == TextDirection.ltr
                  ? _drag > 0
                  : _drag < 0;
              if (_drag.abs() > 4 && next != value) onChanged(next);
            },
            child: SizedBox.square(
              dimension: Space.target,
              child: Center(
                child: AnimatedContainer(
                  duration: duration,
                  curve: Curves.easeOut,
                  width: 48,
                  height: 28,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: value ? p.action : p.track,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      width: Focus.of(context).hasFocus ? 2 : 1,
                      color: Focus.of(context).hasFocus
                          ? p.ink
                          : value
                          ? p.action
                          : p.outline.withValues(alpha: .5),
                    ),
                  ),
                  child: AnimatedAlign(
                    duration: duration,
                    curve: Curves.easeOut,
                    alignment: value
                        ? AlignmentDirectional.centerEnd
                        : AlignmentDirectional.centerStart,
                    child: AnimatedContainer(
                      duration: duration,
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: value ? p.onAction : p.outline,
                      ),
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
}

/// The white circle used by header actions. Also the face of header menus.
class HeaderFace extends StatelessWidget {
  const HeaderFace(this.icon, {this.size = Space.target, super.key});
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: p.surface,
        shape: BoxShape.circle,
        border: Border.all(color: p.hairline),
        boxShadow: softShadow(2, 8, .08),
      ),
      child: Icon(icon, size: 20, color: p.ink),
    );
  }
}

class HeaderButton extends StatelessWidget {
  const HeaderButton(
    this.icon,
    this.label,
    this.onTap, {
    this.size = Space.target,
    super.key,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    excludeSemantics: true,
    onTap: onTap,
    child: Tooltip(
      message: label,
      child: InkResponse(
        onTap: onTap,
        radius: Space.section,
        child: SizedBox.square(
          dimension: Space.target,
          child: Center(child: HeaderFace(icon, size: size)),
        ),
      ),
    ),
  );
}

class SegmentedTabs extends StatelessWidget {
  const SegmentedTabs(
    this.labels,
    this.selected,
    this.select, {
    this.keys,
    super.key,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> select;
  final List<Key>? keys;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final duration = Motion.of(context, Motion.selection);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: p.track, borderRadius: Space.card),
      child: Row(
        children: [
          for (final (i, label) in labels.indexed)
            Expanded(
              child: Semantics(
                key: keys?[i],
                selected: i == selected,
                button: true,
                inMutuallyExclusiveGroup: true,
                child: InkWell(
                  onTap: () => select(i),
                  borderRadius: Space.control,
                  child: AnimatedContainer(
                    duration: duration,
                    curve: Curves.easeOut,
                    alignment: Alignment.center,
                    // The space above and below belongs to the tab as well.
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: p.activeTab.withValues(
                        alpha: i == selected ? 1 : 0,
                      ),
                      borderRadius: Space.control,
                    ),
                    child: AnimatedDefaultTextStyle(
                      duration: duration,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleSmall!.copyWith(
                        color: i == selected ? p.activeTabInk : p.body,
                      ),
                      // Large text shrinks a single word instead of breaking it.
                      child: label.contains(' ')
                          ? Text(label)
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(label),
                            ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Weekday pills that share the full width.
class WeekdayRow extends StatelessWidget {
  const WeekdayRow(this.selected, this.toggle, {super.key});
  final bool Function(int) selected;
  final ValueChanged<int> toggle;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 6,
    children: [
      for (final day in [7, 1, 2, 3, 4, 5, 6])
        Expanded(
          child: Semantics(
            label: const [
              'Monday',
              'Tuesday',
              'Wednesday',
              'Thursday',
              'Friday',
              'Saturday',
              'Sunday',
            ][day - 1],
            button: true,
            selected: selected(day),
            excludeSemantics: true,
            onTap: () => toggle(day),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => toggle(day),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: DayDot(day, selected(day)),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Full-width grip. A tap closes the sheet; the sheet itself handles drags.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Close sheet',
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.maybePop(context),
      child: Center(
        child: Container(
          width: 40,
          height: 4,
          margin: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: context.palette.outline.withValues(alpha: .5),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    ),
  );
}

/// Sheet actions that stay in place while the content scrolls.
class SheetFooter extends StatelessWidget {
  const SheetFooter(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.palette.sheet,
      border: Border(top: BorderSide(color: context.palette.divider)),
    ),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: 12,
          children: children,
        ),
      ),
    ),
  );
}

/// Handle, title, scrolling content and fixed actions for every sheet.
class SheetFrame extends StatelessWidget {
  const SheetFrame({
    required this.children,
    this.title,
    this.leading,
    this.trailing,
    this.footer,
    this.spacing = 12,
    super.key,
  });
  final String? title;
  final Widget? leading, trailing;
  final List<Widget> children;
  final List<Widget>? footer;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                4,
                20,
                footer == null ? 20 + MediaQuery.paddingOf(context).bottom : 16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: spacing,
                children: [
                  if (title != null)
                    Row(
                      spacing: 12,
                      children: [
                        ?leading,
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(title!, style: t.headlineSmall),
                          ),
                        ),
                        ?trailing,
                      ],
                    ),
                  ...children,
                ],
              ),
            ),
          ),
          if (footer != null) SheetFooter(footer!),
        ],
      ),
    );
  }
}

Future<T?> showDaySheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => Arriving(child: Builder(builder: builder)),
    );

/// The one shape of every dialog: colours, text and corners come from the
/// theme. A long text scrolls, and buttons that do not fit side by side stand
/// below each other.
class DayDialog extends StatelessWidget {
  const DayDialog({
    required this.title,
    required this.content,
    required this.actions,
    super.key,
  });
  final String title;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    constraints: const BoxConstraints(minWidth: 280, maxWidth: 560),
    title: Text(title),
    content: content,
    actionsOverflowButtonSpacing: 8,
    actions: actions,
  );
}

Future<T?> showDayDialog<T>(BuildContext context, WidgetBuilder builder) =>
    showDialog<T>(
      context: context,
      animationStyle: AnimationStyle(
        duration: Motion.of(context, Motion.modal),
        reverseDuration: Motion.of(context, Motion.selection),
      ),
      builder: (context) => Arriving(child: Builder(builder: builder)),
    );

final _noticeLift = ValueNotifier<double>(0);

/// Shows a snackbar directly above navigation and lifts any add button.
void showNotice(
  ScaffoldMessengerState host,
  String text, {
  String? action,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 4),
}) {
  if (!host.mounted) return;
  final still = MediaQuery.disableAnimationsOf(host.context);
  host.clearSnackBars();
  final notice = host.showSnackBar(
    SnackBar(
      duration: duration,
      persist: false,
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 6),
      content: Text(text),
      action: action == null
          ? null
          : SnackBarAction(label: action, onPressed: onAction!),
    ),
    snackBarAnimationStyle: AnimationStyle(
      duration: still ? Duration.zero : Motion.content,
      reverseDuration: still ? Duration.zero : Motion.content,
    ),
  );
  final lift = action == null ? 64.0 : 68.0;
  _noticeLift.value = lift;
  _notice = notice;
  notice.closed.whenComplete(() {
    if (identical(_notice, notice)) _noticeLift.value = 0;
  });
}

Object? _notice;

/// Add button placed above the floating navigation and any notice.
class AddButton extends StatelessWidget {
  const AddButton({
    required this.tooltip,
    required this.onPressed,
    required this.inset,
    super.key,
  });
  final String tooltip;
  final VoidCallback onPressed;

  /// Bottom padding of the page, including the floating navigation.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final bar = (inset - MediaQuery.viewPaddingOf(context).bottom).clamp(
      0.0,
      double.infinity,
    );
    const shape = RoundedRectangleBorder(borderRadius: Space.card);
    return ValueListenableBuilder(
      valueListenable: _noticeLift,
      builder: (context, lift, child) => AnimatedPadding(
        duration: Motion.of(context, Motion.content),
        curve: Curves.easeOut,
        // The scaffold adds a 16 px margin and the bar has its own gap.
        padding: EdgeInsets.only(
          right: 4,
          bottom: (bar - 10).clamp(0.0, double.infinity) + lift,
        ),
        child: child,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: Space.card,
          boxShadow: softShadow(4, 8, .14, Colors.black),
        ),
        child: FloatingActionButton(
          tooltip: tooltip,
          heroTag: null,
          shape: shape,
          onPressed: onPressed,
          child: const Icon(Icons.add, size: 26),
        ),
      ),
    );
  }
}

/// Muted Cancel or Not now action.
class QuietButton extends StatelessWidget {
  const QuietButton(this.label, this.onTap, {super.key});
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) =>
      ActionButton(label, onTap, kind: ActionKind.quiet);
}

/// Sheet presentation for a routed page. The page beneath stays in place.
/// Dragging the sheet or the area above it moves the sheet with the finger.
class SheetSurface extends StatefulWidget {
  const SheetSurface({required this.child, this.maxHeight = .91, super.key});
  final Widget child;
  final double maxHeight;

  @override
  State<SheetSurface> createState() => _SheetSurfaceState();
}

class _SheetSurfaceState extends State<SheetSurface>
    with SingleTickerProviderStateMixin {
  final _sheet = GlobalKey();

  /// Share of the sheet that has been dragged off screen.
  late final _drag = AnimationController(vsync: this);
  bool _closing = false;

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  double get _height => _sheet.currentContext?.size?.height ?? 1;

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    await Navigator.maybePop(context);
    // A page that refuses to close brings its sheet back.
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
      _closing = false;
      _settle();
    }
  }

  void _settle() => _drag.animateTo(
    0,
    duration: Motion.of(context, Motion.dismiss),
    curve: Curves.easeOutCubic,
  );

  void _start(DragStartDetails _) {
    if (_closing) return;
    _drag.stop();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _move(DragUpdateDetails d) {
    if (!_closing) _drag.value += d.delta.dy / _height;
  }

  void _end(DragEndDetails d) {
    if (_closing) return;
    final speed = d.velocity.pixelsPerSecond.dy;
    if (speed > 700 || speed > -700 && _drag.value > .3) {
      _close();
    } else {
      _settle();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final route = ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation;
    // The sheet can become ready after its route, so it also has its own entry.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.of(context, Motion.sheet),
      curve: Curves.easeOutCubic,
      builder: (context, entered, child) => AnimatedBuilder(
        animation: Listenable.merge([route, _drag]),
        builder: (context, child) {
          // A dragged sheet is already moving, so it leaves without easing in.
          final leave = _drag.value > 0
              ? Curves.easeInCubic
              : Curves.easeOutCubic;
          final shown =
              (route.status == AnimationStatus.reverse
                  ? leave.transform(route.value)
                  : entered) *
              (1 - _drag.value);
          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey('sheet-scrim'),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: _close,
                  onVerticalDragStart: _start,
                  onVerticalDragUpdate: _move,
                  onVerticalDragEnd: _end,
                  child: ColoredBox(
                    color: p.scrim.withValues(alpha: p.scrim.a * shown),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: FractionalTranslation(
                  translation: Offset(0, 1 - shown),
                  child: child,
                ),
              ),
            ],
          );
        },
        child: child,
      ),
      child: GestureDetector(
        key: _sheet,
        excludeFromSemantics: true,
        onVerticalDragStart: _start,
        onVerticalDragUpdate: _move,
        onVerticalDragEnd: _end,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 640,
            maxHeight: MediaQuery.sizeOf(context).height * widget.maxHeight,
          ),
          child: Material(
            color: p.sheet,
            borderRadius: Space.sheet,
            clipBehavior: Clip.antiAlias,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
