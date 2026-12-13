import test from 'node:test';
import assert from 'node:assert';
import { createRequire } from 'node:module';
import { linesToDial, abandonRate, adjustRatio } from '../src/pacing.js';
import { zoneForZip, callableNow, zonesForLead } from '../src/tz.js';
import { normalizeUs, dialable } from '../src/phone.js';
import { verifySession, validTwilioSignature, mediaToken, checkMediaToken } from '../src/auth.js';
import { customerLeg, summarizeCalls, startOfDay } from '../src/calls.js';
import { spokenNumber, say } from '../src/twiml.js';

const require = createRequire(import.meta.url);

test('pacing: predictive, power, preview, May', () => {
  assert.equal(linesToDial({ mode: 'predictive', route: 'agents', readyAgents: 2, ratio: 2.5, inFlight: 1, talking: 0, maxLines: 10 }), 4);
  assert.equal(linesToDial({ mode: 'predictive', route: 'agents', readyAgents: 0, ratio: 3, inFlight: 0, talking: 0, maxLines: 10 }), 0);
  assert.equal(linesToDial({ mode: 'predictive', route: 'agents', readyAgents: 10, ratio: 3, inFlight: 2, talking: 0, maxLines: 10 }), 8);
  assert.equal(linesToDial({ mode: 'power', route: 'agents', readyAgents: 2, ratio: 1.4, inFlight: 0, talking: 0, maxLines: 10 }), 2);
  assert.equal(linesToDial({ mode: 'preview', route: 'agents', readyAgents: 2, ratio: 2, inFlight: 0, talking: 0, maxLines: 10 }), 0);
  assert.equal(linesToDial({ mode: 'predictive', route: 'may', readyAgents: 0, ratio: 1, inFlight: 2, talking: 3, maxLines: 10 }), 5);
  assert.equal(abandonRate(0, 0), 0);
  assert.equal(abandonRate(100, 5), 5);
});

test('pacing: ratio backs off over the abandon cap and creeps up when idle', () => {
  const base = { ratio: 3, maxRatio: 4, maxAbandonPct: 3, idleAgents: 1 };
  assert.equal(adjustRatio({ ...base, rate: 0, sample: 5 }), 2);
  assert.equal(adjustRatio({ ...base, rate: 5, sample: 100 }), 2.7);
  assert.equal(adjustRatio({ ...base, rate: 1, sample: 100 }), 3.1);
  assert.equal(adjustRatio({ ...base, rate: 2, sample: 100 }), 3);
  assert.equal(adjustRatio({ ...base, ratio: 1, rate: 9, sample: 100 }), 1);
  assert.equal(adjustRatio({ ...base, ratio: 4, rate: 0, sample: 100 }), 4);
});

test('time zones and calling hours', () => {
  assert.equal(zoneForZip('07032'), 'America/New_York');
  assert.equal(zoneForZip('60601'), 'America/Chicago');
  assert.equal(zoneForZip('85001'), 'America/Phoenix');
  assert.equal(zoneForZip('90001'), 'America/Los_Angeles');
  assert.equal(zonesForLead({}).length, 4);
  // 2026-06-15 15:00 UTC = 11am New York, 8am Los Angeles
  const t = new Date('2026-06-15T15:00:00Z');
  assert.equal(callableNow({ zip: '10001' }, '8-21', t), true);
  assert.equal(callableNow({ zip: '90001' }, '9-21', t), false);
  assert.equal(callableNow({}, '9-21', t), false); // unknown zone: every mainland zone must be open
  assert.equal(callableNow({ tz: 'America/New_York' }, '8-21', new Date('2026-06-16T02:00:00Z')), false); // 10pm
});

test('phone numbers', () => {
  assert.equal(normalizeUs('(607) 663-9669'), '+16076639669');
  assert.equal(normalizeUs('1-607-663-9669'), '+16076639669');
  assert.equal(normalizeUs('911'), null);
  assert.equal(normalizeUs('1234567890'), null);
  assert.equal(dialable('+18765551234'), false);
  assert.equal(dialable('+19005551234'), false);
  assert.equal(dialable('+16073337825', '+16073337825'), false);
  assert.equal(dialable('+16076639669', '+16073337825'), true);
});

test('sessions from Twilio Functions verify in the Worker', async () => {
  const session = require('../../twilio-functions/session.private.js');
  const secret = 's'.repeat(48);
  const tok = session.sign({ sub: 'shahedul' }, secret, 60);
  assert.equal((await verifySession(tok, secret)).sub, 'shahedul');
  assert.equal(await verifySession(tok, 'x'.repeat(48)), null);
  assert.equal(await verifySession(session.sign({ sub: 'a' }, secret, -5), secret), null);
  assert.equal(await verifySession('garbage', secret), null);
});

test('Twilio signature check matches the twilio library', async () => {
  const twilio = require('../../twilio-functions/node_modules/twilio');
  const url = 'https://api.example.com/twilio/answer?c=cmp_1&l=3';
  const params = { CallSid: 'CA1', AnsweredBy: 'human', To: '+16076639669' };
  const sig = twilio.getExpectedTwilioSignature('t'.repeat(32), url, params);
  assert.equal(await validTwilioSignature('t'.repeat(32), url, params, sig), true);
  assert.equal(await validTwilioSignature('t'.repeat(32), url, { ...params, To: '+1' }, sig), false);
  assert.equal(await validTwilioSignature('t'.repeat(32), url, params, null), false);
});

test('recording links expire and are tied to one recording', async () => {
  const s = 'k'.repeat(48);
  const tok = await mediaToken(s, 'RE1', 60, 1000);
  assert.equal(await checkMediaToken(s, 'RE1', tok, 1030), true);
  assert.equal(await checkMediaToken(s, 'RE2', tok, 1030), false);
  assert.equal(await checkMediaToken(s, 'RE1', tok, 2000), false);
});

test('call legs fold to one row per customer call', () => {
  assert.equal(customerLeg({ direction: 'inbound', from: 'client:shahedul', to: '' }), null);
  assert.deepEqual(customerLeg({ direction: 'outbound-dial', from: '+16073337825', to: '+16076639669' }).remote, '+16076639669');
  assert.equal(customerLeg({ direction: 'outbound-dial', from: '+16073337825', to: 'client:shahedul' }), null);
  assert.equal(customerLeg({ direction: 'inbound', from: '+16076639669', to: '+16073337825' }).direction, 'inbound');
  const s = summarizeCalls([
    { direction: 'outbound', status: 'completed', duration: 60 },
    { direction: 'outbound', status: 'no-answer', duration: 0 },
    { direction: 'inbound', status: 'completed', duration: 30, answeredBy: 'machine_start' },
  ]);
  assert.deepEqual([s.total, s.outbound, s.inbound, s.connected, s.noAnswer, s.machine, s.talkSeconds], [3, 2, 1, 1, 1, 1, 90]);
  const sod = startOfDay('America/New_York', new Date('2026-06-15T15:00:00Z'));
  assert.equal(sod.toISOString(), '2026-06-15T04:00:00.000Z');
});

test('twiml helpers escape text', () => {
  assert.equal(say('a & <b>'), '<Say voice="Polly.Joanna">a &amp; &lt;b&gt;</Say>');
  assert.match(spokenNumber('+16073337825'), /6 0 7/);
});
