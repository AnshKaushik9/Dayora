import 'package:material_ui/material_ui.dart';

/// Note backgrounds. The names are stored with each note and never change.
/// Indigo has its own set, so blue and lavender stand out from its backdrop.
enum NoteColor {
  plain(0, 0, 0),
  blue(0xffb0c6ff, 0xff2350b0, 0xff0a6496),
  green(0xffa4e5bc, 0xff0f6b47, 0xff0b6e4a),
  yellow(0xffffe070, 0xff7a5a00, 0xff8a5f00),
  lavender(0xffd8bcff, 0xff6a3ab0, 0xff8b2fa8),
  pink(0xffffa9c6, 0xffa02560, 0xffb01f5c),
  peach(0xffffbb8c, 0xff9c4316, 0xffa8431a),
  gray(0xffd0d6de, 0xff4a5266, 0xff4b5166);

  const NoteColor(this.light, this.dark, this.indigo);
  final int light, dark, indigo;
}

/// WCAG contrast ratio of two opaque colours.
double contrastRatio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

/// Colours that stay readable on one note background.
class NoteStyle {
  const NoteStyle({
    required this.fill,
    required this.ink,
    required this.soft,
    required this.accent,
    required this.edge,
  });

  /// [soft] is for secondary text and icons, [accent] for links and pins.
  final Color fill, ink, soft, accent, edge;

  /// Quiet fill for chips on the note.
  Color get tint => Color.lerp(fill, ink, .08)!;
}

enum Status {
  local('Saved on device'),
  pending('Waiting to sync'),
  synced('Synchronized'),
  failed('Sync failed'),
  low('Low priority'),
  medium('Medium priority'),
  high('High priority');

  const Status(this.label);
  final String label;
}

enum Tone { info, success, warning, restricted, error, neutral }

enum Palette {
  light(
    'System Light',
    Color(0xff4263eb),
    Color(0xfff7f8fa),
    Color(0xffffffff),
    Color(0xff191c1e),
    Color(0xff626b77),
    Color(0xffe2e5eb),
    Color(0xffedf2ff),
    Color(0xff364fc7),
    Color(0xff364fc7),
  ),
  dark(
    'System Dark',
    Color(0xff91a7ff),
    Color(0xff080808),
    Color(0xff141414),
    Color(0xfff3f4f6),
    Color(0xffadb5bd),
    Color(0xff2c2c2e),
    Color(0xff27398a),
    Color(0xffa6b8ff),
    Color(0xffa6b8ff),
  ),
  pink(
    'Raspberry Pink + Mint Frost',
    Color(0xffc2185b),
    Color(0xfffff5f8),
    Color(0xffffffff),
    Color(0xff241b20),
    Color(0xff65535d),
    Color(0xffeedce4),
    Color(0xffc9f2e4),
    Color(0xffa3154c),
    Color(0xffc9f2e4),
  ),
  lemon(
    'Laser Lemon + Night Shift',
    Color(0xffefff4f),
    Color(0xff10131a),
    Color(0xff1a1e29),
    Color(0xfff8fafc),
    Color(0xff94a3b8),
    Color(0xff242938),
    Color(0xff2b3142),
    Color(0xffdceb45),
    Color(0xffdceb45),
  ),
  indigo(
    'Indigo Flame + Melted Mango',
    Color(0xff4b3fcf),
    Color(0xff4b3fcf),
    Color(0xff3a30ab),
    Color(0xffffffff),
    Color(0xffd1cdff),
    Color(0xff6156e0),
    Color(0xff2d2587),
    Color(0xfff5c156),
    Color(0xffffce6b),
  );

  const Palette(
    this.label,
    this.primary,
    this.background,
    this.surface,
    this.ink,
    this.muted,
    this.divider,
    this.selected,
    this.pressed,
    this.secondary,
  );
  final String label;
  final Color primary,
      background,
      surface,
      ink,
      muted,
      divider,
      selected,
      pressed,
      secondary;
  bool get darkMode => this == dark || this == lemon || this == indigo;
  Color get onPrimary =>
      this == indigo || !darkMode ? const Color(0xffffffff) : background;
  Color get onSecondary => this == light ? onPrimary : const Color(0xff191c1e);
  Color get containerSurface => Color(
    const [0xfff1f3f5, 0xff18191e, 0xfffcebf1, 0xff202533, 0xff322996][index],
  );

  /// Fill of the accent role. Indigo takes the middle of its banner gradient, so
  /// that buttons, bars and switches have the same mango as the header.
  Color get action => this == indigo ? const Color(0xffffb84f) : primary;
  Color get actionPressed => this == indigo ? const Color(0xfff2a53a) : pressed;

  /// Accent for text. The mango of [action] is too close to the Indigo page for
  /// small letters, so Indigo keeps its lighter one here.
  Color get focus => switch (this) {
    light => pressed,
    indigo => secondary,
    _ => action,
  };

  /// Links on the page itself.
  Color get link => this == indigo ? secondary : action;

  /// Colour of the logo.
  Color get brand => this == indigo ? secondary : primary;
  Color get outline =>
      darkMode ? const Color(0xffadb5c4) : const Color(0xff68717c);
  Color get elevated => switch (this) {
    dark => const Color(0xff222222),
    lemon => const Color(0xff212633),
    indigo => const Color(0xff312894),
    _ => surface,
  };
  Color get disabled => Color.lerp(surface, ink, .48)!;
  Color get disabledFill => Color.lerp(surface, ink, .10)!;
  Color get error =>
      darkMode ? const Color(0xffffcecc) : const Color(0xffba1a1a);

