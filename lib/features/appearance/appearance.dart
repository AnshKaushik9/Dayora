import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/palette.dart';

enum Appearance {
  system(null),
  light(Palette.light),
  dark(Palette.dark),
  pink(Palette.pink),
  lemon(Palette.lemon),
  indigo(Palette.indigo);

  const Appearance(this.palette);
  final Palette? palette;
  Palette resolve(Brightness b) =>
      palette ?? (b == Brightness.dark ? Palette.dark : Palette.light);
}

/// The theme of the first frame.
final firstAppearanceProvider = Provider((_) => Appearance.system);

/// Remembers the theme of the open account on this device, because the account
/// itself can only be read after the first frames. Only the name of the theme
/// is kept, and signing out resets it.
abstract final class LastAppearance {
  static const _channel = MethodChannel('dayora/private_storage');
  static Appearance? _saved;
  static Future<void> _writes = Future.value();

  /// Android hands the name over when it starts the app, so the first frame
  /// does not wait for it. Without one the system theme is used.
  static Appearance from(List<String> arguments) =>
      (_saved = Appearance.values.asNameMap()[arguments.firstOrNull]) ??
      Appearance.system;

  /// Also sets the launch screen, which Android draws before the app runs.
  static Future<void> save(Appearance look) {
    if (look == _saved) return _writes;
    _saved = look;
    return _writes = _writes.then((_) async {
      try {
        await _channel.invokeMethod<void>('launchTheme', look.name);
      } catch (_) {
        // The next start then begins with the system theme.
      }
    });
  }
}

class AppearanceController extends Notifier<Appearance> {
  @override
  Appearance build() => ref.read(firstAppearanceProvider);
  void select(Appearance next) => state = next;
}

final appearanceProvider = NotifierProvider<AppearanceController, Appearance>(
  AppearanceController.new,
);
