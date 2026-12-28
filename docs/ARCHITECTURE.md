# Architecture

How Dayora is built today, and why. Reference documents: [data model](DATA_MODEL.md), [synchronization](SYNC_CONTRACT.md), [account isolation](ACCOUNT_ISOLATION.md), [backend](SUPABASE_SETUP.md), [alarm engine](NATIVE_ALARM_ENGINE.md), [cloud database](DATABASE_SCHEMA.md) with [functions](DATABASE_RPC_CONTRACT.md) and [authorization](DATABASE_SECURITY.md).

## Overview

```mermaid
flowchart LR
  UI[Flutter pages] --> Store[(Account database on the phone)]
  Store --> Outbox[Outbox] --> Worker[Sync worker] <--> API[Supabase functions with row security]
  Store --> Schedules --> Bridge[Kotlin bridge] --> Engine[Native alarm engine]
  Engine --> Android[Notifications and alarms]
```

- Pages read and write only the database on the phone. The app works without a connection.
- Every change is stored together with its entry in the outbox. The sync worker sends it later.
- Alarms and reminders are handed to Android by Kotlin and ring without Flutter running.

| Part | Technology |
| --- | --- |
| App | Flutter, Material 3, Riverpod, GoRouter |
| Data on the phone | Drift on SQLite, one file for each account |
| Server | Supabase: Auth, PostgreSQL with row security, functions, three scheduled jobs |
| Alarms | Kotlin, AlarmManager, foreground service |
| Sign-in | Email with code, Google |

## Android build baseline

Upgrade these only as a change of its own.

| Setting | Value |
| --- | --- |
| Application / Dart package | `Dayora` / `dayora` |
| Android application ID / namespace | `com.dayora.app` / `com.dayora.app` |
| Minimum / compile / target SDK | 26 / 36 / 36 |
| Flutter / bundled Dart | 3.50.3 stable / 3.14.3 |
| Gradle wrapper / Android Gradle Plugin | 9.5.0 / 9.3.1 |
| Kotlin Gradle Plugin | 2.4.20 |
| Gradle runtime | JDK 25 of Android Studio |
| Java source/target / Kotlin JVM target | 17 / 17 |
| Android Build-Tools | 36.0.0 |
| NDK selected by Flutter template | 28.2.13676358 |

- `android.builtInKotlin=false` and `android.newDsl=false` stay as they are; check any migration against all native plugins.
- JDK 25 is the runtime of the build, Java 17 the target of the app.
- The checksum of the Gradle distribution is pinned in `gradle-wrapper.properties`.

## Source structure

Feature folders below `lib/features`, common parts in `lib/core` and `lib/shared`: [overview](../lib/README.md). Files that produce no code of the app are in `scripts/`, `tool/`, `supabase/tests/` and `test/`.

Direct dependencies are pinned exactly in `pubspec.yaml`, everything else by `pubspec.lock`.

| Package | Used for |
| --- | --- |
| `material_ui` | Material widgets; Flutter 3.50 moved them out of the SDK |
| `flutter_riverpod`, `go_router` | State and routes |
| `supabase_flutter`, `google_sign_in`, `crypto` | Sign-in and server access; `crypto` only for the nonce |
| `flutter_secure_storage` | Session in the Android Keystore |
| `drift`, `sqlite3`, `uuid` | Database on the phone. `sqlite3` is pinned for its native library, only tests import it |
| `flutter_animate` | Small animations, always through `shared/motion.dart` |
| `url_launcher` | Legal pages, developer link, download page |

## Navigation

Riverpod owns one GoRouter for the life of the app. A redirect admits private pages only with a verified session and an open account database.

StatefulShellRoute creates independent branch navigators. `BranchPages` (`lib/shared/tab_pages.dart`) lays them side by side and prepares hidden ones shortly after start; hidden branches stay offstage with their tickers off. The shell owns the swipe position. Its recognizer (`_PageDrag`) ignores touches inside `systemGestureInsets`: Android shows the app the start of a back gesture before taking it over, and both would act. A swipe only moves the offset, and the route follows on arrival (`/reminders?show=alarms|reminders` for the two tabs). Destination order is Home, Notes, Reminders, Settings. BranchNavigation reads currentIndex and calls goBranch on changes. Re-select does nothing. A stable keyed content slot preserves live branch navigators and scroll state on width changes. No process-death restoration.

Pages below a main page use the routes in `lib/shared/sub_page.dart` (`SubPage`, `OwnMotionPage`, `SubPageRoute`). Flutter offers an Android back gesture to the pages of all branch navigators, also to hidden ones and to a page below a dialog; these routes take it only while their navigator is visible, the router is on their branch (a swipe shows two) and nothing lies above. They check this again when the gesture is completed, because another page can open in between. New pages must use them, or a hidden page can close while the router still counts on it. GoRouter refreshes through `_Gate` (`lib/app/router.dart`), which only reports a changed session phase, sign-in, deletion or introduction, so a routine session check cannot restore an address that was just left. Notifications open their page with `openFromOutside`, which closes dialogs and waits for the end of the frame. `AccountRuntime.reload` is the single entry for pull to refresh: a forced synchronization, then new reads of the local data.

