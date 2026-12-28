# Testing

Results count only when a check really ran. Automated tests, emulator, local server, hosted project and a real phone prove different things; say which one it was. What has not been verified: [known limitations](KNOWN_LIMITATIONS.md).

## Every change

```powershell
dart format --output=none --set-exit-if-changed lib test tool
```

```powershell
dart analyze lib test tool
```

```powershell
flutter test
```

```powershell
git diff --check
```

- The complete Flutter run takes about four minutes. Do not start another Flutter or Dart command meanwhile and do not edit `lib` or `test`: Windows then reports missing "read/write permissions" of the SDK, which is no failed test.
- Several runs side by side need their test files first. After `flutter clean` let one run finish before starting others; otherwise a half-built shader makes tests fail with "ink_sparkle.frag does not contain appropriate runtime stage data".
- The release script has its own tests. They make throwaway keys and packages in the temporary folder: `python -X utf8 tool/test_release.py`, about a minute.
- `test/live_sync_test.dart` is skipped here. It needs the local server, see below.
- Reference pictures are in `test/goldens/v4`. Replace one only when the change of the page was intended.

### Kotlin

```powershell
. .\scripts\Use-DayoraEnvironment.ps1; Set-Location android; .\gradlew.bat :app:testDebugUnitTest --rerun "-Pkotlin.incremental=false" -q; Set-Location ..
```

The quotes are needed, PowerShell splits the option at the dot otherwise. Gradle keeps old result files when it fails, so compare the time of `build/app/test-results/testDebugUnitTest/*.xml`.

## Changes of server, sign-in or synchronization

[Local servers](SETUP.md#local-servers) first.

| Command | Proves | Needs |
| --- | --- | --- |
| `python supabase/tests/run-database.py` | tables, rights, rules and jobs in a new, empty database | `local_stack.py start check` |
| `python supabase/tests/run-concurrency.py` | the same with parallel connections | `start check` |
| `python -X utf8 supabase/tests/run-local-auth.py` | registration, sign-in, recovery, schedules, isolation of two accounts | `start auth` |
| the same with `--sessions` | several sessions, ending them, choice of the alarm device | `start auth` |
| `--password` | a new password ends every session | `start auth` |
| `--sync` | nine scenarios of the real app code against the real server | `start auth` |
| `--edge` | deleting an account through the server function | `start auth`, `functions` in a second window |
| `--notice` | the whole way of the email about a new device, about two and a half minutes | `start auth`, `functions` |
| `node --test --experimental-strip-types supabase/tests/sign-in-email.test.ts` | text and headers of that email | nothing |

- Run the database tests after every `start check`, not twice on the same database: one check counts records of earlier runs as well.
- The warning `23514` during `dayora_session_security` is intended.
- A server that has just started sends standard emails for the first seconds.

## What the Flutter tests cover

| Subject | Files |
| --- | --- |
| Start, routes, Back, swiping, random walks | `startup`, `navigation`, `back`, `transition`, `swipe`, `walk` |
| Every page in six sizes, five themes, double text size | `layout_matrix`, `golden`, `theme_and_gallery` |
| Sign-in, Google, sessions, accounts | `auth_ui`, `auth_motion`, `google_sign_in`, `session_security`, `account_ui`, `account_store` |
| Separation of development and production on a phone | `environment_separation` |
| Notes, checklists, pictures, labels | `notes_flows`, `notes_keep`, `checklist`, `sync_pictures_and_lists` |
| Reminders and alarms | `schedules`, `reminder_logic`, `once_alarm`, `alarm`, `alarm_device`, `home_and_completion`, `cards_and_sheets` |
| Synchronization, conflicts, local database | `sync_conflict`, `conflicts_page`, `schedule_migration`, `live_sync`, `pull` |
| Updates from inside the app | `updates`, `update_pages`; signature and package check in Kotlin, `UpdateRulesTest` |
| Permissions, export, appearance, motion | `permission_page`, `data_export`, `branding`, `banner`, `motion`, `shared_widgets`, `rapid_tap`, `read_count` |

- `test/support/` holds the shared fixtures. `fake_cloud.dart` imitates the server; `live_sync_test.dart` exists because an imitation can hide faults.
- More random walks: `--dart-define=WALKS=…`, `WALK_STEPS`, `WALK_FIRST`.
- Pictures of the README: `flutter test test/capture/readme.dart`, then copy them to `docs/images`.
- Pictures of the pages: `flutter test test/capture/home_and_lists.dart`, or another file there. The result is in `build/captures`, another folder with `--dart-define=DAYORA_CAPTURE_ROOT=…`.
- `tool/performance.dart` measures frame times on a device with a made-up account. Build it as a profile build with another application ID, so that it never touches Dayora's data.
- Tests with a time of day must not depend on the clock of the computer.

## Emulator

- `pm disable-user --user 0 com.android.settings` imitates a phone without settings pages. Never on a real phone.
- Delete the old screen file before every `uiautomator dump`; it can fail while the app starts, and the old file then looks like a result.
- `adb reverse --remove-all` does not end open connections. End the app as well to be offline.
- After uninstalling shut down with `reboot -p`; after `emu kill` the uninstall can be lost.
- If the emulator ends by itself with code 139 after two or three minutes: probably its Vulkan graphics, whichever page is open. It ran without a fault for 25 minutes when started with `-cores 4 -memory 3072 -camera-back none -camera-front none`, and the app with `am start -n com.dayora.app/.MainActivity --es impeller-backend opengles`. Debug builds only.
- `run-as com.dayora.app` reads the private files of a debug build. Compare database, `no_backup/schedules-v1` and `dumpsys alarm` before and after a change; the list of alarms alone can hide a short gap.
- An update with data: install the older test build, sign in with a made-up account, change something offline, install the new build over it.

### Updating from inside the app

Never with a real key, never on a phone with real data.

1. Two debug builds with rising `--build-number`, both with `DAYORA_TEST_UPDATE_MANIFEST_URL` and `DAYORA_TEST_UPDATE_PUBLIC_KEY`, both signed with the same throwaway keystore.
2. `python tool/release.py prepare --test …` makes the release for a small server on `127.0.0.1` that answers `/releases/latest/download/…` with a redirect like GitHub. `adb reverse` makes it reachable.
3. Create a note, a picture, an alarm for the next day and an unsent change in the older version. Then update inside the app.
4. For packages that must be refused, every try needs a **higher** version number than the last one. The app keeps the highest version it knows, so a lower one is not even looked at.

## Real phones

Install only as an update and never test with other people's data. Say in the results which phone and which Android version it was. Before a release try at least: registration, sign-in, Google, notes and pictures, a reminder, an alarm with the app closed, a change in flight mode, and the update from the last version. For two phones: a conflict on purpose, the choice of the alarm device, and ending a session.

## Building an APK for verification

Check with the tools of Build-Tools 36.0.0: `aapt2 dump badging` (application ID, version, SDK, permissions, icons), `apksigner verify --print-certs`, `zipalign -c -P 16 4`. Search the APK for keys and local configuration, and write down its SHA-256. Every computer has its own debug key, so a build of one computer cannot update the app from another one.
