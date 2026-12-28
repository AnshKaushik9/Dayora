# Backend

How to set up a Supabase project for Dayora, for development or production. The same steps in the same order work for both. `<ref>` is the project reference.

## Rules

- **Development and production are separate projects and stay separate.** Nothing is copied from one to the other: no accounts, notes, reminders, devices, sessions, sync records, test data or secrets. A production project starts empty and gets only what this repository contains.
- Each project has its own keys, passwords, Google clients and email access.
- Server keys and passwords are entered only in the dashboard or by the person who owns them. They never go into the app, Git or a chat.
- Look at the plan of every command before you apply it, and name the project with `--remote=<ref>` every time. A linked folder could otherwise reach the wrong one.

## 1. Project

Create a project on [supabase.com](https://supabase.com). The region cannot be changed later. Free projects [pause after about a week of low activity](https://supabase.com/docs/guides/platform/free-project-pausing) and have no backups to download, so production needs a paid plan or a tried backup of your own.

The options "automatic grants" off and "automatic RLS" on fit. Dayora puts nothing into `public`, grants every right by name, and forces row level security itself.

The command line is pinned in this repository:

```powershell
npm ci --prefix tool/supabase-cli
```

```powershell
npx --prefix tool/supabase-cli supabase login
```

## 2. Database

1. Apply all [migrations](DATABASE_MIGRATIONS.md) to an empty local database first and run the [database tests](TESTING.md#changes-of-server-sign-in-or-synchronization).
2. Look at the plan. It has to name exactly **18** migrations, no seed and no roles:

   ```powershell
   npx --prefix tool/supabase-cli supabase db push --remote=<ref> --dry-run
   ```

3. Apply it with `--yes` instead of `--dry-run`, then compare both sides:

   ```powershell
   npx --prefix tool/supabase-cli supabase migration list --remote=<ref>
   ```

The migrations create schemas, roles, tables, rules, functions and three scheduled jobs. **They create no account and no user record.** The three jobs are the only rows they write. There is no seed file, and seeding is switched off in `supabase/config.jsonc`.

| Job | Runs |
| --- | --- |
| `dayora-purge-trash` | every 15 minutes, notes that were deleted 30 days ago |
| `dayora-prune-deletion-status` | once a day, records of finished account deletions |
| `dayora-sign-in-notices` | every minute, due emails about new devices. Does nothing without [its settings](#5-edge-functions) |

Expected afterwards: 15 tables, all with forced row level security, 30 policies, 55 functions, three jobs. Expose only the schema `dayora_api` under Data API. Remove `public` and `graphql_public`. `dayora_domain`, `dayora_internal` and `net` stay private.

## 3. Authentication

| Setting | Value |
| --- | --- |
| Confirm email | on |
| Minimum password length | 12 |
| Secure password change | on |
| Require current password | on |
| Leaked password protection | on, if the plan has it |
| Code length, lifetime, wait before resending | 8 digits, 1 hour, 60 seconds |
| Emails per hour | matching the email service |
| Anonymous sign-ins, phone, two-factor codes | off, the app does not use them |
| Site URL | not used by the app, the emails contain only a code. Enter the website once it exists |
| Redirect addresses | empty |

## 4. Email

The built-in sender reaches only members of the project, so registration needs your own SMTP access under Authentication, Emails.

1. Enter host, port, user, password and sender.
2. Use the texts in `supabase/templates` for "Confirm signup" and "Reset password". They contain `{{ .Token }}` and no link.
3. For production, use an email service with your own domain, with SPF, DKIM and DMARC as the service describes, and switch off the tracking of openings and clicks. A free mailbox works for a few people, but its limits are low and the codes can land in spam.
4. Test both emails with Gmail and one other provider.

## 5. Edge Functions

```powershell
npx --prefix tool/supabase-cli supabase functions deploy dayora-account-delete --use-api --remote=<ref>
```

```powershell
npx --prefix tool/supabase-cli supabase functions deploy dayora-sign-in-notice --use-api --remote=<ref>
```

- `dayora-account-delete` deletes an account from the app. It needs no secret of its own.
- `dayora-sign-in-notice` sends the email about a sign-in on a new device. It needs the secrets below.
- `dayora-maintenance` is not deployed. The scheduled jobs do its work.
- `verify_jwt` is off for these functions in `supabase/config.jsonc`, because they check the caller themselves.

| Secret of `dayora-sign-in-notice` | Value |
| --- | --- |
| `DAYORA_NOTICE_KEY` | random, at least 32 characters, new for every project |
| `DAYORA_SMTP_HOST`, `DAYORA_SMTP_PORT` | mail server and 465. Supabase blocks 25 and 587 for functions |
| `DAYORA_SMTP_USER`, `DAYORA_SMTP_PASSWORD` | mail access |
| `DAYORA_SMTP_FROM` | only if the sender differs from the user |
| `DAYORA_REVIEW_URL` | optional https address behind the button in the email |

The database calls the function with two entries in Supabase Vault: `dayora_notice_url` (`https://<ref>.supabase.co/functions/v1/dayora-sign-in-notice`) and `dayora_notice_key` (the same key as above). Create them in the dashboard, not in a `do` block: `pg_stat_statements` keeps the text of such a block, including the key.

`DAYORA_SMTP_LOCAL` belongs to the local tests. It switches encryption off, so never set it on a hosted project.

## 6. Google sign-in (optional)

1. Create a Google Cloud project of its own for every environment. Request only `openid`, `email` and `profile`.
2. Client of type **Web application**: its ID and secret go into Supabase under Sign In / Providers, Google. The redirect address is shown there. The ID also goes into the build as `GOOGLE_WEB_CLIENT_ID`.
3. Client of type **Android**: `com.dayora.app` and the SHA-1 of the certificate that signs the APK.
4. Leave "Skip nonce checks" off.

For an app that is open to everybody, Google asks for a home page and a privacy policy on a domain you own, and for a review of name and logo: [requirements](https://developers.google.com/identity/verification/authentication-policy-compliance). Without `GOOGLE_WEB_CLIENT_ID` the app offers only email.

## 7. Connecting the app

The app starts only with the server that is entered in the source. This keeps a wrong configuration from sending data to another project.

1. Enter `https://<ref>.supabase.co` as `hosted` in [`supabase_auth.dart`](../lib/features/auth/supabase_auth.dart). There are two: a release build accepts only production, every other build only development.
2. Put address, publishable key and Google client into the [configuration file](SETUP.md#configuration).

On the phone, session, device secret, database and pictures are stored under the name of the server. A session or an unsent change of one project is therefore never used with another one, and a server refuses the sessions of another project. A test guards this: `test/environment_separation_test.dart`.

An official release must use the production project. `tool/release.py` stops if address or keys are those of the development configuration, and it searches the finished APK for the server it really uses.

## 8. Checks before people use it

With two new test accounts whose addresses you control:

- registration, code, sign-in, recovery, Google if it is on
- a note on one phone appears on the other, a conflict on purpose, a change made offline
- reminder and alarm, choice of the alarm device
- email about a new device, ending the session of another device
- export, deletion of the account in the app

Then delete the test accounts in the app and confirm that production is empty. Every number must be 0:

```sql
select
  (select count(*) from auth.users) as accounts,
  (select count(*) from auth.sessions) as sessions,
  t.relation, t.rows
from (
  select c.oid::regclass::text as relation,
    (xpath('/row/n/text()', query_to_xml(format('select count(*) as n from %s', c.oid::regclass), false, true, '')))[1]::text::bigint as rows
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('dayora_domain', 'dayora_internal') and c.relkind = 'r'
) t
order by t.rows desc, t.relation;
```

The record of a finished account deletion stays for seven days and contains only a random number. For an empty start, wait for the daily job or remove it as part of the approved cleanup.

## 9. Backup

- Migrations are never undone. A correction is a new migration.
- Without a plan that includes backups: `supabase db dump` before every change of a project with real data. The dump contains private notes, so encrypt it and keep it outside the repository. Accounts and passwords are not part of a normal dump.
- A backup counts only after one recovery into an empty local database has worked.
