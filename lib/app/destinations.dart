import 'package:material_ui/material_ui.dart';

import '../core/tokens.dart';

enum Destination {
  home('Home', Symbols.home),
  notes('Notes', Symbols.notes),
  reminders('Reminders', Symbols.alarm),
  settings('Settings', Symbols.settings);

  const Destination(this.label, this.icon);
  IconData get selectedIcon => switch (this) {
    home => Icons.home_rounded,
    notes => Icons.description_rounded,
    reminders => Symbols.alarm,
    settings => Icons.settings,
  };

  final String label;
  final IconData icon;
  String get path => '/$name';
}
