<p align="center">
  <img src="android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.webp" alt="Dayora app icon" width="96">
</p>

<h1 align="center">Dayora</h1>

<p align="center">Notes, reminders and alarms for Android. Make every day count.</p>

Dayora keeps notes, checklists, reminders and alarms in one app. Everything is stored on the phone first, so it works without a connection, and is synchronized between your devices when there is one. Alarms are handled by a native Android component and ring even when the app is closed.

> **Version 1.0.0** is the first public release. [Download the latest version](../../releases/latest)

## Screenshots

| Home | Notes | Checklist |
| :---: | :---: | :---: |
| <img src="docs/images/home.png" alt="Home with today's progress and reminders" width="230"> | <img src="docs/images/notes.png" alt="Notes as coloured cards" width="230"> | <img src="docs/images/checklist.png" alt="A checklist with five items" width="230"> |
| **Alarms** | **System Dark** | **Indigo Flame + Melted Mango** |
| <img src="docs/images/alarms.png" alt="A repeating alarm at 6:30" width="230"> | <img src="docs/images/home-dark.png" alt="Home in the dark theme" width="230"> | <img src="docs/images/notes-indigo.png" alt="Notes in the indigo theme" width="230"> |

The content is made up. The pictures are drawn from the app's own pages by [a script](test/capture/readme.dart).

## Features

- **Notes and checklists** with colours, labels, pictures, search and archive. Deleted notes can be restored for 30 days.
- **Reminders** with priorities, repetition and a history of what was completed or missed.
- **Alarms** that ring until they are stopped or snoozed, once or on chosen weekdays.
- **Offline first.** Changes made without a connection are sent later. If two devices changed the same text, you decide which version stays.
- **Several devices.** Reminders appear on all of them, alarms ring on the one you choose. You can see and end active sessions.
- **Accounts** with email and a confirmation code. Google sign-in is built in, but not offered in version 1.0.0.
- **Five themes**, or the light and dark mode of the phone.
- **Export** as JSON or Markdown.

## Requirements

Android 8.0 (API level 26) or later. Dayora needs an account, and a connection for the first sign-in. For punctual alarms, allow notifications and exact alarms when the app asks for them.

## Installation

1. Open the [latest release](../../releases/latest) and download `Dayora.apk`.
2. Open the file. Android asks once whether your browser may install apps.
3. Start Dayora and create an account.

Download Dayora only from the releases of this repository. Every release names the SHA-256 checksum of its APK.

## Updates

Dayora looks for a new version about once a day while it is open. You can also check under **Settings > About Dayora > Check for updates**. Nothing is downloaded or installed without your confirmation, and notes, reminders and alarms stay on the phone during an update. Before an APK is installed, the app checks its signature, checksum and certificate. [How updates work](docs/APP_UPDATE_SYSTEM.md)

## Your data

The server stores your email address, your name, notes, reminders and alarms, the names of your devices, and the time and country of each sign-in. **Settings > Profile and account > Delete account** deletes the account and its data. There is no privacy policy yet; it will come with the website.

## Known limitations

- Pictures in notes stay on the phone where they were added. They are neither synchronized nor exported.
- An export cannot be read back into the app.
- Android can delay or suppress alarms after a force stop, on a phone that is switched off, or because of the battery rules of some manufacturers.
- The database on the phone is private to the app, but Dayora does not encrypt it separately. There is no end-to-end encryption.

[All known limitations](docs/KNOWN_LIMITATIONS.md)

## Technology

| Part | Used |
| --- | --- |
| App | Flutter and Dart, Riverpod, GoRouter |
| Data on the phone | SQLite with Drift, one database for each account |
| Alarms and installation of updates | Kotlin, AlarmManager, foreground service |
| Server | Supabase: authentication, PostgreSQL with row level security, Edge Functions |

## Project structure

| Folder | Content |
| --- | --- |
| [`lib/`](lib/README.md) | Flutter app, one folder for each feature |
| `android/` | Android project and the alarm engine in Kotlin |
| `supabase/` | Database migrations, Edge Functions, email templates and their tests |
| `test/` | Automated tests |
| `assets/` | Fonts, symbols, icon artwork and their licenses |
| `config/` | Examples of the build configuration |
| `scripts/`, `tool/` | Development and release helpers |
| `docs/` | Technical documentation |

## Development

The project is developed on Windows 11 with Flutter 3.50.3, JDK 25 and Android SDK 36. [Setup](docs/SETUP.md) has the exact versions and every step.

1. Clone the repository and get the packages:

   ```powershell
   flutter pub get
   ```

2. Run the tests. They need neither a phone nor a server:

   ```powershell
   flutter test
   ```

3. Create a Supabase project, or use the [local servers](docs/SETUP.md#local-servers) in Docker. The [backend guide](docs/SUPABASE_SETUP.md) covers migrations, functions, sign-in, Google and email.

4. Copy `config/dayora.dev.example.json` to `config/dayora.dev.local.json` and enter your values:

   | Value | Meaning |
   | --- | --- |
   | `SUPABASE_URL` | Address of the project |
   | `SUPABASE_PUBLISHABLE_KEY` | Its publishable key |
   | `GOOGLE_WEB_CLIENT_ID` | Optional. Without it, the app doesn’t show Google sign-in |

   Git ignores this file. The app accepts only the server address that is entered in the source, see [connecting the app](docs/SUPABASE_SETUP.md#7-connecting-the-app).

5. Build and install a debug version:

   ```powershell
   flutter build apk --debug --dart-define-from-file=config/dayora.dev.local.json --android-project-arg=kotlin.incremental=false
   ```

Never put service-role keys, passwords or signing keys into a configuration file, the app or Git.

### Tests

| Check | Command |
| --- | --- |
| Format | `dart format --output=none --set-exit-if-changed lib test tool` |
| Analysis | `dart analyze lib test tool` |
| App | `flutter test` |

Kotlin, database, sign-in and synchronization have their own tests: [testing](docs/TESTING.md).

### Documentation

[Architecture](docs/ARCHITECTURE.md) · [Data model](docs/DATA_MODEL.md) · [Synchronization](docs/SYNC_CONTRACT.md) · [Account isolation](docs/ACCOUNT_ISOLATION.md) · [Alarm engine](docs/NATIVE_ALARM_ENGINE.md) · [Database](docs/DATABASE_SCHEMA.md) · [Design system](docs/DESIGN_SYSTEM.md) · [Preparing a release](docs/RELEASE_WORKFLOW.md) · [Changelog](CHANGELOG.md)

## Contributing

Bug reports and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first. Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## License

Copyright 2026 Ansh Kaushik. The source code is licensed under the [Apache License 2.0](LICENSE).

The name Dayora, the wordmark and the app icon identify the official app and are not covered by this license. They have [their own terms](BRANDING.md). Fonts and symbols have their own licenses. [Origin and rights of all assets](assets/README.md)

## Developer

Dayora is developed by [Ansh Kaushik](https://github.com/AnshKaushik9).
