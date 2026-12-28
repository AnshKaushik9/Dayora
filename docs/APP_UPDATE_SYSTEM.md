# App updates

Dayora finds, downloads and hands over its own updates. The source is GitHub Releases. It needs neither the website nor an account nor a server of Dayora. **The source is not configured yet**, so the app says "Update check unavailable". What is missing: [release workflow](RELEASE_WORKFLOW.md#before-the-first-release).

## Parts

| Part | Place |
| --- | --- |
| Addresses and the public key | [`links.dart`](../lib/core/links.dart), the only place |
| Manifest and trusted servers | [`release.dart`](../lib/features/updates/release.dart) |
| Check, download, states, memory | [`updater.dart`](../lib/features/updates/updater.dart) |
| Dialog, page, when the dialog may open | `update_view.dart`, `about_page.dart`, `update_prompt.dart` next to it |
| Signature, package check, installation | [`UpdateRules.kt`](../android/app/src/main/kotlin/com/dayora/app/update/UpdateRules.kt), `UpdateBridge.kt` |
| Preparing a release | [`release.py`](../tool/release.py) |

No package was added. Signatures are checked by Android's own security provider, checksums by its `MessageDigest`, installation by its `PackageInstaller`.

## Addresses

All are empty until they exist: website, Terms, Privacy Policy, website download, repository, manifest, public key. An empty address is never opened and never replaced by another one:

- The two legal pages say "Not available yet" on the About page. The notice below the sign-in and in Settings does not claim an agreement as long as one of them is missing.
- Repository and website are not listed.
- Without manifest address and key the state is "Update check unavailable", never "You're up to date".

A debug build ignores the real source, because Android would refuse a package with another key. It takes `DAYORA_TEST_UPDATE_MANIFEST_URL` and `DAYORA_TEST_UPDATE_PUBLIC_KEY` from its build configuration. A release build ignores both.

## The published file

`dayora-update.json` lies next to `Dayora.apk` in every release. The app reads `https://github.com/<owner>/<repository>/releases/latest/download/dayora-update.json`. GitHub leaves drafts and prereleases out of `latest`, and the app refuses every channel but `stable`.

```json
{ "format": 1, "manifest": "<Base64 of the exact bytes>", "signature": "<Base64 of an ECDSA P-256 signature with SHA-256>" }
```

The signature covers the bytes, so nothing depends on how JSON is written. The bytes contain:

```json
{
  "format": 1,
  "applicationId": "com.dayora.app",
  "channel": "stable",
  "versionName": "1.0.1",
  "versionCode": 2,
  "minimumVersionCode": 1,
  "released": "2027-01-10T09:00:00Z",
  "expires": "2027-07-09T09:00:00Z",
  "priority": "optional",
  "reason": null,
  "notes": ["Notes open faster."],
  "apk": {
    "url": "https://github.com/<owner>/<repository>/releases/download/v1.0.1/Dayora.apk",
    "size": 67100000,
    "sha256": "<64 hexadecimal characters>",
    "minimumSdk": 26
  }
}
```

- Only `versionCode` decides which version is newer.
- `priority`: `optional`, `recommended` or `required`. A required one needs `reason`: `security` or `compatibility`.
- An installed version below `minimumVersionCode` has to update, whatever the priority says.
- After `expires` a manifest cannot require anything any more. It can still offer its version.

## Check

- After the workspace has opened, and when the app comes back to the front. About once in 24 hours. There is no background service and no timer.
- By hand at any time: Settings, About Dayora, Check for updates.
- After a failure the pauses grow: 30 minutes, 1, 2, 4, 8, then 16 hours.
- One request at a time, 30 seconds of patience, at most 64 KB. The request names `Dayora` and nothing about the person or device.
- Only HTTPS on `github.com`, `release-assets.githubusercontent.com`, `objects.githubusercontent.com` and the host of the manifest. Every redirect is checked before it is followed.
- A found version is kept with its signed manifest and proven again at every start. An older answer cannot hide it.

## What a person sees

| Priority | Dialog opens by itself again after | Effect |
| --- | --- | --- |
| Optional | 7 days | none |
| Recommended | 2 days | says so |
| Required, security | 1 day | explains the reason. Nothing is blocked |
| Required, compatibility | 1 day | explains the reason. Only the exchange with the server pauses |

- A new version is news again at once. Remind me later, Back and a tap outside mean the same.
- The dialog opens only over Home or Settings at rest: not over a note, another dialog or sheet, the keyboard, a sign-in page or a ringing alarm. Until then it waits.
- While sync is paused, notes, unsent changes, reminders and alarms go on as before. The pause ends with the update, or when the manifest expires. An update server that cannot be reached never locks anybody out.
- A version that needs a newer Android is mentioned on the About page only.

## Download

- Only after Update now. Progress, sizes and Cancel are shown. The dialog can be hidden; the About page shows the same state.
- Stored in the app's private cache as `updates/<versionCode>.part`, afterwards `.apk`. No storage permission.
- Needs free space for the download, Android's copy and 32 MB more. It says how much is missing.
- An interrupted download goes on where it stopped, also after a restart, but only when asked. A cancelled, refused or outdated file is deleted.

## Checks before Android gets the package

Each one stops the installation, and the file is deleted:

1. Address on a trusted server over HTTPS.
2. Signature of the manifest.
3. Size and SHA-256.
4. Package name `com.dayora.app`.
5. Version code exactly as announced and higher than the installed one.
6. Minimum Android version.
7. The same signing certificate as the installed app, or a rotation that leads back to it.

Points 3 to 7 run after the download and **again while the package is copied to Android**, so the verified bytes are the ones Android receives. Android then makes its own checks.

## Installation

- Android asks the person every time. Nothing is installed silently, and the old app is never uninstalled.
- Android first wants "Allow from this source" for Dayora. The app explains this and opens the page only after Install was chosen. A refusal is accepted; the question returns only with the next Install.
- Changing that setting can end the app. It then offers the finished download again after its start.
- If an installation is cancelled, the package stays and Install is offered again.
- If it does not work and a repository is configured, "Open the download page" leads to GitHub in the browser.

New in the Android manifest: the permission `REQUEST_INSTALL_PACKAGES` and one receiver that other apps cannot reach. The permission alone allows nothing, the person has to switch it on.

## What an update keeps

An update replaces only the program. Account, session, database, pictures, unsent changes, conflicts, alarms, primary alarm device, theme and permissions stay. The existing receiver `Recovery` hears `MY_PACKAGE_REPLACED` and plans all alarms again; it was not changed. Android then opens Dayora again. An alarm keeps its entry in Android during all of this. Database version 3 stays. A later version may only change it with a [migration](DATABASE_MIGRATIONS.md).

## Keys

| Key | Signs | If it is lost |
| --- | --- | --- |
| APK signing key | the app | no installed app can ever be updated again |
| Update key | the manifest | installed apps no longer find updates by themselves; people have to install the next version by hand |

The two are different on purpose: whoever gets the update key still cannot make a package that Android accepts. **Neither exists yet.** Neither belongs in the repository, the app, a chat or an automatic build.

## Limits

- The app shows an update only while it is open.
- A withdrawn version cannot be taken back. Publish a higher one instead.
- Very old versions trust only the key they were built with.
- A download stops when Android ends the app in the background, and goes on later.
- Google plans [developer verification](https://developer.android.com/developer-verification) for apps outside the Play Store. Without it, Android may refuse installations in some countries.

How it was tested: [testing](TESTING.md#updating-from-inside-the-app). Not tried yet: [known limitations](KNOWN_LIMITATIONS.md).
