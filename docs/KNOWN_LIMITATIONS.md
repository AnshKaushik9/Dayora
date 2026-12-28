# Known limitations

State of 28 December 2026.

## How it works today

- **Pictures in notes stay on one phone.** They are not synchronized and not exported. Uninstalling or clearing the app deletes them.
- Export is one-way; the app cannot read an export back.
- A change from another device appears within about ten seconds while the app is open.
- An alarm can ring on the old device until the newly chosen one has confirmed. This is intended: no alarm gets lost.
- Android can delay or suppress alerts: force-stop, a phone that is off, missing permission for exact alarms, battery rules of some makers. A changed schedule on one phone cannot cancel an alarm on another one that is offline.
- Ending another device's session takes effect when that device connects.
- Emails with codes can land in spam.
- After an update to local database version 3 an older version of the app cannot open the data.
- The app looks for updates only while it is open. Android asks before every installation.
- The database on the phone is not encrypted separately, and data on the server is not end-to-end encrypted.
- The launcher decides the shape of the app icon, whether it uses themed icons, and when it refreshes a cached icon.
- There are no Terms of Service and no Privacy Policy yet. The app says so and claims no agreement.

## Verification

Tested automatically, on one emulator (Android 17), with local servers, and by hand on two phones. The check of the second phone was done by the developer and recorded as a whole, without single results.

| Subject | What has not been verified on its own |
| --- | --- |
| Updating from inside the app | Only on an emulator with throwaway keys and a local server. Not with GitHub, not on a phone, not on another Android version |
| Deleting an account, changing a password, ending another phone's session | Against a local server. No separate record for a hosted project |
| Email about a new device | The mail server accepted one. Its arrival is not recorded |
| Alarms | Long idle phases, phones of other makers and an alarm in a release build |
| Android 8 to 11 | Icon and start screen of the current version |
| Large accounts | Thousands of notes were not measured. Frame times were measured on an emulator only |
