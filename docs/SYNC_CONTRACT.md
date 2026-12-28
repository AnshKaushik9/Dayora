# Synchronization, conflicts and retention

The server half is described in the [RPC contract](DATABASE_RPC_CONTRACT.md), the app half in the [rules of the app](#rules-of-the-app). SQLite supplies visible data. PostgreSQL is authoritative for accepted versions, identifiers retired by deletion, server deadlines and change order. Definitions and types live in the [data model](DATA_MODEL.md). Account admission and teardown are in the [account contract](ACCOUNT_ISOLATION.md).

## Local write and worker

```mermaid
sequenceDiagram
    participant UI as Notes UI
    participant DB as Account SQLite
    participant W as Scoped sync worker
    participant PG as PG mutation RPC
    UI->>DB: Check scope and local revision
    DB->>DB: Update projection and append outbox in one transaction
    DB-->>UI: Publish saved locally
    W->>PG: Authenticated immutable operation ID and expected version
    PG->>PG: Lock account, check receipt, validate and commit change
    PG-->>W: Result with version and change metadata
    W->>DB: Check scope, apply receipt and update acknowledged version
    W->>PG: Pull changes using committed cursor
    PG-->>W: Complete page and next cursor
    W->>DB: Reconcile projection and cursor in one transaction
```

1. Require active UUID/epoch and writable state at command boundary and DB transaction. Mutate rows plus outbox; commit together. The UI updates from watch queries after commit, with pending-sync state independent of autosave.
2. Single push worker per active scope. Maintain dependency order, including parent create before child; link only after both rows valid; remove children as part of terminal parents; later edits depend on predecessor results. Link operations can have two independent predecessors, one for each parent. Release an operation only when all required versions and edges have resolved. Bind the current server epoch and expected version before first send. When predecessor ACK updates a successor, do so only while it is still unsent. An operation once dispatched owns a stable ID and immutable envelope. Do not substitute current version on retry.
3. Coalesce only unsent compatible edits on the same entity with same lineage and no dependent op or externally observable semantic boundary. An unsent create may absorb edits. A never-sent create + delete graph may be removed together only when no other operation observed it. Preserve order for archive/restore/trash/purge and changes crossing dependency boundaries. Read-only failure or process restart leaves work queued. Treat `sending` as unknown outcome and retry the same ID and request until receipt or epoch recovery.
4. After session/admission check and useful connectivity, push/pull on launch, resume, reconnect and explicit sync. Background execution is optional in this milestone if safely scoped, never promised through a widget or uncontrolled worker. Pull before rebasing or resolving queued changes. Backoff transient failures exponentially with bounded jitter and capped delay, honor Retry-After; store attempt/outcome and permit manual retry. Transport errors keep edits; definitive validation failures become rejected; version mismatch becomes conflict; terminal deletion classification never auto-creates; auth problems block worker until same-user admission. Release worker lease on exit. An already-sent old-account request can commit at the server under the old identity. Its result cannot commit into a new scope.
5. In one local transaction apply success receipt, update shadow/acknowledged version, release dependencies, and preserve later optimistic edits by replaying/revalidating them against the accepted version. Do not overwrite current overlay with an older ack. A remote projection can report absence without a version when there is no prior entity. Represent that as no shadow row. Retired identities always resolve to a typed marker with a final version. An ack's change sequence is informational, never a pull checkpoint. Retain enough acknowledged metadata to reconcile dependent ops, then remove private payloads. Surface permanent validation/conflict as attention required.

## Server mutation and privileges

RPC derives owner from validated auth.uid() and verifies live Auth user and current account admission. Reject null or mismatched UUID, caller-supplied ownership, inappropriate entity or stage, and unknown fields. At the beginning take the account synchronization row lock and check deletion fencing. All account writes, triggers and maintenance jobs that create sync effects share this lock and transaction protocol. Lock through commit so assignment order is commit order for one account. Clients can never bypass version checks with table mutation. [PostgreSQL locking](https://www.postgresql.org/docs/current/explicit-locking.html)

Under lock, look up receipt by owner + op_id before accepting a new attempt. Return original content-free outcome only if immutable request fingerprint and scope match. Reject changed envelopes. Absent receipt requires matching current epoch, valid format, dependency/end-state checks, and expected server version for update, unlink, archive, restore or purge. Creates expect absence and reject retired keys. Server sets version 1 on creation and increments affected domain row versions atomically, using one commit-group sequence for all changed keys. Use server-owned timestamps. The transaction writes mutation, current projection, retired marker (when applicable), head, change group and receipt together, or rolls back. Return typed accepted, conflict, terminal, rejected, stale_epoch, auth_required or retryable results. Accepted result carries op, affected versions and commit sequence. On a conflict carry a bounded current same-owner projection or direct the client to a current scoped fetch. Receipt replay need not preserve an older remote note snapshot.

| Surface | Anonymous | Owner with current admission | Another authenticated account |
|---|---|---|---|
| Domain table SELECT | Deny | Deny direct access in recommended private-schema design. Scoped read RPC may return own projections. | Cannot select or get RPC rows for target account. |
| Domain INSERT | Deny | Deny direct. Mutate RPC may create under derived owner after validation. | Caller ownership overrides and cross-owner foreign keys rejected. |
| Domain UPDATE | Deny | Deny direct. Mutate RPC checks expected version, membership and immutable owner. | Target outside owner rejected without disclosing existence. |
| Domain DELETE | Deny | Deny direct. Authorized trash/link/remove/purge operations only after required checks. | Deny, same absence response. |
| History, feed, receipt and recovery/export | Deny | Own data only through RPC/app-controlled export. Private support tables have no direct grants. | Deny selection, cursor reuse, receipt lookup, export and recovery for another UUID. |
| Account deletion | Deny initiation. An already-issued status capability is narrowly scoped to generic operation status. | Own UUID only with confirmation and verified recent-auth proof. Administrative Auth deletion remains server-only. | Cannot specify another UUID or use ordinary session to read their job. |

Put both user-owned domain tables and support tables in private PostgreSQL schemas. Enable RLS with explicit owner predicates and live-account admission as defense in depth. Keep direct table grants revoked from client API roles. Expose only supported, scoped read and transactional mutation RPCs through a dedicated narrow role, with server-owned version checks and no authoritative owner ID supplied by clients. Define SELECT/DELETE predicates on existing owner and INSERT/UPDATE checks on proposed owner for the internal functions that require those actions. Grant only necessary actions. Use fixed search path with schema-qualified SQL, explicit execute grants, input validation and tested policies for non-bypass roles. If security-definer is needed, use a dedicated role without BYPASSRLS or table ownership, and require explicit authorization inside the function. Privileged reconciliation and account deletion use separate server-only paths, never client-supplied actor IDs. Verify email confirmation, account-deletion fence and same-owner relationship fixtures. RLS is tested in an isolated local Supabase with scoped SQL identities. [Supabase RLS](https://supabase.com/docs/guides/database/postgres/row-level-security)

## Normalized changes and relationship reads

This is the authoritative server-to-client contract. See the [RPC signatures](DATABASE_RPC_CONTRACT.md).

| Server record | SQLite reconciliation |
| --- | --- |
| Note header | Key by note UUID. Compare its own accepted version. A header update does not replace its items or memberships. Archiving or moving to Trash retains dependent data. |
| Checklist item | Key by item UUID and validate the immutable note relationship. Compare the item version independently. A child update can change completion or ordering without incrementing the header version. |
| Note-label membership | Key by the pair `(note_id,label_id)`. Link and unlink are explicit pair-version changes. A membership with `linked=false` updates the server shadow and is absent from the live relationship view. |
| Parent and label closure | A live item projection includes its parent note. A live membership projection includes both its note and label. A closure row is a current scoped projection. Merge it by its own version and do not interpret it as a complete child set. |
| Retirement and cascade | A retired item or label projection supersedes its live content. An accepted note retirement cascades item and membership removal locally even when the group lists the note only. A retired label cannot support any live membership. Treat `label_memberships_retired` as account-scoped complete relationship invalidation only with its matching terminal label projection. Individual unlink commands still have explicit pair keys. Keep retirement and unpublished overlays separate. |

Use `note_children` to retrieve a **complete current set** of a note's live items or linked memberships. Pin the returned account head on every continuation, with an item anchor of `(position,item_id)` or a membership anchor of `label_id`. Preserve the account scope, note and kind throughout. Treat the pages as a complete set only after `more=false` at that head. On `restart_required`, discard partial pages and start over. Apply set-based absence only to the server shadow for that relationship at an applicable head. If a newer accepted change is already present, reconcile at that newer state or restart. Never erase unpublished local work based on membership in a returned set.

## Cursor and full recovery

1. Bind every request and result to the verified project, account UUID and local scope epoch. The server compares the supplied cursor account with the authenticated owner. Treat server epoch, sequence, version and position as lossless decimal integers. Check the response's account and epoch before publication and recheck the local scope at commit. A stale response cannot access another account database.
2. For an incremental pull, fix the page upper watermark from the first accepted response and pass it on each continuation. Under the account lock the server returns complete commit groups ordered by sequence. A value may reflect a later accepted record version than its group sequence. Apply current projections by record key and version and continue through the fixed watermark. Never infer cursor progress from versions, timestamps or projected values. If a projection has no value, use known retirement and cascade facts. Do not invent a version or infer a complete child set.
3. Resolve parent/label closure before making a page visible. Apply remote shadow, retirement, local overlay changes and the accepted next cursor in one SQLite transaction. Validate ordered progress. If the response is inconsistent or the local transaction fails, keep the previous cursor. A retry can reobserve an earlier sequence with a newer projection. Equal observations are idempotent by key and version.
4. A stale epoch or cursor below the retained floor requires a snapshot. Pull may also return `snapshot_required` with reason `large_group` when one projected group cannot fit the response budget. If earlier groups fit, pull may first return those complete groups with `more=true`. The next request reaches the oversized group. Never increment the cursor based on the error.
5. Call `sync_state` to get a fresh start fence S from the current head and its epoch. For oversized projection recovery this puts the offending committed group at or before S. Scan profile, preferences, notes, items, labels and memberships into a private staging area using each returned keyset anchor. Snapshot pages observe current state under the same account gate. They can include changes newer than S, so the scan alone is insufficient. An insert behind a keyset anchor or a concurrent deletion appears in the replay after S.
6. After scanning, capture a final watermark H and replay complete groups from S through H into staging under the same epoch. If the floor or epoch invalidates the fence, or replay reaches another oversized group, discard staging and restart from a newly read head. The deployed API holds no snapshot lease. Bound automatic recovery retries and surface an explicit retry state if the scope keeps changing. Validate ownership and all dependent relationships before publication.
7. Atomically publish staging and checkpoint H. Preserve drafts, unsent outbox rows, dependency order and conflicts across failed or interrupted recovery. Reapply or rebase only provably compatible unpublished mutations against the new shadow. Quarantine conflicts and terminal references without reviving retired identifiers. A previously-dispatched operation has an immutable envelope: use a surviving receipt in the correct scope, reconcile against the recovered state or require review. Do not replay an old-epoch unknown outcome as a new create. A replacement operation ID is allowed only for explicit resolution or safely rebased unsent work under the current epoch.

The Drift worker implements staging, atomic publication and unpublished overlay recovery. Test evidence distinguishes scoped database tests, local HTTP, client regression fixtures and physical device checks. How to run them: [testing](TESTING.md).

## Conflicts

```mermaid
flowchart TD
    A[Server expected version mismatch] --> B[Keep local projection and base]
    B --> C{Changes provably independent?}
    C -->|Yes| D[Rebase once on current version]
    C -->|No| E[Persist competing values and block descendants]
    E --> F[Choose remote, keep both, or explicit merge]
    F --> G[Create new operation with current version]
    D --> H[Server mutation and new receipt]
    G --> H
    H --> I[Reconcile overlay and clear conflict payload when resolved]
```

| Case | Expected decision |
|---|---|
| Independent notes | Different keys proceed independently. Same-field different note title/body edits require compare/merge or keep both. Never pick the later device timestamp. |
| Disjoint same-note fields | Three-way merge only when known base and non-overlapping compatible updates permit it, with CAS on current remote version. Pin/archive independent of body if neither branch trashes the note and UI constraints remain valid. Competing pin/archive requests need explicit or documented field-level resolution, no accidental restore. |
| Checklist | Item UUID/version allows independent item edits. For shared item, unrelated field edits merge only with known base. Completion versus deletion preserves competing local edit for review, never silently revives item. Conflicting reorder of the same items or incompatible reorders require user choice. |
| Labels | Membership by note/label key merges independent pairs. Opposed changes to a pair, same normalized names or rename/delete need review. Cannot link a retired or foreign label. |
| Delete/update or restore/purge | Server hard retirement wins identity. Keep pending unique local content sealed where appropriate and offer save-as-new only with explicit authorized user choice. Soft trash versus edit is a conflict. Restore uses current version and must precede accepted purge. |
| Multiple offline changes | Replay dependency graph; unrelated keys continue. A stale generation or unresolved conflict blocks descendants only. Resolution uses new operation ID and latest remote version. Rebase successors transactionally or surface fresh conflicts. |
| Preferences and future scheduling | Preferences converge on latest server-accepted values after version rebase, without device-clock order. Competing schedules: see the rules below. |

Keep conflict base/local/remote only when needed; protect content with same account isolation. Accepting remote supersedes pending edit ops explicitly. Keep-both creates a new UUID and regenerates owned child IDs with legitimate label links. If retired content should be erased, remove shadow/search/cache and conflict copies unless the owner explicitly keeps a pending separate draft. Account deletion removes all local and live server content. Never use a hidden conflict store as a permanent archive.

### Rules of the app

Implemented in `lib/features/synchronization/reconcile.dart` and `conflicts.dart`. Nothing here decides by a clock.

| Situation | What happens |
|---|---|
| Both sides made the same change | Ends without a question |
| Different fields of one record, version the change was made on is known | Put together and sent with the current version |
| The same field with different values | The user decides |
| Version the change was made on is not known (changes from an older version of the app) | Every changed field that differs is asked about |
| Changed here, in Deleted there | The user decides. Keeping it here restores the note |
| Changed here, deleted for good there | The user decides. Keeping it here saves a new record with a new identity |
| Deleted here, changed there | The user decides. A mere move in a list does not count as a change |
| Deleted on both sides | Ends without a question |
| The same items moved to different places | One decision for the order of the whole list |
| New label with exactly the same name | Uses the one in the cloud, notes keep their label |
| New label with the same name in another spelling | The user decides about the spelling |
| Reminder or alarm | Type, date, time zone, repetition, days and on/off are one unit. Two different times are never mixed |
| A single alarm turned itself off after ringing, the other side set a new time | The new time counts |
| Outcome of a reminder, primary alarm device | No question |
| Preferences, alarm preferences | Follow the change that reaches the server last |

Keeping both is offered for the text of notes and for list items only, never for reminders or alarms. A decision counts only for the two versions that were shown. It is one transaction, it is repeated without effect, and it uses a new operation identity. Accepting the cloud version without a connection is stored as an intention: the changes made here stay until the cloud version was read again and is still the one that was shown.

## Retention and recovery

Trash deadline is authoritative server acceptance time plus 30 × 24 hours. Offline trash immediately hides locally and reserves a pending command; first accepted delete starts authoritative retention. Date labels may show provisional local time before acknowledgement. Offline restoration can retract an unsent trash op or queue restore after it. Server validates restore before purge using its clock and expected version. Clock changes cannot cause irreversible local deletion. Automatic purge runs server-side and allocates a consistent deletion group. Manual permanent delete is explicit and terminal after success; UI can hide immediately with pending status but must avoid asserting cloud erasure until acknowledgement. Treat stale restores or edits after purge as conflict/terminal, with authorized save-as-new if there is independent unpublished content.

Permanent delete removes note and item content and joins in live stores, cleans caches/indexes/queued content that is no longer retained intentionally, and leaves minimal retired ID/version and feed metadata only. Keep feed and receipts through the owner-approved initial 90-day server retry/recovery window. Logical tombstone projections cover at least that window. Compact old feed, receipts and scrubbed shells in one account-locked transaction with floor/epoch advance. Retain a compact retired ID barrier for the account lifetime, independent of both the 30-day Trash retention and feed retention. This prevents stale client creates after cursor reset. A long-offline device must stage a full resync and rebase/quarantine unpublished work before uploading. Cloud backup deletion timing follows service policy separately.

## Schedule synchronization

Stage schedules before their occurrences. Assignment and device rows share the account commit sequence. A pending primary assignment cannot authorize local ringing. The previous device can continue under its last verified policy while disconnected. Warn before transferring. The rules for a transfer are [below](#primary-alarm-device). Deletion is a terminal schedule projection. An occurrence completion applies only to that occurrence. It is final for ordinary updates; only `occurrence.save` with `"reopen": true` and an open state takes it back (`20261226150000`). The flag is not stored. A completion carries `before`, the state that undoing it returns to. Moving a reminder to a later date sends two changes per completion: `reopen` into `scheduled`, then `cancelled`.

## Primary alarm device

Client behaviour only. Commands, server schema and rights did not change.

- `assignment.save` may name any active device of the account and needs `confirm_transfer: true`. The version check allows one of several simultaneous choices.
- Every device writes a report into its own `device` record: `name`, `kind`, `os`, `app`, `applied` (version of the assignment it has carried out), `rings` and `ready` (Android allows alarms). It is written after the alarm engine has accepted the alarms, and only when something changed.
- A transfer is confirmed when the chosen device is active, `applied` has reached the version of the assignment and `ready` is true. A record without `applied` comes from an older version of the app, which can only have chosen itself; it counts as confirmed.
- The previous device keeps its alarms until then. An alarm that rings, is due or is snoozed there stays until it ends.
- An unsent choice neither starts nor silences an alarm.
- Refused edits that need no user: a choice of the alarm device yields to the server. A device repeats its own registration. For `occurrence.save` without `reopen`, `completed` wins, then `delivered`, `snoozed` or `dismissed`, then the rest. Everything else still becomes a conflict.

## Checklist items in the app

Client behaviour only. Commands, server schema and conflict rules did not change.

- An item without text is an ordinary item. It is stored with `item.create` or `item.update` and stays until `item.remove`. The hosted schema already accepts empty `content` (default `''`), so no migration was needed. The app no longer removes such items by itself. A list without a title and with nothing but empty items is still discarded on leaving, like every empty note.
- A new item gets the middle between its neighbours as `position`. The list is numbered again in steps of 1024 only when there is no whole number left between them.
- Dragging writes nothing. Letting go writes one `item.update` with the new `position`.
- The row appears first and is stored right after, through the same transaction and outbox as before. If storing fails, the row stays with its text, or the moved item goes back, and the editor says so.
- Changes from other devices are merged by item UUID. The text that is being typed and a list that is being dragged are never replaced.
