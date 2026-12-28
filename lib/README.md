# Structure of the app

| Folder | Content |
| --- | --- |
| `main.dart` | Entry point: configuration, licenses, account runtime |
| `app/` | Root widget, router, shell with the bottom bar, runtime of the signed-in account |
| `core/` | Colours, text and spacing tokens, themes, error types, all links and the update key |
| `shared/` | Widgets and motion used by several features |
| `features/` | One folder for each feature |
| `debug/` | Component gallery and alarm lab, reachable in debug builds only |

| Feature | Content |
| --- | --- |
| `account/` | Profile, export, deletion of the account |
| `appearance/` | Choice of the theme |
| `auth/` | Sign-in pages, session, Supabase and Google access |
| `dashboard/` | Home |
| `devices/` | Alarm device, device management, active sessions |
| `notes/` | Account database, library, editor, checklists, pictures, labels |
| `reminders/` | Alarms and reminders: rules, pages, bridge to Android |
| `settings/` | Settings and permissions |
| `synchronization/` | Exchange with the server, conflicts and their pages |
| `updates/` | New versions of the app: check, download, dialog, About page |

- A feature may use `core/`, `shared/` and the public parts of another feature. `core/` and `shared/` know no feature.
- Only `account_store.dart`, and `conflicts.dart` as its extension, write to the database on the phone.
- Alarms ring from Kotlin (`android/app/src/main/kotlin/com/dayora/app/alarm`), also when Flutter is not running.
- Imports are ordered by the analyzer rule `directives_ordering`.

The reasons are in the [architecture](../docs/ARCHITECTURE.md).
