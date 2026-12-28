// node --test --experimental-strip-types supabase/tests/sign-in-email.test.ts
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { compose, details, plain, reviewLink, subject } from '../functions/dayora-sign-in-notice/message.ts';

const notice = {
  id: '92000000-0000-4000-8000-000000000001', email: 'casey@example.invalid', account: 'Casey',
  name: 'Realme RMX2103', label: 'Kitchen phone', os: 'Android 11', country: 'IN', at: '2026-12-27T15:31:48Z',
};
const parts = (message: string) => [...message.matchAll(/base64\r\n\r\n([A-Za-z0-9+/=\r\n]+)/g)]
  .slice(0, 2).map((m) => Buffer.from(m[1], 'base64').toString('utf8'));

test('names device, model, system, place and time', () => {
  assert.deepEqual(details(notice), [
    ['Device', 'Kitchen phone'], ['Model', 'Realme RMX2103'], ['System', 'Android 11'],
    ['Location', 'India (approximate)'], ['Time', '27 December 2026 at 15:31 UTC'],
  ]);
  const message = compose(notice, 'sender@example.invalid', null);
  assert.match(message, new RegExp(`^Subject: ${subject}\r$`, 'm'));
  assert.match(message, /Content-ID: <logo>/);
  for (const part of parts(message)) {
    for (const text of ['Hello Casey,', 'Kitchen phone', 'Realme RMX2103', 'India', 'If this wasn’t you', 'Active sessions', 'Reset password']) {
      assert.ok(part.includes(text), text);
    }
  }
});

test('missing details are not made up', () => {
  assert.deepEqual(details({ ...notice, name: null, label: null, os: null, country: null }).map((d) => d[1]).slice(0, 4),
    ['Unknown device', 'Unavailable', 'Unavailable', 'Unavailable']);
  assert.equal(details({ ...notice, label: null })[0][1], 'Realme RMX2103');
  assert.ok(parts(compose({ ...notice, account: ' ' }, 'a@example.invalid', null))[1].includes('Hello there,'));
});

test('a made-up name cannot add a link, markup or a header', () => {
  const bad = '<a href="https://evil.example">Call +1 555</a>\r\nBcc: x@evil.example';
  assert.doesNotMatch(plain(bad), /[<>:@./"\r\n]/);
  const message = compose({ ...notice, name: bad, label: bad, os: bad, country: bad, account: bad }, 'a@example.invalid', null);
  assert.doesNotMatch(message, /Bcc/);
  for (const part of parts(message)) assert.doesNotMatch(part, /evil\.example|<a /);
});

test('a link needs a configured https address', () => {
  for (const bad of [undefined, '', 'dayora', 'http://example.invalid', 'javascript:alert(1)', 'https://a:b@example.invalid']) {
    assert.equal(reviewLink(bad), null);
  }
  assert.doesNotMatch(parts(compose(notice, 'a@example.invalid', null))[1], /href/);
  const html = parts(compose(notice, 'a@example.invalid', reviewLink('https://example.invalid/security')))[1];
  assert.match(html, /href="https:\/\/example\.invalid\/security"[^>]*>Review activity</);
});

test('every attempt has the same number and no line is too long', () => {
  const [one, two] = [compose(notice, 'a@example.invalid', null), compose(notice, 'a@example.invalid', null, new Date(0))];
  const id = (m: string) => m.match(/^Message-ID: .*$/m)![0];
  assert.equal(id(one), id(two));
  assert.ok(one.split('\r\n').every((line) => line.length < 200 && !line.startsWith('.')));
});
