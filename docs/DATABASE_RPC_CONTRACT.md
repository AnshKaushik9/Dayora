# Dayora database RPC contract

The functions live in the `dayora_api` schema. Use the generated SQL signatures as the source for parameter names and required fields. PostgreSQL receives UUIDs as canonical strings and safe bigint input as decimal strings where the client has no lossless number type. Version, cursor and rank outputs are decimal strings. No ordinary mutation accepts an authoritative owner argument.

| Authenticated function | Request and result |
| --- | --- |
| establish_account() | Idempotently creates admission, profile and preferences for a verified active account. Returns accepted with account, head, epoch and floor, or auth_required. |
| get_entity(kind, id, parent) | Returns a single scoped domain row or retirement summary. For profile/preferences IDs are absent. For item and membership use parent note ID and item/label ID. Foreign and absent identifiers are indistinguishable. |
| note_children(note, kind, head, after_id, after_position, limit) | Keyset page of a note's live items ordered by rank/ID, or active memberships ordered by label ID. Echoes the head for complete-set reads. A head change requires a new scan. |
| mutate(op_id, epoch, command, id, parent, expected, body) | Immutable operation UUID/envelope, fresh epoch, record UUIDs, expected version for edits and a command-specific JSON object. Accepted returns change_seq and single-row version where applicable. |
| sync_state() | Current account, epoch, committed head and retained floor. |
| pull(account, epoch, after, upper, limit) | Validates account and cursor, returns an ordered page of complete groups, current projections/retirement markers, next cursor and fixed watermark. Reuse returned upper until more=false. |
| snapshot_page(account, epoch, start, kind, after_id, after_parent, limit) | Keyset scan for one of profile/preferences/note/item/label/membership under the start fence. Membership uses the composite anchor (note ID, label ID). Capture a final head from sync_state and replay through it before publishing staged data. |

## Mutation commands

- `profile.update` with display_name and `preferences.update` with appearance target the per-account singleton.
- `note.create` supports kind, title, body, color_id and pinned. `note.update` accepts title, body and color_id. `note.pin` and `note.archive` take pinned and archived respectively. `note.trash`, `note.restore` and `note.purge` take an empty body with the current expected version.
- `item.create` needs an owned checklist note and a decimal-string position. `item.update` accepts content, completed and position. `item.remove` uses an empty body. `item.reorder` takes the note ID as id and a body with up to 50 `items`, each containing id, expected and position. The two counters are strings. All versions are checked before any reorder writes.
- `label.create` and `label.update` take name. `label.remove` takes an empty body and unlinks affected memberships atomically with a fixed-size change group. `membership.link` and `membership.unlink` use label ID as id and note ID as parent, with the current pair version when a pair exists.

For example, a new text note uses a new operation UUID and note UUID, command `note.create`, current epoch, null parent and expected, and body `{"title":"Example"}`. For the same request after a lost acknowledgement, send the identical envelope. `conflict` carries current version where appropriate. `terminal` means the owned identifier is retired. `rejected` includes a bounded reason. `auth_required`, `stale_epoch` and `retryable` call for credential admission, resync, or retry respectively. A unique operation ID cannot change payload. Transient outcomes are evaluated again; deterministic operation results persist during the receipt window.

## Projections, cursors and bounded recovery

Changes are normalized. A note header, each item and each membership carry independent versions. Live items include parent note closure. Live memberships include note and label closure. Archive and Trash preserve children. Note purge removes children and memberships by cascade and records terminal identities. Use `note_children` for a complete current set at one account head. A stale head returns `restart_required` without records. Restart from an unanchored request and keep incomplete relationship sets out of the published shadow.

`pull` returns at most 50 complete groups. `snapshot_page` and `note_children` return at most 100 rows. Pull and snapshot use a roughly 2 MiB projection budget. If a pull page reaches its budget, preserve the returned `upper` and continue from the last returned `after`. If the first pending group alone exceeds the budget, the response is `snapshot_required` with reason `large_group`, epoch and floor. It contains no groups or new cursor. Read the fresh head from `sync_state()`, stage all entity kinds starting at that fence, and replay changes through a final head. A run that loses its scope or retained fence must restart without publishing partial state. [Authoritative SQLite reconciliation contract](SYNC_CONTRACT.md#cursor-and-full-recovery)

## Label retirement marker

Migration 20261220144702 emits the label retirement key and `label_memberships_retired` for the same label and final version in one committed group. The marker projects as `{"retired":true,"version":"…","scope":"label_memberships"}`. It replaces the per-pair key list for this command. The server still increments every affected pair version in the same account-locked transaction. Individual link and unlink commands retain their explicit pair keys.

On pull, require an authoritative sibling label retirement with the same ID and version. Remove that account's set from live and staged projections. Preserve unpublished edits as conflicts. Snapshot membership pages omit the retired label's pairs. Previously dispatched attempts and receipts are immutable, including rejections recorded before the forward migration. The 256 KiB metadata cap remains for other commands.

## Sessions

For signed-in users. The second half exists since migration `20261227200000`.

- `register_session(p_device, p_name, p_kind, p_os, p_app)` names the present session; optional since then: `p_label` (name of the device) and `p_proof` (secret of the device, 32 to 128 characters, kept as a digest). The country is taken from the connection.
- `session_state()` answers `active` or `revoked`, with `reason: "password"` after a new password. It also works for an ended session as long as its token has not expired.
- `list_sessions()` also returns `label` and `country`.

## Service-only functions

`sign_in_notices_claim()` lends due emails to one caller for a few minutes, `sign_in_notice_sent(p_id)` closes one. Used only by the function `dayora-sign-in-notice`.

`purge_expired_trash` and `compact_sync` run bounded account maintenance with the same row lock as mutations. `dayora_internal.purge_due_trash` calls the purge for every active account with expired notes, up to 100 notes each, and pg_cron runs it every 15 minutes (`20261226120000_dayora_trash_schedule.sql`; on the hosted project since 27 December 2026). `compact_sync` is not scheduled yet. The local account-deletion Edge handler verifies recent password authentication and explicit deletion intent before `deletion_begin` fixes the request, capability digest and admission fence. `deletion_clear` removes live data and sync metadata idempotently. `deletion_retry` records a bounded error code without losing the durable phase. `deletion_finish` requires authoritative Auth removal by the trusted worker. `deletion_status` requires the bound capability and returns generic state, revision and retry reason. The local Edge status handler can resume a fenced job only after its existing capability is validated. An unknown request cannot start deletion through status. The initial status window is seven days. `prune_deletion_status` removes expired completed jobs in bounded batches. Until M5.3 nothing called it; `20261227161000_dayora_deletion_status_schedule.sql` runs it once a day, on the hosted project since 27 December 2026. Ordinary accounts cannot execute these functions. [Database security](DATABASE_SECURITY.md)

## Schedule extension

Migration 20261221080000 adds schedule.save, schedule.delete, occurrence.save, device.save, assignment.save and delivery_preferences.save to mutate. Only an admitted account can read projections. Occurrence keys include the schedule parent. Schedule deletion leaves a disabled tombstone and preserves history. Assignment requires a registered active device, the current version and explicit transfer confirmation for a change. Migration 20261226150000 lets `occurrence.save` with `"reopen": true` change a completed occurrence back to scheduled, delivered, snoozed, dismissed, missed or blocked; without it a completed occurrence is still refused. It is on the hosted project since 27 December 2026. Older clients lack schedule support and may pause when pulling new keys.
