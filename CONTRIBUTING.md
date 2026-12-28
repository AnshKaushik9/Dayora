# Contributing to Dayora

Thank you for your interest. Dayora is a small project, so a short issue before a larger change saves work on both sides.

## Reporting a bug

Open an issue with:

- the version from Settings, About Dayora
- the phone and its Android version
- what you did, what you expected and what happened

Please leave out private notes, email addresses and codes, also in screenshots. Security problems do not belong in an issue: see [SECURITY.md](SECURITY.md).

## Making a change

1. Set up the project as described in [setup](docs/SETUP.md). You need your own Supabase project or the local servers. Nobody gets access to the official server.
2. Keep one pull request to one subject.
3. Add a test for every change of behaviour.
4. Run the checks:

   ```powershell
   dart format --output=none --set-exit-if-changed lib test tool
   ```

   ```powershell
   dart analyze lib test tool
   ```

   ```powershell
   flutter test
   ```

   Changes in `android/` and `supabase/` have [their own tests](docs/TESTING.md).
5. Say in the pull request what you tested and on which device, and what you did not test.

## Rules

- **Migrations are never edited** once they are in the repository. A correction is a new migration. This also applies to the database on the phone.
- **Accounts stay apart.** Data of one account must never be visible to another one, neither on the server nor on a shared phone. [Account isolation](docs/ACCOUNT_ISOLATION.md)
- **Alarms come first.** Changes to scheduling or ringing need a test in Kotlin and a try on a real phone.
- **No secrets in Git:** no keys, passwords, tokens, database copies, exports or APKs. Use made-up data in tests and screenshots, and addresses that end in `.invalid` or `example.com`.
- **Dependencies** are pinned. Suggest a new one or an upgrade in an issue first.
- Pages follow the [design system](docs/DESIGN_SYSTEM.md) and have to work in all five themes, with large text and with a screen reader.

## Rights

Contribute only what you wrote yourself or are allowed to pass on, and name the source and license of anything else. Contributions are accepted under the [Apache License 2.0](LICENSE), like the rest of the source code.
