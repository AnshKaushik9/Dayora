# Account isolation and session lifecycle

The [database authorization implementation](DATABASE_SECURITY.md) enforces verified account admission and deletion fencing. The app implements the account lifecycle and offline access below. The approved identity is the authenticated Supabase user UUID. This is the contract the implementation was built from.

## Identity and provider boundaries

Supabase Auth owns the UUID, credentials, email and verification state, linked provider subjects and session/revocation state. Dayora profile owns display name and product-facing preferences only. Never authorize via email, handle, provider name, editable claims or profile metadata. Changing email or password preserves the UUID and its records. Dayora stores no passwords. Scope local identity to the pinned project plus UUID so development and production cannot share files.

| Flow | Contract |
|---|---|
| Register and verify | Online registration begins a public pending verification flow. Confirmation callback alone grants no storage access. Resolve a valid verified session for the expected project after completing the protocol. Resend and edit email without exposing whether an account exists. |
| Google | Verify the provider result through Supabase Auth, then use the returned UUID. Cancelled sign-in leaves current authorization unchanged. Never import, merge or migrate data based on email comparison. |
| Link provider | Entry from an authenticated account only, with recent authentication and explicit confirmation. Complete the provider challenge through Auth. Require the resulting account UUID to equal the active UUID. A provider bound to a different UUID requires a supported recovery path, never a client-side merge. Block launch of Google sign-in until provider-side same-email behavior is verified and approved. Supabase documents automatic same-email identity linking, which happens upstream and cannot be prevented by a client-side UUID check. If the deployed policy does not meet owner expectations, keep the provider disabled pending a supported decision. [Identity linking](https://supabase.com/docs/guides/auth/auth-identity-linking) |
| Password recovery/change | One-use, expiring, intent-bound callback. Recovery session stays in a password-reset-only route with no data scope until reset and normal session validation finish. Use Auth for password change and recent authentication. Revalidate affected sessions and apply configured server revocation policy. Never log a URL, code or password. |
| Persistent login | Restore a securely stored Auth session only after bootstrap resolves the project, user UUID and local eligibility. Online refresh and account admission precede private routes. |
| Expiration/revocation | Expired access token cannot call cloud services. Definitive refresh rejection, confirmed revocation, deletion or invalid identity immediately fences and closes private data. Stale responses from a previous account cannot change the current one. |
| Switch/logout | Explicit local sign-out fences private visibility before releasing resources. Next identity must authenticate online. Retained data only opens when the same UUID is authorized again. |
| Reinstall/recovery | No sensitive data is restored by Android backup or device transfer. Authenticate online and hydrate server state and owned Notes. Unpublished changes lost with the local install are unavailable from the cloud. |

## State and route contract

One app-scope Riverpod coordinator owns the state and a monotonically increasing in-process scope epoch. State carries project, UUID and epoch only after identity resolution. Build one GoRouter with a refresh adapter subscribed to the coordinator. Redirect synchronously from resolved state. Root splash renders a blank/public loading shell with no previous account providers. Allow only typed, approved private deep links deferred for the same UUID; consume once after admission. Verify callback origin, allowed redirect, expected purpose, protocol state/PKCE and exchange freshness. Persist only a bounded secure callback journal if required for cold start. After a cancelled, interrupted or stale callback return to the correct public recovery flow. A callback cannot approve account switching. A password recovery session is an access-limited route context under Signed out or Reauthentication required. Its completion must re-enter admission before any account data can be shown.

| State | Routes and feedback | Private display / DB | Local writes | Sync and transitions |
|---|---|---|---|---|
| Initializing | Splash/loading, retry on failure | No / closed | No | No. Resolve session then Signed out, Pending verification, Authenticated, Offline authorized or Reauthentication required. |
| Signed out | Welcome, sign-in, register, recovery | No / closed | No | No. Verified session admits a scope, or awaits verification. |
| Pending verification | Verification help, resend, sign-out | No / closed | No | No. Valid confirmed session or Signed out. |
| Authenticated | Authorized private routes, account settings | Yes / matching database after ready barrier | Yes | Allowed after online admission. Refresh, offline fallback, switch or deletion. |
| Offline authorized | Same private routes, explicit offline/queued indicators | Yes / previously verified UUID with eligible cache | Yes | No. Reconnect triggers refresh and admission. |
| Refresh in progress | Private shell only for already admitted same scope, otherwise splash | Existing admitted scope only / same | Existing admitted scope only | Pause new cloud requests. Success returns Authenticated. Transport failure can return Offline authorized. Definitive rejection closes scope. |
| Reauthentication required | Public sign-in or limited reset flow, retained-work notice without content | No / closed | No | No. Same-UUID verified login can restore, another UUID goes through switch. |
| Account switch in progress | Exit confirmation before fencing, then public loading | No after commit / close old before opening new | No after fence | No new work. Resolve next identity or Signed out on failure. |
| Account deletion pending | Confirmation/retry status screen after request begins | No / closed or sealed | No user writes | No ordinary sync. Deletion control only. Durable retry or authoritative complete. |
| Account deleted | Public confirmation and sign-in | No / wipe or blocked pending local wipe | No | No. New registration may create a new UUID. |
| Recoverable auth error | Public retry, explain connectivity or callback failure | No / closed | No | No. Retry bootstrap/auth. An admitted user's transient outage transitions to Offline authorized instead. |

```mermaid
stateDiagram-v2
    [*] --> Initializing
    Initializing --> SignedOut
    Initializing --> Authenticated
    Initializing --> OfflineAuthorized
    Initializing --> ReauthRequired
    Initializing --> RecoverableError
    SignedOut --> PendingVerification
    PendingVerification --> Authenticated
    PendingVerification --> SignedOut
    SignedOut --> Authenticated
    Authenticated --> Refreshing
    OfflineAuthorized --> Refreshing
    Refreshing --> Authenticated
    Refreshing --> OfflineAuthorized
    Refreshing --> ReauthRequired
    ReauthRequired --> Authenticated
    RecoverableError --> Initializing
    Authenticated --> Switching
    OfflineAuthorized --> Switching
    Switching --> SignedOut
    Switching --> Authenticated
    Authenticated --> DeletionPending
    DeletionPending --> Deleted
    Deleted --> SignedOut
```

## Offline authorization

Recommended local eligibility record is written only after online verification and admission. Bind it to project, UUID and a previously authenticated installation. Store last verified server time for diagnostics and retention estimation, plus whether explicit logout, a detected revocation or deletion has withdrawn eligibility. First login, linking, new account admission and credential recovery are online only. After eligible offline restart, open only the matching database. Access-token expiry and elapsed offline time alone do not invalidate this local authorization. Do not apply an arbitrary offline deadline or extend authorization based on device clock changes. A missing/corrupt marker or mismatched installation requires online reauth. Known revoked, logged-out or deleted state always wins. Local browsing can continue during a transient validation outage, while cloud operations stay paused. Offline devices cannot learn of a new server revocation. On reconnect verify session and account admission before push/pull, fence immediately on definitive rejection, retain pending edits sealed, then recover only after validating the same UUID. [Supabase session behavior](https://supabase.com/docs/guides/auth/sessions)

## Local database lifetime

Recommend a separate database per account, plus a small private installation ledger with no note content. A shared partitioned SQLite file would simplify migrations and reduce overhead. It makes every join, index, query, stream and migration an isolation boundary and complicates reliable purge. Per-account files duplicate small schema metadata and require per-file migration, but reduce cross-owner query paths and permit safer close, quarantine and deletion. Resource recommendation is one open account database and one active account worker. Inventory sizes, defer idle-account migration, and surface storage pressure without evicting unsynced records.

Path is private no-backup root / pinned project directory / canonical lowercase UUID / dayora.sqlite. Parse UUID, require normalized form, fixed project mapping and resolved path containment. Open only after authorization. Validate local singleton owner row against the scope before exposing any provider. A per-file open lock prevents duplicate migrations. Initialize or migrate atomically, with foreign keys enabled per connection. Failed migration seals the file, presents recovery instructions, and preserves unsynced data. Clean SQLite WAL/SHM, indexes and other sidecars with the file only after closing all connections. Cache directories, file references, jobs and network requests carry the same project/UUID.

```mermaid
flowchart LR
    A[Verified session or eligible offline cache] --> B[Validate UUID and private path]
    B --> C[Open lock and migrate]
    C --> D[Publish UUID and epoch keyed ProviderScope]
    D --> E[Fence and hide private UI]
    E --> F[Cancel work and drain assigned writes]
    F --> G[Dispose isolate and close database]
    G --> H[Seal retained data or remove authorized files]
    H --> I[Resolve next identity]
```

Each async operation captures immutable scope, DB handle and session. It checks the epoch before dispatch and again at each awaited completion and transaction commit boundary. Never dereference a mutable current-db pointer inside a worker. Scope teardown fences UI first, then cancels streams, timers, network work and account-tagged watchdog jobs. Await bounded transactions already in commit on their own file. Late replies may have committed on the server under A and will be reconciled only by A with the original operation ID. They cannot target B. After process death an installation transition journal defaults to closed until resolved. Keep provider families keyed by scope, remove private navigator stacks and clear editor draft/search/image caches; retain shared theme style without account data. Future background tasks must verify both captured account and persisted generation or no-op, with credentials for that account only.

## Logout and switching

Before committing logout/switch, show count of pending edits and conflicts. Choices are sync and verify acknowledgement, keep drafts sealed for same-UUID recovery, explicitly discard unpublished edits with irreversible confirmation, or stay. This also works offline with sync disabled. Freeze writes before capturing the final exit barrier and reconcile any outcome that was already submitted on the old account. Persist sign-out intent and withdraw offline eligibility before credential removal. Online logout attempts the configured server sign-out scope. Offline logout is local only, with truthful UI and no retained refresh token just to promise later revocation. Preserve sealed drafts if chosen. Explain server-accepted changes cannot be undone by discarding local drafts. No other UUID can access retained databases. Cancel/suppress old native production notifications/alarms and scheduled jobs using the account-scoped future contract before opening the next scope. Keep debug POC independent.

## Account deletion

Require online operation, explicit destructive confirmation, recent same-UUID reauthentication, and an explicit choice to sync or discard unpublished edits. Never lose edits implicitly. Offline may save a cancellable local intent and explain that no server deletion has started. Never replay an irreversible deletion automatically on reconnect.

Recommended server endpoint derives UUID from validated Auth and verifies a short-lived, single-use, purpose-bound recent-auth proof bound to UUID/session. It accepts an idempotency ID, not a target user ID. Under the same account lock as sync, persist deletion request, mark account deleting, deny regular reads/writes/sync and then perform cleanup plus Auth administrative deletion using server-only privileges. Separate stages are durable: requested, fenced, data-cleared, auth-deleted, completed or retryable. Revoke sessions where available; always enforce server-side admission so a still-valid old access token cannot reach data. Verify credentials or proof again for new operations. A worker retries known partial steps with the operation ID and leaves the account fenced. Because Auth deletion may make status inaccessible to normal Auth, bind a platform-generated opaque status capability to the deletion request. Persist it securely on the initiating device before the first call, so a lost initial acknowledgement followed by Auth deletion cannot strand status recovery. The server accepts only the same capability for an idempotent retry, compares protected values and confines the status response to generic phase/result. Expire it after a bounded retry window. Store only its protected server representation and a minimal deletion receipt, without private content. Never display success before authoritative verified result. If admission/mutation fencing cannot be confirmed, retain pending status and suspend access rather than guess. Cloud backup retention follows documented service policy and is distinct from live deletion.

Local cleanup uses an idempotent journal: suppress future native production delivery, close DB, purge DB/WAL/SHM and search/cache/staging files, delete session and authorization marker. If cleanup fails, leave the scope fenced and retry without displaying private data. Other online devices are rejected at admission or revocation. Disconnected devices can only learn the result when they reconnect. Reinstallation requires fresh login and cannot recover a deleted account.

## Storage policy

| Data | Recommended placement |
|---|---|
| Access/refresh and link/callback material | Secure-storage adapter backed by Android Keystore, private ciphertext and atomic session replacement. Never store in Notes DB, ordinary preferences or logs. Only active session retained. |
| Eligibility, active selector, exit/deletion journal | Private no-backup storage with protected contents, installation binding and no data payloads. Selector is a hint, never authorization. Minimize metadata and protect any status capability like a token. |
| Notes, outbox, conflict and indexes | Private no-backup account directory. SQLite sandboxing is not database encryption. Threat model unlocked/compromised devices separately. |
| Android backups | Explicitly exclude databases/WAL/SHM, secure storage, account registry, pending operations, sync/search caches and future native scheduling from cloud backup and device transfer. Verify legacy fullBackupContent and Android 12+ dataExtractionRules as appropriate, plus a real restore/transfer test. [Android backup guidance](https://developer.android.com/identity/data/autobackup) |
| Public configuration | Project URL and publishable key may be in APK, plus public OAuth client IDs and redirect identifiers. Enforce authorization with RLS/RPC. Never ship service role/secret keys, provider secrets, SMTP credentials, signing keys or database connection strings. [Supabase keys](https://supabase.com/docs/guides/getting-started/api-keys) |

Recommend private no-backup SQLite initially, contingent on an accepted threat model. Database-level encryption can add protection against offline file extraction, with key recovery, migration, FTS, native binary/ABI size and performance costs. It does not defend against a compromised running app. Decide before data migrations and verify on physical API range if selected. Never claim encryption before implementation. Log coarse event codes only, without note content, user email, tokens, redirect URLs, private file paths or user identifiers.


### Android implementation notes

The account store opens one Drift SQLite file per verified project and UUID under Android's no-backup directory. Foreign keys are enforced and the file holds its immutable owner identity. Session and eligibility live in environment-scoped Keystore-backed storage. The SQLite file is app-private and does not have independent database-file encryption. Closing a scope fences callbacks and sync transport before another account can open. Local sign-out retains the isolated unpublished outbox and clears credential/eligibility markers.


## Account recovery and exports

While a pending deletion journal exists, the app routes to a protected deletion status screen and keeps the account scope closed. A retry checks the existing status and reauthenticates the original account. The request and capability are reused. A failed or ambiguous reply leaves access fenced.

Export uses an explicit field allowlist and a transaction on the active local database. When the Android file picker returns, the export checks the active scope before reading and again before writing. JSON format 1 and Markdown include local changes and Trash. Credentials, native device IDs, account identifiers and sync metadata are excluded.

Sharing requires confirmation after a successful save and a still-active account. Android receives the chosen document URI with a read grant through the system chooser. The bridge clears its reference after use. Files saved outside Dayora and copies sent to others are outside account cleanup.

## Session end and account change

Covered by the tests with a local Auth server and by the database tests, see [testing](TESTING.md).

- Closing order: the account store is fenced in the same step, then native schedules are revoked, the database closes, credentials are removed and the server session is ended when it can be reached. Messages on screen and decoded pictures of the old account are dropped.
- After signing out, the database and device-only pictures stay in the protected files of that account, also unsynced changes. Only the same account opens them again. Only account deletion erases them.
- If the **server** has ended the session, for example after a new password, the synchronized database is removed. It stays when something in it was not synchronized. Pictures always stay. An unfinished check, a missing connection or a server error never removes anything.
- Signing out without a connection leaves the server session open until it expires. It can be ended from another device under Active sessions.

### Sessions of other devices

- Registered alarm devices and signed-in sessions are separate lists. A registration does not prove a sign-in.
- Ending one session needs a sign-in of the last five minutes and is decided on the server: with the password, or with Google when the account has no password. It is recorded in `dayora_internal.account_sessions`; `auth` tables are only read. From then on every Dayora function and policy refuses that session.
- The ended device removes its credentials when it next connects. While it is offline it keeps its offline access, and its alarms may still ring. Its Supabase Auth session itself ends at that moment, not earlier.
- Until then the ended session can still call Supabase Auth directly. It can set a new password, which then signs in normally. The deletion function refuses it. "Log out of all other devices" ends the sessions in Supabase Auth and has no such gap.
- A session from a recovery code is refused by every Dayora function. Only a new sign-in with the new password opens data.
- The list shows model, Android and Dayora version, sign-in time and last activity. Also the device name and the country, if the server knows it. A session that never registered appears as "Unknown device".
- A new password ends every session on the server, the current one too.

### Same email address with password and Google

Observed on a hosted project in December 2026: a password account that later used Google with the same address stayed one account with two sign-in methods. Another Google address became a separate account. Check this again on every new project before offering Google sign-in.
