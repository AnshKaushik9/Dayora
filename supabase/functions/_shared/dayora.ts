const url = Deno.env.get('SUPABASE_URL');

// Supabase replaces the keys anon and service_role in early 2027. The new ones
// arrive as JSON by name, are no tokens and belong in the apikey header only.
function named(variable: string): string | undefined {
  try {
    return JSON.parse(Deno.env.get(variable) ?? '{}').default;
  } catch {
    return undefined;
  }
}

const secretKey = named('SUPABASE_SECRET_KEYS');
const serviceKey = secretKey ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
const publicKey = named('SUPABASE_PUBLISHABLE_KEYS') ?? Deno.env.get('SUPABASE_ANON_KEY');

export const accountId = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

export function json(status: number, body: Record<string, unknown>): Response {
  return Response.json(body, { status, headers: { 'Cache-Control': 'no-store' } });
}

export async function service(path: string, method: string, body?: Record<string, unknown>, token?: string) {
  const key = token ? publicKey : serviceKey;
  if (!url || !key) throw new Error('Dayora server configuration missing');
  const headers: Record<string, string> = {
    apikey: key,
    'Content-Type': 'application/json',
    'Content-Profile': 'dayora_api',
  };
  if (token || !secretKey) headers.Authorization = `Bearer ${token ?? key}`;
  const res = await fetch(url + path, {
    method, headers, redirect: 'error',
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(8000),
  });
  const text = await res.text();
  return { ok: res.ok, data: text ? JSON.parse(text) : {} };
}

export function rpc(name: string, body: Record<string, unknown>) {
  return service('/rest/v1/rpc/' + name, 'POST', body);
}