  /// The one red of leaving, switching and deleting an account. Text and icons
  /// use [accountRed], and the button that confirms is filled with
  /// [accountFill]. [error] is a different role and stays as it is.
  Color get accountRed => switch (this) {
    dark || lemon => const Color(0xffff7b72),
    indigo => const Color(0xffffb4ab),
    _ => const Color(0xffba1a1a),
  };
  Color get accountFill =>
      darkMode ? const Color(0xffd32f2f) : const Color(0xffba1a1a);
  Color get onAccountFill => const Color(0xffffffff);
  Color get accountTint => switch (this) {
    indigo => Color.lerp(elevated, accountRed, .08)!,
    _ => Color.lerp(surface, accountRed, darkMode ? .10 : .07)!,
  };

  Color get success =>
      darkMode ? const Color(0xffacf9c8) : const Color(0xff1e6b43);
  Color get warning =>
      darkMode ? const Color(0xffffdf91) : const Color(0xff784600);
  Color container(Color role) => Color.lerp(surface, role, .07)!;
  Color status(Status s) => switch (s) {
    Status.failed || Status.high => error,
    Status.synced => success,
    Status.pending || Status.medium => warning,
    _ => muted,
  };
  Color note(NoteColor n) => n == NoteColor.plain
      ? surface
      : Color(
          this == indigo
              ? n.indigo
              : darkMode
              ? n.dark
              : n.light,
        );

  /// Text, icon and border colours chosen for the background of [n].
  NoteStyle noteStyle(NoteColor n) {
    final fill = note(n);
    if (n == NoteColor.plain) {
      return NoteStyle(
        fill: fill,
        ink: ink,
        soft: body,
        accent: action,
        edge: divider,
      );
    }
    final tint = Color.lerp(fill, ink, .08)!;
    var soft = ink;
    for (final fade in const [.24, .16, .08]) {
      final faded = Color.lerp(ink, fill, fade)!;
      if (contrastRatio(faded, tint) >= 4.5) {
        soft = faded;
        break;
      }
    }
    return NoteStyle(
      fill: fill,
      ink: ink,
      soft: soft,
      accent: contrastRatio(action, tint) >= 4.5 ? action : ink,
      edge: Color.lerp(fill, ink, .22)!,
    );
  }

  /// Secondary copy that must stay stronger than [muted] captions.
  Color get body => this == light ? const Color(0xff495057) : muted;
  Color get hairline => this == light ? const Color(0xffe9ecf1) : divider;
  Color get track => this == light ? const Color(0xffeceef1) : containerSurface;
  Color get scrim =>
      const Color(0xff191c1e).withValues(alpha: darkMode ? .6 : .4);
  Color get sheet => darkMode ? elevated : surface;

  /// Grouped rows inside a sheet.
  Color get inset => darkMode ? surface : background;

  /// Selected tab and destination. Lemon and Indigo use their accent, since
  /// their surface tones are too close together to show a selection.
  bool get _accented => this == lemon || this == indigo;
  Color get activeTab => _accented ? action : sheet;
  Color get activeTabInk => _accented ? onAction : ink;
  Color get activeNav => _accented ? action : containerSurface;
  Color get activeNavInk => _accented ? onAction : ink;

  /// Gradient behind the profile picture. Text on it uses [bannerInk].
  List<Color> get banner => switch (this) {
    light => const [Color(0xff151b42), Color(0xff27398a), Color(0xff4263eb)],
    dark => [elevated, selected, Color.lerp(selected, primary, .12)!],
    pink => [
      Color.lerp(ink, pressed, .45)!,
      pressed,
      Color.lerp(primary, pressed, .5)!,
    ],
    lemon => const [Color(0xffd6ec1f), Color(0xffefff4f), Color(0xfff7ff9a)],
    indigo => const [Color(0xffff9f45), Color(0xffffb84f), Color(0xffffce6b)],
  };
  Color get bannerInk => _accented ? onAction : const Color(0xffffffff);

  /// Large and small circle on [banner]. Bright banners use a deeper shade of
  /// their own colour, since white cannot be told apart from them.
  (Color, Color) get bannerCircles => switch (this) {
    light => (
      const Color(0xffffffff).withValues(alpha: .08),
      const Color(0xffffffff).withValues(alpha: .07),
    ),
    pink => (secondary.withValues(alpha: .2), secondary.withValues(alpha: .1)),
    dark => (primary.withValues(alpha: .2), primary.withValues(alpha: .1)),
    lemon => (const Color(0xffb4cb00), const Color(0xffd3e81f)),
    indigo => (const Color(0xfff07c1c), const Color(0xffff9c3a)),
  };
  Color get onAction => this == indigo ? onSecondary : onPrimary;

  /// Fill and ink for a semantic badge, icon tile or notice.
  (Color, Color) tone(Tone tone) {
    if (tone == Tone.info) return (selected, focus);
    if (tone == Tone.neutral) return (track, body);
    if (darkMode) {
      final ink = switch (tone) {
        Tone.success => success,
        Tone.warning => warning,
        Tone.error => error,
        _ => const Color(0xffffc59b),
      };
      return (Color.lerp(surface, ink, .16)!, ink);
    }
    return switch (tone) {
      Tone.success => (const Color(0xffe2f5ea), success),
      Tone.warning => (const Color(0xfffef3c7), const Color(0xff92400e)),
      Tone.error => (const Color(0xffffdad6), error),
      _ => (const Color(0xffffedd5), const Color(0xff9a3412)),
    };
  }
}

extension ColorsOf on BuildContext {
  Palette get palette => Theme.of(this).extension<DayoraColors>()!.value;
}

class DayoraColors extends ThemeExtension<DayoraColors> {
  const DayoraColors(this.value);
  final Palette value;
  @override
  DayoraColors copyWith({Palette? value}) => DayoraColors(value ?? this.value);
  @override
  DayoraColors lerp(DayoraColors? other, double t) =>
      t < .5 ? this : other ?? this;
}