Invalid addresses lead to a page with a way back to Home and do not repeat the input. `/gallery` and `/alarm-lab` exist in debug builds only.

## Accounts

- `lib/core/failures.dart` turns exceptions into a typed `Failure` and gives the text for the screen. Pages never show exception text. `reportFailure` logs only the operation, the kind and a code, and only in debug builds.
- `SessionController.entry` is the page for a signed-out user: Welcome, Login after an expiry, switch or reset, Forgot password after an expired link.
- `profileProvider` follows the profile of the open account store and is emptied in the same step that closes the store. Names never authorize anything.
- `DeviceSessions` reads and ends sessions through `dayora_api` functions: `register_session`, `session_state`, `list_sessions`, `revoke_session`, `revoke_other_sessions`. They need migration `20261227090000_dayora_sessions.sql`. `MainActivity` returns device name, model, Android version and app version for the list, and a digest of account and Android device number that differs for every account. It only serves to list a phone once. A random secret in secure storage (`device-proof`) proves to the server that a phone is known.
- A failed synchronization is followed by a session check, which decides between offline access and a closed account.

Google: `GoogleAccountChooser` returns Google's ID token and a nonce. `SupabaseAccountGateway` exchanges them and continues exactly as after a password sign-in. The app never reads identity from the token to open an account. Adds `google_sign_in` 7.2.0; `crypto` is direct at its locked version.

## Synchronization

- Four versions stay apart: working copy (`records`), refused change with its base (`outbox`), last verified cloud version (`shadow`). `conflicts` only holds the reason and a waiting choice.
- `reconcile.dart` holds the rules as plain functions. `conflicts.dart` extends `AccountStore` and is the only place that settles or decides. `SyncWorker` keeps its order: read, look at refused changes again, send.
- `SyncWorker.resolve` is the only way from the page to a decision. It keeps regular runs out, reads the cloud, compares the versions with those that were shown and then sends.
- `SyncState` turns connection, session and counts into the one phrase shown under Settings > Synchronization.
- The account database on the phone has version 3. See [migrations](DATABASE_MIGRATIONS.md#database-on-the-phone) and the [contract](SYNC_CONTRACT.md#rules-of-the-app).

## Alarms

- Flutter stores a schedule and then reconciles it with Android over the channel `dayora/schedules/v1`. Kotlin keeps the minimum it needs in a private file and works without Flutter.
- Android's `java.time` decides about time zones, summer time and short months, for the preview as well as for the real alarm.
- An alarm rings on the chosen device, a reminder appears on all. Until a newly chosen device has confirmed, the previous one keeps ringing.
- Stopping is not completing. Snooze moves the same occurrence. Automatic stop is off by default.
- Exact alarms, notifications and full-screen display depend on permissions that the user controls. Without them the app says what is missing instead of promising a delivery.
- Not guaranteed: delivery after a force-stop, on a phone that is off, or against battery rules of a maker. An offline phone cannot be told to cancel an alarm.

The debug channel `com.dayora.app/alarms` belongs to the alarm lab and is attached only to debuggable builds.

## Updates

- `features/updates` reads a signed manifest from GitHub Releases, about once a day while the app is open. It starts after the workspace, and nothing waits for it.
- Dart decides what is new, downloads and shows. Kotlin (`update/`) checks the signature and the package with Android's own classes and hands it to `PackageInstaller`. No package was added.
- The app never trusts the server alone: signature, checksum, package name, version and certificate have to fit, twice.
- A required version pauses at most the exchange with the server (`AccountRuntime.needsUpdate`). Notes, alarms and reminders never depend on it.
- `SessionController.start` ends only when it is known whether somebody is signed in. Alarms are withdrawn only then, also when the app comes to the front during its start, as after every update.
- Details: [app updates](APP_UPDATE_SYSTEM.md).

## Security

- Row security on every table of a user, and no direct table access: the app calls functions that take the account from the session.
- The session lies in the Android Keystore. Database and session are excluded from backups.
- The phone's database is private to the app but not encrypted by Dayora.
- Service-role keys and passwords exist only on the server. The app contains two public values, address and publishable key.
- Signing out warns about unsent changes and cancels the alarms of the account.
- The app contains no analytics. Reporting a weakness: [security policy](../SECURITY.md).

## Appearance

Five themes with one set of tokens (`lib/core`). The Android launch screen takes the colour of the last theme; the app icon never changes. Rules: [design system](DESIGN_SYSTEM.md).
