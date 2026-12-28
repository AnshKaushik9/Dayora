import { accountId, json, rpc } from '../_shared/dayora.ts';

const token = Deno.env.get('DAYORA_MAINTENANCE_TOKEN');

Deno.serve(async (request) => {
  if (request.method !== 'POST') return new Response(null, { status: 405 });
  if (!token || request.headers.get('Authorization') !== `Bearer ${token}`) {
    return new Response(null, { status: 403 });
  }
  try {
    const raw = await request.text();
    if (raw.length > 4096) return new Response(null, { status: 413 });
    const { accounts } = JSON.parse(raw);
    if (!Array.isArray(accounts) || accounts.length > 25 ||
        accounts.some((id) => typeof id !== 'string' || !accountId.test(id)) ||
        new Set(accounts).size !== accounts.length) {
      return new Response(null, { status: 400 });
    }
    let visited = 0;
    for (const account of accounts) {
      const trash = await rpc('purge_expired_trash', { p_account: account, p_limit: 20 });
      const sync = await rpc('compact_sync', { p_account: account });
      if (!trash.ok || !sync.ok) return json(503, { visited });
      visited++;
    }
    const status = await rpc('prune_deletion_status', { p_limit: 100 });
    return json(status.ok ? 200 : 503, { visited });
  } catch {
    return new Response(null, { status: 503 });
  }
});
