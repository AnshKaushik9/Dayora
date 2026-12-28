import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:material_ui/material_ui.dart';

import '../core/palette.dart';
import '../core/tokens.dart';
import 'motion.dart';

enum ActionKind {
  primary,
  outlined,
  tonal,
  destructive,
  text,
  quiet,
  danger,
  success,

  /// Leaving, switching or deleting an account, on the page and in the dialog
  /// that confirms it.
  account,
  accountConfirm,
}

class ActionButton extends StatefulWidget {
  const ActionButton(
    this.label,
    this.onTap, {
    this.kind = ActionKind.primary,
    this.loading = false,
    this.icon,
    this.endIcon,
    this.leading,
    this.pill = false,
    this.hero = false,
    super.key,
  });
  final String label;
  final VoidCallback? onTap;
  final ActionKind kind;

  /// Shows a spinner in place of the label. Size and colours stay.
  final bool loading;
  final IconData? icon, endIcon;

  /// A mark with its own colours, in place of [icon].
  final Widget? leading;

  /// Sheet footers use pills.
  final bool pill;

  /// Taller, lifted treatment for authentication screens.
  final bool hero;

  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  @override
  Widget build(BuildContext context) => PressSense(
    enabled: widget.onTap != null && !widget.loading,
    builder: _button,
  );

  Widget _button(BuildContext context, bool down) {
    final p = context.palette;
    final ActionButton(:kind, :hero, :pill, :loading, :label) = widget;
    final off = widget.onTap == null && !loading;
    final (bg, fg) = switch (kind) {
      ActionKind.primary => (
        p.action,
        p == Palette.indigo ? p.onSecondary : p.onPrimary,
      ),
      ActionKind.destructive => (
        p.error,
        Theme.of(context).colorScheme.onError,
      ),
      ActionKind.tonal => (p.selected, p.focus),
      ActionKind.quiet => (Colors.transparent, p.body),
      ActionKind.success => p.tone(Tone.success),
      ActionKind.danger => (
        Color.lerp(p.sheet, p.tone(Tone.error).$1, .55)!,
        p.error,
      ),
      ActionKind.account => (p.accountTint, p.accountRed),
      ActionKind.accountConfirm => (p.accountFill, p.onAccountFill),
      ActionKind.text => (Colors.transparent, p.focus),
      // A mark with its own colours stands on the sheet, beside plain text.
      _ when widget.leading != null => (p.surface, p.ink),
      _ => (hero ? p.background : p.surface, p.focus),
    };
    final held = kind == ActionKind.primary
        ? p.actionPressed
        : Color.alphaBlend(fg.withValues(alpha: .12), bg);
    final content =
        widget.icon == null && widget.endIcon == null && widget.leading == null
        ? Text(label, textAlign: TextAlign.center)
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 8,
            children: [
              ?widget.leading,
              if (widget.icon != null) Icon(widget.icon, size: 18),
              Flexible(child: Text(label, textAlign: TextAlign.center)),
              if (widget.endIcon != null) Icon(widget.endIcon, size: 18),
            ],
          );
    final button = TextButton(
      onPressed: off || loading ? null : widget.onTap,
      style:
          TextButton.styleFrom(
            minimumSize: Size(Space.target, hero ? 54 : Space.target),
            animationDuration: Motion.of(context, Motion.press),
            foregroundColor: fg,
            disabledForegroundColor: loading ? fg : p.disabled,
            padding: EdgeInsets.symmetric(
              horizontal: pill && kind == ActionKind.primary ? 28 : Space.lg,
              vertical: Space.md,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(
                pill
                    ? 24
                    : hero
                    ? 16
                    : 12,
              ),
            ),
          ).copyWith(
            side: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.focused)
                  ? BorderSide(color: fg, width: 2)
                  : kind == ActionKind.outlined
                  ? BorderSide(color: p.divider)
                  : BorderSide.none,
            ),
            backgroundColor: WidgetStateProperty.resolveWith(
              (s) => off
                  ? p.disabledFill
                  : down || s.contains(WidgetState.pressed)
                  ? held
                  : bg,
            ),
          ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Visibility(
            visible: !loading,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: content,
          ),
          if (loading) Spinner(color: fg, label: '$label. Loading…'),
        ],
      ),
    );
    if (!hero || off || kind != ActionKind.primary) return button;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: Space.card,
        boxShadow: [
          BoxShadow(
            color: p.action.withValues(alpha: .28),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: button,
    );
  }
}

/// Says at once whether a finger is down on [builder]'s widget.
///
/// Flutter waits a tenth of a second for a possible scroll before it shows a
/// press. Here it shows in the next frame, stays long enough to be seen, and
/// ends when the finger starts to scroll.
class PressSense extends StatefulWidget {
  const PressSense({required this.builder, this.enabled = true, super.key});
  final Widget Function(BuildContext context, bool down) builder;
  final bool enabled;

  @override
  State<PressSense> createState() => _PressSenseState();
}

class _PressSenseState extends State<PressSense> {
  bool _down = false;
  Offset _start = Offset.zero;
  Timer? _end;

  void _press(PointerDownEvent event) {
    if (!widget.enabled) return;
    _start = event.position;
    _end?.cancel();
    _end = null;
    _shown = DateTime.now();
    setState(() => _down = true);
  }

  DateTime _shown = DateTime.now();

  void _release() {
    if (!_down || _end != null) return;
    final left = Motion.press - DateTime.now().difference(_shown);
    _end = Timer(left.isNegative ? Duration.zero : left, () {
      _end = null;
      if (mounted) setState(() => _down = false);
    });
  }

