import { accountId, json, rpc, service } from '../_shared/dayora.ts';

const capability = /^[A-Za-z0-9_-]{43,128}$/;

// The password, or the provider when the account never had a password.
function recentSignIn(verifiedToken: string, identities: unknown): boolean {
  // Auth must validate this exact bearer token before this claim is read.
  const part = verifiedToken.split('.')[1];
  if (!part) return false;
  try {
    const standard = part.replace(/-/g, '+').replace(/_/g, '/');
    const claims = JSON.parse(atob(standard.padEnd(Math.ceil(standard.length / 4) * 4, '=')));
    if (!claims.session_id || !Array.isArray(claims.amr)) return false;
    const now = Math.floor(Date.now() / 1000);
    const method = Array.isArray(identities) && identities.length > 0 &&
        !identities.some((identity) => identity?.provider === 'email') ? 'oauth' : 'password';
    return claims.amr.some((entry: { method?: unknown; timestamp?: unknown }) =>
      (entry?.method === 'password' || entry?.method === method) && typeof entry.timestamp === 'number' &&
      entry.timestamp <= now + 30 && now - entry.timestamp <= 300
    );
  } catch {
    return false;
  }
}

async function continueDeletion(args: { p_account: string; p_request: string }): Promise<Response> {
  const clear = await rpc('deletion_clear', args);
  if (clear.ok && clear.data.status === 'completed') return json(200, clear.data);
  if (!clear.ok || clear.data.status !== 'data_cleared') {
    await rpc('deletion_retry', args);
    return json(503, { status: 'retryable' });
  }
  const removed = await service('/auth/v1/admin/users/' + args.p_account, 'DELETE');
  if (!removed.ok && removed.data.error_code !== 'user_not_found') {
    await rpc('deletion_retry', args);
    return json(503, { status: 'retryable' });
  }
  const finish = await rpc('deletion_finish', args);
  return !finish.ok || finish.data.status !== 'completed'
    ? json(503, { status: 'retryable' }) : json(200, finish.data);
}

Deno.serve(async (request) => {
  if (request.method !== 'POST') return json(405, { status: 'method_not_supported' });
  try {
    const raw = await request.text();
    if (raw.length > 2048) return json(413, { status: 'invalid_request' });
    const body = JSON.parse(raw);
    if (!body || typeof body !== 'object' ||
        !accountId.test(body.account) || !accountId.test(body.request) || !capability.test(body.capability)) {
      return json(400, { status: 'invalid_request' });
    }
    const args = { p_account: body.account, p_request: body.request };
    const statusArgs = { ...args, p_capability: body.capability };
    if (body.action === 'status') {
      const result = await rpc('deletion_status', statusArgs);
      if (!result.ok) return json(503, { status: 'retryable' });
      if (['fenced', 'data_cleared'].includes(result.data.status)) {
        // The database verified the expiring proof for an already-authorized job.
        return await continueDeletion(args);
      }
      return json(200, result.data);
    }
    if (body.action !== 'delete') return json(400, { status: 'invalid_request' });
    const token = request.headers.get('Authorization')?.match(/^Bearer ([^\s]+)$/)?.[1];
    if (!token) return json(401, { status: 'auth_required' });
    const verified = await service('/auth/v1/user', 'GET', undefined, token);
    if (!verified.ok || verified.data.id !== body.account || !recentSignIn(token, verified.data.identities)) {
      return json(403, { status: 'recent_auth_required' });
    }
    // A session that another device ended may not delete the account either.
    // Auth still knows it until that device connects again.
    const session = await service('/rest/v1/rpc/session_state', 'POST', {}, token);
    if (!session.ok) return json(503, { status: 'retryable' });
    if (session.data.status === 'revoked') {
      return json(403, { status: 'recent_auth_required' });
    }

    const begin = await rpc('deletion_begin', statusArgs);
    if (!begin.ok) return json(503, { status: 'retryable' });
    if (!['fenced', 'data_cleared', 'completed'].includes(begin.data.status)) {
      return json(409, { status: 'unavailable' });
    }
    if (begin.data.status === 'completed') return json(200, begin.data);
    return await continueDeletion(args);
  } catch {
    return json(503, { status: 'retryable' });
  }
});
