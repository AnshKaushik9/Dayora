import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/account_runtime.dart';
import 'app/dayora_app.dart';
import 'features/appearance/appearance.dart';
import 'features/auth/session.dart';
import 'features/auth/supabase_auth.dart';
import 'features/notes/account_store.dart';
import 'features/updates/release.dart';
import 'features/updates/updater.dart';

void main([List<String> arguments = const []]) {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final (name, path) in [
      ('DM Sans', 'assets/fonts/OFL.txt'),
      ('Material Symbols Outlined (subset)', 'assets/icons/LICENSE.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString(path));
    }
  });
  DayoraEnvironment? environment;
  try {
    environment = DayoraEnvironment.fromBuild();
  } on StateError {
    // Invalid configuration fails closed at the authentication screen.
  }
  final config = environment;
  final look = firstAppearanceProvider.overrideWithValue(
    LastAppearance.from(arguments),
  );
  if (config == null) {
    runApp(ProviderScope(overrides: [look], child: const DayoraApp()));
    return;
  }
  final gateway = SupabaseAccountGateway(config);
  final session = SessionController(gateway);
  final runtime = AccountRuntime(
    session,
    gateway,
    AndroidAccountDatabaseFactory(),
  );
  final updater = Updater(AndroidUpdates(), UpdateSource.app);
  runtime.needsUpdate = () => updater.holdsSync;
  runApp(
    ProviderScope(
      overrides: [
        look,
        updaterProvider.overrideWith((ref) {
          ref.onDispose(updater.dispose);
          return updater;
        }),
        sessionProvider.overrideWith((ref) {
          ref.onDispose(session.dispose);
          return session;
        }),
        accountRuntimeProvider.overrideWith((ref) {
          ref.watch(sessionProvider);
          ref.onDispose(runtime.dispose);
          return runtime;
        }),
      ],
      child: const DayoraApp(),
    ),
  );
  // Looking for a new version waits for the workspace, never the other way.
  unawaited(runtime.start().whenComplete(updater.start));
}
