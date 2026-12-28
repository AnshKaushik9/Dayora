# Security policy

## Supported versions

Only the latest release receives corrections. No version has been released yet.

## Reporting a vulnerability

Please report it privately: on the page of this repository, open **Security** and choose **Report a vulnerability**. Do not open a public issue.

Helpful details are the version, the affected part, the steps to reproduce it and its possible effect. Use your own test accounts. Do not access data of other people, do not disturb the service, and give us time for a correction before you publish anything.

Dayora is maintained by one person. You will get an answer as soon as possible, but there is no guaranteed response time and no reward programme.

## Good to know

- The address of the server and the publishable key can be read from the app. This is intended. Access is decided on the server by row level security and by functions that take the account from the session.
- The database on the phone is private to the app, but not encrypted separately. A rooted phone can read it.
- The data on the server is not end-to-end encrypted.
- Updates are accepted only with a valid signature of the update information and the same signing certificate as the installed app. [Details](docs/APP_UPDATE_SYSTEM.md#checks-before-android-gets-the-package)
