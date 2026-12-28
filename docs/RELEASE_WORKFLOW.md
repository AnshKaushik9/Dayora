# Release workflow

How a version of Dayora reaches phones through GitHub Releases. The script is tested with throwaway keys and a local server. No release has been published yet. How the app handles updates: [app updates](APP_UPDATE_SYSTEM.md).

Rules:

- Only the owner creates keys and types passwords. Never in a chat.
- Two keys: one for the APK, another one for the update manifest.
- A published version is never changed or deleted. A correction is a higher version.
- An official release uses the production server. Nothing is taken over from development: [rules](SUPABASE_SETUP.md#rules).
- The files are always called `Dayora.apk` and `dayora-update.json`, the tag `v1.0.0`, `v1.0.1`, `v1.1.0`.

## Before the first release

### 1. The repository

Source code and releases are in the same repository, `https://github.com/AnshKaushik9/Dayora`. It is private during the preparation and becomes public at the launch.

- **It has to be public before the first APK is handed out.** The app reads releases without signing in, and GitHub shows those of a private repository only to people with access.
- Under Settings, Releases, switch on **release immutability** before the first release. Files and tag of a published release can then no longer be changed: [GitHub](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases). The app needs exactly this, because the manifest names a fixed file and checksum.
- The website will be a separate repository. The updates do not need it.

### 2. Two keys

Outside the project folder. APK key:

```powershell
keytool -genkeypair -v -storetype PKCS12 -keystore "$HOME\dayora-keys\dayora-release.p12" -alias dayora -keyalg RSA -keysize 4096 -validity 10000
```

Update key, it asks for a password:

```powershell
& "C:\Program Files\Git\usr\bin\openssl.exe" genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -aes-256-cbc -out "$HOME\dayora-keys\dayora-update.pem"
```

Save both files and both passwords in two separate safe places. Without the APK key no installed app can ever be updated.

### 3. Public values

SHA-256 of the APK certificate:

```powershell
keytool -list -v -keystore "$HOME\dayora-keys\dayora-release.p12" -alias dayora
```

Public half of the update key. Its value is the text between the BEGIN and END line, joined to one line:

```powershell
& "C:\Program Files\Git\usr\bin\openssl.exe" pkey -in "$HOME\dayora-keys\dayora-update.pem" -pubout
```

| File | Values |
| --- | --- |
| `config/release.json`, a copy of [`release.example.json`](../config/release.example.json), ignored by Git | repository, production server, certificate, public key |
| [`lib/core/links.dart`](../lib/core/links.dart) | `repositoryUrl` = the repository; `_releaseManifestUrl` = the same with `/releases/latest/download/dayora-update.json`; `_releasePublicKey` |
| [`supabase_auth.dart`](../lib/features/auth/supabase_auth.dart) | `hosted` for release builds = the production server |
| `config/dayora.prod.local.json`, ignored by Git | address, publishable key and Google client of production |
| `links.dart`, once they exist | `termsOfServiceUrl`, `privacyPolicyUrl`, `websiteUrl`, `websiteDownloadUrl` |

The script compares these values and stops if they differ, or if one of them belongs to development. All of them are public. Private are only the two key files and their passwords.

**Repository, manifest address and update key have to be in the first official APK.** An app without them can never update itself, and later changes, such as the addresses of the website and the legal pages, arrive only as an update.

### 4. The rest

- Production server: [backend](SUPABASE_SETUP.md), with the Google client for the SHA-1 of the APK key.
- Version in `pubspec.yaml`: `1.0.0+2` for the first release, because all test builds have used number 1. Android compares only the number after `+`.
- Phones with a test build cannot be updated, because their key is another one. The test build has to be uninstalled first, which deletes everything that exists only on the phone. Its account belongs to the development server and does not exist in production.

## Every release

1. Raise `version` in `pubspec.yaml`. The name grows, and so does the number after `+`.
2. Run the [full verification](TESTING.md). Move the entries under "Unreleased" in the [changelog](../CHANGELOG.md) to the new version.
3. Write the notes as a text file outside the project or under `build`, one line per change, starting with `- `. They appear in the app.
4. Download `dayora-update.json` of the last release. In the examples it is `build\last\dayora-update.json`.
5. Open PowerShell in the project folder and prepare the environment:

```powershell
. .\scripts\Use-DayoraEnvironment.ps1
```

```powershell
$env:DAYORA_KEYSTORE = "$HOME\dayora-keys\dayora-release.p12"; $env:DAYORA_KEY_ALIAS = 'dayora'; $env:DAYORA_UPDATE_KEY = "$HOME\dayora-keys\dayora-update.pem"
```

```powershell
$env:DAYORA_KEYSTORE_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host 'Password of the APK key' -AsSecureString)).Password
```

```powershell
$env:DAYORA_UPDATE_KEY_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host 'Password of the update key' -AsSecureString)).Password
```

6. Check, then prepare. The first release uses `--first` instead of `--previous …`. `--defines` names the public configuration of the server, never those of development:

```powershell
python tool\release.py check --previous build\last\dayora-update.json
```

```powershell
python tool\release.py prepare --previous build\last\dayora-update.json --notes build\notes.md --defines config\dayora.prod.local.json
```

The result is `build\release\v1.0.1\` with `Dayora.apk`, `dayora-update.json` and `RELEASE_NOTES.md`. The folder appears only if everything is right: version, application ID, certificate, production server, not a debug build, size, checksum, manifest and its signature.

7. Close this PowerShell window. The passwords are gone with it.
8. Install the APK over the last version on a phone. Look at notes, pictures, an alarm and synchronization.
9. Keep the folder and `build\app\outputs\mapping\release\mapping.txt` in a safe place.
10. **Publish, in this order:**
    1. New release on GitHub as a **draft**, tag `v1.0.1`, text from `RELEASE_NOTES.md`.
    2. Upload `Dayora.apk` and `dayora-update.json`. Wait for both.
    3. Not a prerelease. Choose "Set as the latest release", then publish.
11. On a phone with the last version: Settings, About Dayora, Check for updates.

Between steps 2 and 3 nobody sees anything: the app reads only the latest published release. Uploading the manifest after publishing would show "Update check unavailable" until it is there.

## Choosing the priority

| Option | When |
| --- | --- |
| none | normal release |
| `--priority recommended` | important correction |
| `--priority required --reason security` | a security hole. The app says so; nothing is blocked |
| `--priority required --reason compatibility` | the server no longer accepts older versions. Their sync pauses until the update, everything on the phone goes on |
| `--minimum 5` | versions below number 5 must update, the others may |

Use `required` only if it is true. It holds for `--days`, 180 by default. After that the version is only recommended.

## If something goes wrong

| Case | Do |
| --- | --- |
| The new version has a fault | Publish a higher version. If need be, the old code with a higher number. Do not delete the faulty release: apps that know it would keep offering it, and the download would fail |
| Wrong file uploaded, still a draft | Delete the draft and start again |
| The script stops | It says why. No finished folder exists, nothing was published |
| The update key is lost or known to others | New key, new version with its public half. Installed apps trust only the old key, so people have to install this version by hand, once |
| The APK key is lost | Installed apps can never be updated. People have to uninstall |
| GitHub cannot be reached | Nothing happens. The apps work and ask again later |

## Trying it without publishing

`--test` accepts only a server on `127.0.0.1` and marks the result with `TEST-ONLY`. A debug build takes the address and the key of the test from its [build configuration](APP_UPDATE_SYSTEM.md#addresses). The tests of the script create their own throwaway keys:

```powershell
python -X utf8 tool\test_release.py
```
