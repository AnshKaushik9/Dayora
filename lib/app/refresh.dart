import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../shared/surface.dart';
import 'account_runtime.dart';

/// What pulling down does on every main page.
Future<void> refreshWorkspace(BuildContext context) async {
  final runtime = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(accountRuntimeProvider);
  final host = ScaffoldMessenger.of(context);
  final message = await runtime?.reload();
  if (message != null) showNotice(host, message);
}
