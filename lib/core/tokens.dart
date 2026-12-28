import 'package:material_ui/material_ui.dart';

abstract final class Space {
  static const xs = 4.0,
      sm = 8.0,
      md = 12.0,
      lg = 16.0,
      page = 20.0,
      section = 24.0,
      target = 48.0;
  static const control = BorderRadius.all(Radius.circular(md)),
      card = BorderRadius.all(Radius.circular(lg)),
      sheet = BorderRadius.vertical(top: Radius.circular(28));
}

abstract final class Motion {
  /// Response to a finger 80, a change in place 100–200, a page 220–250, and a
  /// dialog, sheet or note that opens 240–280.
  static const state = Duration(milliseconds: 100),
      press = Duration(milliseconds: 80),
      insert = Duration(milliseconds: 140),
      selection = Duration(milliseconds: 160),
      toggle = Duration(milliseconds: 180),
      navigation = Duration(milliseconds: 200),
      content = Duration(milliseconds: 200),
      modal = Duration(milliseconds: 240),
      sheet = Duration(milliseconds: 280),
      page = Duration(milliseconds: 240),
      auth = Duration(milliseconds: 240),
      logo = Duration(milliseconds: 300),
      dismiss = Duration(milliseconds: 220),
      open = Duration(milliseconds: 280),
      through = Duration(milliseconds: 250),
      stagger = Duration(milliseconds: 30);
  static Duration of(BuildContext c, [Duration value = state]) =>
      MediaQuery.disableAnimationsOf(c) ? Duration.zero : value;
}

abstract final class Symbols {
  static const home = IconData(0xe88a, fontFamily: 'Symbols'),
      notes = IconData(0xe873, fontFamily: 'Symbols'),
      alarm = IconData(0xe855, fontFamily: 'Symbols'),
      settings = IconData(0xe8b8, fontFamily: 'Symbols');
  static const search = IconData(0xe8b6, fontFamily: 'Symbols'),
      show = IconData(0xe8f4, fontFamily: 'Symbols'),
      hide = IconData(0xe8f5, fontFamily: 'Symbols'),
      check = IconData(0xe876, fontFamily: 'Symbols'),
      add = IconData(0xe145, fontFamily: 'Symbols'),
      back = IconData(0xe5c4, fontFamily: 'Symbols');
}

/// DM Sans carries an optical size axis that Flutter does not set by itself.
/// Without it every size is drawn with the wide, 9 px caption shapes.
List<FontVariation> opticalSize(double size) => [
  FontVariation('opsz', size.clamp(9, 40).toDouble()),
];

extension SizedStyle on TextStyle {
  /// Changes the size with its matching optical size.
  TextStyle sized(double size, [double? line, FontWeight? weight]) => copyWith(
    fontSize: size,
    height: line == null ? null : line / size,
    fontWeight: weight,
    fontVariations: opticalSize(size),
  );
}

/// The text styles of the Settings screen. Every main page uses these, so the
/// same kind of text looks the same everywhere.
extension PageStyles on TextTheme {
  /// Title of a main page, and the largest text on it.
  TextStyle get pageTitle => headlineMedium!.sized(24, 30, FontWeight.w700);

  /// Title of a page below a main page.
  TextStyle get subpageTitle => headlineMedium!.sized(22, 30, FontWeight.w600);

  /// Small heading above a group. Drawn in the body colour.
  TextStyle get section => titleSmall!;

  /// Name of a row or card.
  TextStyle get rowTitle => titleMedium!;

  /// Second line of a row.
  TextStyle get rowDetail => bodySmall!.copyWith(letterSpacing: 0);

  /// Value at the end of a row, and running text.
  TextStyle get copy => bodyMedium!;

  /// Text that opens something.
  TextStyle get link => bodyMedium!.copyWith(fontWeight: FontWeight.w500);
}

TextTheme typography(Color ink) {
  TextStyle role(double size, double line, FontWeight w) => TextStyle(
    fontFamily: 'DM Sans',
    letterSpacing: size == 34
        ? -.5
        : size == 22
        ? -.25
        : size == 12 && w == FontWeight.w500
        ? 0.2
        : size == 14
        ? 0.1
        : size == 24
        ? -.4
        : size == 17
        ? -.1
        : size <= 12
        ? 0.1
        : 0,
    fontSize: size,
    height: line / size,
    fontWeight: w,
    fontVariations: opticalSize(size),
    color: ink,
  );
  const bold = FontWeight.w700,
      semi = FontWeight.w600,
      medium = FontWeight.w500,
      normal = FontWeight.w400;
  return TextTheme(
    headlineLarge: role(34, 40, bold),
    headlineMedium: role(24, 36, semi),
    headlineSmall: role(22, 28, semi),
    titleLarge: role(17, 24, semi),
    titleMedium: role(15, 20, semi),
    titleSmall: role(13, 18, semi),
    bodyLarge: role(15, 22, normal),
    bodyMedium: role(13, 18, normal),
    bodySmall: role(12, 16, normal),
    labelLarge: role(14, 20, semi),
    labelMedium: role(12, 16, medium),
    labelSmall: role(12, 14, medium),
  );
}
