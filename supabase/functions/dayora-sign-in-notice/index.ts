import { json, rpc } from '../_shared/dayora.ts';
import { compose, type Notice, reviewLink } from './message.ts';
import { address, send } from './smtp.ts';

// Called by the scheduled job in the database. It takes no input: which emails
// are due is decided there, and each one is lent to a single run.
const key = Deno.env.get('DAYORA_NOTICE_KEY');
const user = Deno.env.get('DAYORA_SMTP_USER');
const from = Deno.env.get('DAYORA_SMTP_FROM') ?? user;
const host = Deno.env.get('DAYORA_SMTP_HOST');
const server = {
  host: host ?? '',
  port: Number(Deno.env.get('DAYORA_SMTP_PORT') ?? 465),
  user,
  password: Deno.env.get('DAYORA_SMTP_PASSWORD'),
  // Only the mail catcher of the local test server speaks without encryption.
  tls: Deno.env.get('DAYORA_SMTP_LOCAL') !== 'true',
};

async function allowed(request: Request): Promise<boolean> {
  if (!key || key.length < 32) return false;
  const digest = async (text: string) =>
    new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)));
  const [given, wanted] = await Promise.all([
    digest(request.headers.get('Authorization') ?? ''), digest(`Bearer ${key}`),
  ]);
  return given.reduce((sum, byte, i) => sum | (byte ^ wanted[i]), 0) === 0;
}

Deno.serve(async (request) => {
  if (request.method !== 'POST') return new Response(null, { status: 405 });
  if (!await allowed(request)) return new Response(null, { status: 403 });
  if (!host || !from || !address.test(from) || (server.tls && !server.password)) {
    return json(503, { status: 'not_configured' });
  }
  const link = reviewLink(Deno.env.get('DAYORA_REVIEW_URL'));
  let sent = 0;
  let failed = 0;
  try {
    const claim = await rpc('sign_in_notices_claim', {});
    if (!claim.ok || !Array.isArray(claim.data)) return json(503, { sent, failed });
    for (const notice of claim.data as Notice[]) {
      try {
        await send(server, from, notice.email, compose(notice, from, link));
        sent++;
      } catch (error) {
        // The number of the mail server, never an address. Tried again later.
        console.error('sign-in notice', error instanceof Error ? error.message.slice(0, 40) : 'failed');
        failed++;
        continue;
      }
      await rpc('sign_in_notice_sent', { p_id: notice.id });
    }
    return json(failed ? 502 : 200, { sent, failed });
  } catch {
    return json(503, { sent, failed });
  }
});
