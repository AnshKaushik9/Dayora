# Dayora cloud database schema

The [migrations](DATABASE_MIGRATIONS.md) are the schema authority. The [data model](DATA_MODEL.md) owns the SQLite representation and the outbox. All database timestamps are server-assigned `timestamptz`. Domain versions start at 1. RPCs serialize large counters and ranks as decimal strings.

```mermaid
erDiagram
    AUTH_USER ||--o| PROFILES : owns
    AUTH_USER ||--o| USER_PREFERENCES : owns
    AUTH_USER ||--o{ NOTES : owns
    AUTH_USER ||--o{ LABELS : owns
    NOTES ||--o{ CHECKLIST_ITEMS : contains
    NOTES ||--o{ NOTE_LABELS : tagged
    LABELS ||--o{ NOTE_LABELS : tags
    AUTH_USER ||--o| ACCOUNT_SYNC_HEADS : admits
    ACCOUNT_SYNC_HEADS ||--o{ SYNC_CHANGES : sequences
    ACCOUNT_SYNC_HEADS ||--o{ SYNC_RECEIPTS : records
    ACCOUNT_SYNC_HEADS ||--o{ RETIRED_ENTITIES : tracks
    ACCOUNT_DELETION_JOBS }o..|| AUTH_USER : "survives deletion without FK"
```

| Private domain table | Key, core fields and notable constraints |
| --- | --- |
| profiles | Auth UUID PK, nullable display_name up to 120 Unicode scalar values. Auth FK restricts deletion while data exists. |
| user_preferences | Auth UUID PK, controlled appearance identifier with Follow system as default. |
| notes | Composite account/note UUID PK, text or checklist kind, title up to 500 scalars, body up to 100,000, empty body for checklists, color allowlist, pin, archive, Trash and paired deadline. Active/pin, Archive and Trash partial indexes and global deadline lookup. |
| checklist_items | Composite account/item UUID PK, immutable composite note FK, content up to 2,000 scalars, completion, nonnegative bigint position and optional removal time. Parent index orders by rank and item UUID. |
| labels | Composite account/label UUID PK, name up to 80 scalars, canonical name key, removal time and partial unique per-account live name. |
| note_labels | Account/note/label UUID PK, composite note and label FKs, linked bool and reverse membership index. Parent purge cascades to dependent rows. |

Each domain row includes `version bigint` and `created_at`/`updated_at`. PostgreSQL UTF-8 `char_length` measures Unicode code points permitted in SQL text. App callers must send valid Unicode scalar strings. Labels trim the Unicode White_Space set at their ends, normalize to NFC and apply embedded Unicode 14.0.0 full default case folding followed by NFC. The key uses `C` collation for deterministic equality. The server preserves trimmed display casing and rejects over-limit input without slicing.

| Private infrastructure table | Primary key and lifecycle |
| --- | --- |
| account_sync_heads | Auth UUID PK, admission state, bigint head, low-watermark and epoch, timestamps. Auth removal cascades this gate only after the domain restrictions are cleared. |
| sync_changes | Account plus commit sequence PK, affected-key JSON, recorded timestamp. Stores no historical note text. |
| sync_receipts | Account plus operation UUID PK, positive epoch, 32-byte request digest, bounded result metadata and creation time. Indexed for retention pruning. |
| retired_entities | Account/type/UUID PK, final version, retirement sequence and time. Barriers remain until account teardown. |
| account_deletion_jobs | Account plus request UUID PK, at most one active job per account, digest and expiry, revision, timestamps and retry code. The status row survives Auth deletion. |

Trash lasts 720 hours from server acceptance and preserves archive and pin. Receipt/feed retention starts at 2,160 hours. Compaction advances floor or epoch as needed before deleting metadata, without dropping retirement IDs. See [SQL migration inventory](DATABASE_MIGRATIONS.md) and [RPC contract](DATABASE_RPC_CONTRACT.md).
