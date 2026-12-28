import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../core/palette.dart';

/// Gives text, icons, fields and checkboxes the colours of one note.
class NoteTheme extends StatefulWidget {
  const NoteTheme(this.style, {required this.child, super.key});
  final NoteStyle style;
  final Widget child;

  @override
  State<NoteTheme> createState() => _NoteThemeState();
}

class _NoteThemeState extends State<NoteTheme> {
  /// A new theme makes everything below build again, so it is only made when
  /// the colours are different.
  ThemeData? _base, _theme;
  List<Color>? _colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), n = widget.style;
    final colors = [n.fill, n.ink, n.soft, n.accent];
    if (_theme == null || _base != theme || !listEquals(_colors, colors)) {
      _base = theme;
      _colors = colors;
      _theme = _build(theme, n);
    }
    return Theme(data: _theme!, child: widget.child);
  }

  static ThemeData _build(ThemeData theme, NoteStyle n) => theme.copyWith(
    scaffoldBackgroundColor: n.fill,
    colorScheme: theme.colorScheme.copyWith(
      onSurface: n.ink,
      onSurfaceVariant: n.soft,
    ),
    textTheme: theme.textTheme.apply(bodyColor: n.ink, displayColor: n.ink),
    hintColor: n.soft,
    iconTheme: theme.iconTheme.copyWith(color: n.soft),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: n.soft),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: n.accent)
          .merge(theme.textButtonTheme.style),
    ),
    checkboxTheme: theme.checkboxTheme.copyWith(
      side: BorderSide(color: n.soft, width: 2),
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? n.accent : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll(n.fill),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: n.accent,
      selectionColor: n.accent.withValues(alpha: .28),
      selectionHandleColor: n.accent,
    ),
  );
}
