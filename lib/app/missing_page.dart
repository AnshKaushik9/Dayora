import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../shared/controls.dart';
import '../shared/layout.dart';
import 'destinations.dart';

class MissingPage extends StatelessWidget {
  const MissingPage({super.key});
  @override
  Widget build(BuildContext context) => DayPage('Page not found', [
    const Text('This page doesn’t exist or was removed.'),
    ActionButton('Return home', () => context.go(Destination.home.path)),
  ]);
}
