import test from 'node:test';
import assert from 'node:assert';
import { createHmac } from 'node:crypto';
import { hookKey, sameString } from '../src/auth.js';
import { twilioClient } from '../src/twilio.js';

test('hook key is derived from SESSION_SECRET the same way the Functions derive it', async () => {
  const secret = 's'.repeat(48);
  const expected = createHmac('sha256', secret).update('powerline-hooks').digest('hex');
  assert.equal(await hookKey({ SESSION_SECRET: secret }), expected);
  assert.equal(await hookKey({ SESSION_SECRET: secret, WEBHOOK_KEY: 'explicit-key' }), 'explicit-key');
  assert.equal(await hookKey({ SESSION_SECRET: 'short' }), '');
  assert.equal(await hookKey({}), '');
});

test('sameString compares exactly and rejects empty values', () => {
  assert.ok(sameString('abc', 'abc'));
  assert.ok(!sameString('abc', 'abd'));
  assert.ok(!sameString('', ''));
  assert.ok(!sameString(null, 'x'));
});

test('Twilio REST uses the auth token when no API key is set', async () => {
  const realFetch = global.fetch;
  const seen = [];
  global.fetch = async (url, init) => { seen.push(init.headers.Authorization); return new Response('{}', { status: 200 }); };
  try {
    const sid = 'AC' + '1'.repeat(32);
    await twilioClient({ TWILIO_ACCOUNT_SID: sid, TWILIO_AUTH_TOKEN: 'tok' }).updateCall('CA1', {});
    await twilioClient({ TWILIO_ACCOUNT_SID: sid, TWILIO_AUTH_TOKEN: 'tok', TWILIO_API_KEY_SID: 'SKx', TWILIO_API_KEY_SECRET: 'sec' }).updateCall('CA1', {});
    assert.equal(seen[0], 'Basic ' + btoa(`${sid}:tok`));
    assert.equal(seen[1], 'Basic ' + btoa('SKx:sec'));
  } finally { global.fetch = realFetch; }
});
