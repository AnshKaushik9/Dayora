# Dayora database authorization

The Data API routes only `dayora_api`. `dayora_domain` and `dayora_internal` remain private. Anonymous calls and the private schemas are refused. The database applies RLS and immutable account ownership to all eleven Dayora tables. Account-bearing relations share composite ownership keys. The protected admission row and verified live Auth identity are checked before runtime functions operate. The Supabase gateway enforces the project's token verification. SQL consumes `auth.uid()` and verifies the corresponding live confirmed Auth account.

| Role | Dayora boundary |
| --- | --- |
| PUBLIC and anon | No Dayora application function execution and no private schema access. |
| authenticated | API schema usage and explicit app RPC EXECUTE only. The token identity cannot be overridden by an input argument. Account IDs passed for cursor validation must match derived ownership. |
| service_role | API schema usage and explicit server-only maintenance/deletion RPCs without direct grants on Dayora tables. The platform role remains privileged outside this scope and belongs on a trusted server only. |
| dayora_rpc | NOLOGIN, no inheritance or BYPASSRLS, owns app RPCs and has scoped table privileges through private schemas. Under RLS it can access only the verified active account. Head updates are column restricted. |
| dayora_gate | NOLOGIN with limited head reads. Owns the small admission and Auth-existence functions. Two private boolean bridges owned by the migration administrator handle Supabase-managed Auth RLS. One checks the current caller only, and the other answers existence to the deletion worker through the gate. Their grants do not expose Auth rows or allow changes to Auth. No application table mutation. |
| dayora_worker | NOLOGIN with Dayora worker policies and explicitly restricted maintenance functions. No Auth admin mutation privilege. |
| Triggers of Supabase Auth | `dayora_password_changed` on `auth.users` ends the sessions of the account, `dayora_signed_in` on `auth.sessions` notes a sign-in. Both write only to Dayora tables. A failure of the second one never stops a sign-in. |
| Migration administrator | Owns tables/schemas. The three definer roles own no tables and grant no membership to ordinary API roles. |

Definer entry points fix search_path, schema-qualify objects and use explicit grants. Owner invariants are applied independently of exposed entry points. Private support helpers have explicit execution privileges and no client schema or function grant. Dayora's SQL does not change unrelated platform table privileges or Auth behavior.

Deletion fences admission before content cleanup. The server function verifies recent authentication and explicit destructive authorization before calling `deletion_begin`. An old authenticated context fails ordinary admission after fencing or Auth removal. Only a digest of the deletion status capability is stored. Auth deletion runs in the server function `dayora-account-delete`. Backup retention follows the service policy. [Account isolation](ACCOUNT_ISOLATION.md)
