# Dayora database migrations

Apply forward in timestamp order. Keep applied files immutable. All application deployment is scoped to a named environment. No real or persistent synthetic fixture is part of any migration.

| Version | Purpose |
| --- | --- |
| 20261220091708 | Private schemas, dedicated roles, eleven domain/support tables, indexes and immutable ownership. |
| 20261220091709 | Admission, RLS policies, least-privilege grants, account row lock, change emission and establishment. |
| 20261220091710 | Unicode 14 full label case-fold and checklist parent constraint. |
| 20261220091711 | Versioned mutation envelopes, transactional reorder, per-operation receipts and retirement. |
| 20261220091712 | Scoped entity and child reads, commit-group pull and snapshot recovery. |
| 20261220091713 | Server-only Trash expiry, compaction and deletion jobs. |
| 20261220093547 | Early-bind Auth identity references for Supabase Auth-schema permissions. |
| 20261220094344 | Emit one complete change group for a batch of expired Trash. |
| 20261220094419 | Resolve managed Auth RLS through narrow private boolean checks without changing Auth policies. |
| 20261220144702 | Bound label retirement with one explicit relationship-set marker in the same change group. |
| 20261221080000 | Devices, assignment, schedules and occurrences as versioned records. |
| 20261226120000 | Scheduled permanent deletion of notes after 30 days in Deleted. |
| 20261226150000 | Deliberate reopening of a completed reminder. |
| 20261227090000 | Named sessions, ending them, recovery sessions refused. |
| 20261227160000 | The same policy rules, asked once per query instead of once per row. |
| 20261227161000 | Daily cleaning of finished account deletions whose status can no longer be asked for. |
| 20261227200000 | Device name and country of a session, known devices, noted sign-ins, a new password ends every session. |
| 20261227201000 | Job every minute that hands due emails to the function `dayora-sign-in-notice`. Switches on `pg_net`. |

## Local tests

`python supabase/tests/local_stack.py start check` creates a new, empty database and applies all migrations in order. Then run the [database tests](TESTING.md#changes-of-server-sign-in-or-synchronization). Do this before any migration goes to a hosted project.

An applied migration is never edited and its file name never changed. A correction is a new migration. Do not repair the history by hand.

## Applying them to a hosted project

Read the exact project reference twice, look at the plan first, and keep a backup if the project holds data. The commands are in the [backend guide](SUPABASE_SETUP.md#2-database). A migration that fails leaves nothing behind, because each file runs in one transaction. Never use `migration repair`, a reset, or a manual change of the history.

`supabase functions download` overwrites the files in `supabase/functions`. Run it with `--workdir` on another folder.

Three parts can be switched off alone, without removing tables or columns:

```sql
select cron.unschedule('dayora-sign-in-notices');         -- no emails about new devices
select cron.unschedule('dayora-prune-deletion-status');   -- finished account deletions stay listed
drop trigger dayora_signed_in on auth.sessions;           -- sign-ins are not noted
```

## Database on the phone

Each account has its own SQLite file. Its version is separate from the server migrations above.

| Version | Since | Content |
|---|---|---|
| 1 | first version | Notes, outbox, conflicts, copy of the server |
| 2 | reminders and alarms | Reminders, outcomes, devices |
| 3 | rebuilt synchronization | `outbox.base`, `outbox.made`, `outbox.resolves`, `conflicts.choice`, `conflicts.seen`, `sync_state.checked` |

The step from 2 to 3 only adds columns, in one transaction. No row is removed or rewritten, except that waiting changes get the version they were made on where it is known for certain. Conflicts from before are looked at again at the next synchronization.

**An older version of the app cannot open a version 3 file.** It reports that the workspace cannot be opened and changes nothing.