  @override
  void dispose() {
    _end?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _press,
    onPointerMove: (event) {
      if ((event.position - _start).distance > kTouchSlop) _release();
    },
    onPointerUp: (_) => _release(),
    onPointerCancel: (_) => _release(),
    child: widget.builder(context, _down && widget.enabled),
  );
}

/// Small ring for something that is under way. It stands still when Android
/// asks for less motion.
class Spinner extends StatelessWidget {
  const Spinner({
    this.color,
    this.size = 18,
    this.label = 'Loading…',
    super.key,
  });
  final Color? color;
  final double size;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    label: label,
    child: SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        value: MediaQuery.disableAnimationsOf(context) ? .7 : null,
        strokeWidth: 2,
        color: color ?? context.palette.action,
      ),
    ),
  );
}

class Busy extends StatelessWidget {
  const Busy({super.key});
  @override
  Widget build(BuildContext context) =>
      Semantics(liveRegion: true, child: const Text('Loading…'));
}

class SymbolButton extends StatelessWidget {
  const SymbolButton(
    this.icon,
    this.label,
    this.onTap, {
    this.size,
    this.color,
    super.key,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double? size;
  final Color? color;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    excludeFromSemantics: true,
    child: IconButton(
      onPressed: onTap,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(Space.target),
        foregroundColor: color ?? context.palette.ink,
      ),
      icon: Icon(icon, size: size, semanticLabel: label),
    ),
  );
}

enum FieldKind { standard, password, search, multiline }

class DayField extends StatefulWidget {
  const DayField(
    this.label, {
    this.kind = FieldKind.standard,
    this.helper,
    this.error,
    this.enabled = true,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    super.key,
  });
  final ValueChanged<String>? onSubmitted;
  final String label;
  final FieldKind kind;
  final String? helper, error;
  final bool enabled;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  @override
  State<DayField> createState() => _FieldState();
}

class _FieldState extends State<DayField> {
  bool hide = true;
  @override
  Widget build(BuildContext context) {
    final password = widget.kind == FieldKind.password;
    return TextField(
      controller: widget.controller,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      enabled: widget.enabled,
      obscureText: password && hide,
      enableSuggestions: !password,
      autocorrect: !password,
      maxLines: widget.kind == FieldKind.multiline ? 4 : 1,
      decoration: InputDecoration(
        labelText: widget.label,
        errorText: widget.error,
        errorMaxLines: 5,
        helperText: widget.helper,
        prefixIcon: widget.kind == FieldKind.search
            ? const Icon(Symbols.search)
            : null,
        suffixIcon: password
            ? SymbolButton(
                hide ? Symbols.show : Symbols.hide,
                hide ? 'Show password' : 'Hide password',
                widget.enabled ? () => setState(() => hide = !hide) : null,
              )
            : null,
      ),
    );
  }
}

enum ChoiceKind { check, radio, toggle, chip }

class Choice extends StatelessWidget {
  const Choice(
    this.label,
    this.selected,
    this.onTap, {
    this.kind = ChoiceKind.chip,
    this.swatch,
    this.short,
    super.key,
  });
  final String label;
  final String? short;
  final bool selected;
  final VoidCallback onTap;
  final ChoiceKind kind;
  final Color? swatch;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final chip = kind == ChoiceKind.chip;
    final control = switch (kind) {
      ChoiceKind.check => Checkbox(
        value: selected,
        onChanged: (_) => onTap,
        activeColor: p.focus,
        checkColor: p.surface,
      ),
      ChoiceKind.radio => RadioGroup<bool>(
        groupValue: selected,
        onChanged: (_) => onTap,
        child: Radio<bool>(value: true, activeColor: p.focus),
      ),
      ChoiceKind.toggle => Switch(
        value: selected,
        onChanged: (_) => onTap,
        activeTrackColor: p == Palette.indigo ? p.action : p.focus,
        activeThumbColor: p.surface,
      ),
      ChoiceKind.chip => null,
    };
    return Semantics(
      label: label,
      button: chip,
      selected: chip ? selected : null,
      checked: kind == ChoiceKind.radio || kind == ChoiceKind.check
          ? selected
          : null,
      inMutuallyExclusiveGroup: kind == ChoiceKind.radio,
      toggled: kind == ChoiceKind.toggle ? selected : null,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? p.selected : p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: Space.control,
          side: BorderSide(
            color: selected ? p.focus : p.outline,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: Space.control,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: Space.target,
              minHeight: Space.target,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.sm),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (control != null)
                    ExcludeFocus(child: IgnorePointer(child: control)),
                  if (swatch != null)
                    Container(
                      width: Space.section,
                      height: Space.section,
                      margin: const EdgeInsets.only(right: Space.sm),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: swatch,
                        border: Border.all(color: p.outline),
                      ),
                    ),
                  if (chip)
                    Pop(
                      trigger: selected,
                      play: selected,
                      child: selected
                          ? Icon(Symbols.check, size: Space.lg, color: p.focus)
                          : const SizedBox.shrink(),
                    ),
                  Flexible(
                    child: Text(short ?? label, style: TextStyle(color: p.ink)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Weekdays extends StatelessWidget {
  const Weekdays(this.days, this.change, {super.key});
  final Set<int> days;
  final ValueChanged<int> change;
  @override
  Widget build(BuildContext context) {
    const names = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      children: [
        for (var i = 0; i < 7; i++)
          Choice(
            names[i],
            days.contains(i + 1),
            () => change(i + 1),
            short: names[i].substring(0, 2),
          ),
      ],
    );
  }
}
