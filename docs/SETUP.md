# Setup

For Windows 11 with PowerShell. The exact versions are in the [architecture](ARCHITECTURE.md#android-build-baseline).

## Toolchain

- Flutter 3.50.3 with Dart 3.14.3
- Android Studio's JDK 25 runs Gradle. The code is compiled for Java 17.
- Android SDK 36, Build-Tools 36.0.0, NDK 28.2.13676358
- For the local servers: Docker Desktop, Node.js, Python 3.10 or later

`JAVA_HOME` and `ANDROID_HOME` are user variables, and Flutter's `bin` folder is in the user `Path`. An older Java of the computer can stand in the way, so start every new shell with:

```powershell
. .\scripts\Use-DayoraEnvironment.ps1
```

It changes this shell only. Then:

```powershell
flutter pub get
```

`pubspec.lock` and the Gradle wrapper belong to the repository. Never use a global Gradle.

## Configuration

Copy [the example](../config/dayora.dev.example.json) to `config/dayora.dev.local.json`. Git ignores every file in `config/` that is not an example.

| Field | Meaning |
| --- | --- |
| `SUPABASE_URL` | `https://<project reference>.supabase.co`, nothing else |
| `SUPABASE_PUBLISHABLE_KEY` | the publishable key (`sb_publishable_…`) |
| `GOOGLE_WEB_CLIENT_ID` | optional; the client of type Web application |

All three are public and can be read from an APK. Service-role keys, database passwords, OAuth secrets, mail passwords and signing keys never belong into this file, the app, Git or a chat.

Check the file with PowerShell 7. The project reference is given separately on purpose:

```powershell
.\scripts\Test-DayoraSupabaseConfig.ps1 -ExpectedProjectRef YOUR-PROJECT-REF
```

With `-CheckEndpoint` it also asks the server whether it answers. The app checks address and key again at the start; without a valid configuration the private pages stay closed.

## Building

Debug, with the development project:

```powershell
flutter build apk --debug --dart-define-from-file=config/dayora.dev.local.json --android-project-arg=kotlin.incremental=false
```

Release mode, unsigned, about three and a half minutes. It accepts only the production server, every other build only the development server, so it needs its own file, `config/dayora.prod.local.json`:

```powershell
flutter build apk --release --dart-define-from-file=config/dayora.prod.local.json --android-project-arg=kotlin.incremental=false
```

- The result is in `build/app/outputs/flutter-apk/`. Move builds that matter to another place; `flutter clean` deletes `build/`.
- `kotlin.incremental=false` avoids errors of the Kotlin compiler when project and package cache are on different drives.
- After a resource file was deleted, Gradle can miss its remaining variant ("resource … not found"). `flutter clean` solves it.
- Generated on every build and not in Git: `GeneratedPluginRegistrant.java`, `.dart_tool/`, `android/local.properties`. The database code is written by hand; there is no code generator to run.

Install a new build as an update (`adb install -r`). Never uninstall or clear the app on a phone with real data: pictures and unsent changes exist only there.

## App icon

One picture is the source: `assets/branding/dayora_icon.webp`. After replacing it:

```powershell
python tool/app_icon.py
```

This needs Python with Pillow and NumPy, takes about a minute and writes all Android resources again. Details: [design system](DESIGN_SYSTEM.md#app-icon).

## Local servers

They run in Docker, on this computer only, with made-up accounts. The Supabase command line is pinned in `tool/supabase-cli`:

```powershell
npm ci --prefix tool/supabase-cli
```

```powershell
python supabase/tests/local_stack.py start auth
```

| Command | Purpose |
| --- | --- |
| `start auth` | accounts, email and Data API on port 55531; mailbox on 55534. Accounts stay between runs |
| `start check` | a new, empty database with all migrations, for the database tests |
| `functions` | serves the server functions, for `--edge` and `--notice`; runs until it is stopped |
| `stop auth`, `stop check` | stops one of them; `check` is deleted |

After the project folder or `build/` was moved or deleted, stop and start the server once: its containers keep the old paths otherwise, and the gateway does not come up. The accounts stay.

The scripts refuse to run in a folder that is linked to a hosted project.

### The app with the local server

Build with these values instead of the configuration file. The publishable key is shown by `supabase status` in `build/local/auth`:

`--dart-define=DAYORA_LOCAL_AUTH=true --dart-define=SUPABASE_URL=http://127.0.0.1:55531 --dart-define=SUPABASE_PUBLISHABLE_KEY=<key>`

Connect the phone or emulator with `adb reverse tcp:55531 tcp:55531`. This only works in debug builds. Accounts of the local server and of the hosted project never mix.

## Hosted server

The app needs a Supabase project with the schema of this repository. How to create one, with sign-in, Google and email: [backend guide](SUPABASE_SETUP.md).
