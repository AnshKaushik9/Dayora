import { logo } from './logo.ts';

export type Notice = {
  id: string;
  email: string;
  account: string | null;
  name: string | null;
  label: string | null;
  os: string | null;
  country: string | null;
  at: string;
};

export const subject = 'New sign-in to your Dayora account';

// Names come from the device that signed in, so perhaps from an attacker. Without
// these characters no mail program turns them into a link or an address.
export function plain(value: string | null, length = 60): string {
  return (value ?? '').normalize('NFC').replace(/[^\p{L}\p{M}\p{N} '’()+_-]/gu, ' ')
    .replace(/\s+/g, ' ').trim().slice(0, length).trim();
}

function escape(value: string): string {
  return value.replace(/[&<>"']/g, (sign) => `&#${sign.charCodeAt(0)};`);
}

function place(code: string | null): string {
  try {
    if (/^[A-Z]{2}$/.test(code ?? '')) {
      const name = new Intl.DisplayNames(['en'], { type: 'region' }).of(code!);
      if (name && name !== code) return `${name} (approximate)`;
    }
  } catch {
    // Unknown code.
  }
  return 'Unavailable';
}

export function details(notice: Notice): [string, string][] {
  const model = plain(notice.name);
  const label = plain(notice.label);
  const time = new Intl.DateTimeFormat('en-GB', {
    dateStyle: 'long', timeStyle: 'short', timeZone: 'UTC',
  }).format(new Date(notice.at));
  return [
    ['Device', label || model || 'Unknown device'],
    ['Model', model || 'Unavailable'],
    ['System', /^Android \d{1,3}(\.\d{1,3}){0,2}$/.test(notice.os ?? '') ? notice.os! : 'Unavailable'],
    ['Location', place(notice.country)],
    ['Time', `${time} UTC`],
  ];
}

const happened =
  'Someone signed in to your Dayora account on a device that has not been used with it before.';
const fine = 'If this was you, you don’t need to do anything.';
const steps = [
  'Open Dayora on your own device and go to Settings, Profile and account, Active sessions. Sign out the device you don’t recognize.',
  'Then choose Reset password under Profile and account. This signs out every device.',
  'If you sign in with Google, check the security of your Google Account too.',
];
const locked = 'If you can’t open your account, use Forgot password on the sign-in page of the app.';
const never = 'Dayora never asks for your password or a code by email.';

// An address is only added once a real one is configured.
export function reviewLink(value: string | undefined): string | null {
  try {
    const url = new URL(value ?? '');
    return url.protocol === 'https:' && !url.username && !url.password ? url.href : null;
  } catch {
    return null;
  }
}

function encoded(text: string): string {
  let bytes = '';
  for (const byte of new TextEncoder().encode(text)) bytes += String.fromCharCode(byte);
  return wrapped(btoa(bytes));
}

const wrapped = (base64: string) => base64.replace(/.{76}(?=.)/g, '$&\r\n');

/** The whole email with its headers. The body is Base64, so no line starts with a dot. */
export function compose(notice: Notice, from: string, link: string | null, now = new Date()): string {
  const rows = details(notice);
  const hello = `Hello ${plain(notice.account) || 'there'},`;
  const text = [
    subject, '', hello, '', happened, '',
    ...rows.map(([name, value]) => `${name}: ${value}`), '',
    fine, '', 'If this wasn’t you:', ...steps.map((step, i) => `${i + 1}. ${step}`), '',
    ...(link ? [`Review activity: ${link}`, ''] : []),
    locked, '', never, '', 'Dayora, notes and reminders',
  ].join('\r\n');
  const cell = 'padding:4px 16px 4px 0;vertical-align:top';
  const html = `<!doctype html>
<html lang="en"><body>
<p><img src="cid:logo" width="160" alt="Dayora"></p>
<h2>${subject}</h2>
<p>${escape(hello)}</p>
<p>${happened}</p>
<table role="presentation" style="border-collapse:collapse">
${rows.map(([name, value]) => `<tr><td style="${cell}">${name}</td><td style="${cell}"><strong>${escape(value)}</strong></td></tr>`).join('\n')}
</table>
<p>${fine}</p>
<p><strong>If this wasn’t you:</strong></p>
<ol>
${steps.map((step) => `<li>${step}</li>`).join('\n')}
</ol>
${link ? `<p><a href="${escape(link)}" style="display:inline-block;padding:12px 20px;border-radius:12px;background:#4263EB;color:#ffffff;text-decoration:none">Review activity</a></p>\n` : ''}<p>${locked}</p>
<p>${never}</p>
<p>Dayora, notes and reminders</p>
</body></html>`;
  const outer = `dayora-r-${notice.id}`;
  const inner = `dayora-a-${notice.id}`;
  return [
    `From: Dayora <${from}>`,
    `To: <${notice.email}>`,
    `Subject: ${subject}`,
    `Date: ${now.toUTCString().replace('GMT', '+0000')}`,
    // The same for every attempt, so a repeated one is recognized.
    `Message-ID: <sign-in-${notice.id}@${from.split('@')[1]}>`,
    'Auto-Submitted: auto-generated',
    'MIME-Version: 1.0',
    `Content-Type: multipart/related; type="multipart/alternative"; boundary="${outer}"`,
    '',
    `--${outer}`,
    `Content-Type: multipart/alternative; boundary="${inner}"`,
    '',
    `--${inner}`,
    'Content-Type: text/plain; charset=utf-8',
    'Content-Transfer-Encoding: base64',
    '',
    encoded(text),
    `--${inner}`,
    'Content-Type: text/html; charset=utf-8',
    'Content-Transfer-Encoding: base64',
    '',
    encoded(html),
    `--${inner}--`,
    `--${outer}`,
    'Content-Type: image/png; name="dayora.png"',
    'Content-Transfer-Encoding: base64',
    'Content-ID: <logo>',
    'Content-Disposition: inline; filename="dayora.png"',
    '',
    wrapped(logo),
    `--${outer}--`,
    '',
  ].join('\r\n');
}
