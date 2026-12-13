// End-to-end flow through the Worker with SQLite standing in for D1 and a fake Twilio.
import test from 'node:test';
import assert from 'node:assert';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { makeD1 } from './d1shim.js';
import worker from '../src/index.js';
import { tick } from '../src/dialer.js';

const require = createRequire(import.meta.url);
const session = require('../../twilio-functions/session.private.js');
const SECRET = 's'.repeat(48);
const BASE = 'https://api.test';
const ORIGIN = 'https://awwmit-69.github.io';

function setup() {
  const DB = makeD1(fileURLToPath(new URL('../schema.sql', import.meta.url)));
  const twilio = { created: [], messages: [], updates: [] };
  const kicks = [];
  const env = {
    DB,
    SESSION_SECRET: SECRET,
    AGENTS: 'shahedul:+16893036969',
    ALLOWED_ORIGINS: ORIGIN,
    TWILIO_ACCOUNT_SID: 'AC' + '0'.repeat(32),
    TWILIO_API_KEY_SID: 'SK1',
    TWILIO_API_KEY_SECRET: 'x',
    CALLER_ID: '+16073337825',
    FUNCTIONS_BASE: 'https://fn.test',
    WEBHOOK_KEY: 'k'.repeat(32),
    ALLOW_UNSIGNED_WEBHOOKS: '1',
    PUBLIC_BASE: BASE,
    COMPANY_NAME: 'AZD Global',
    CALL_HOURS: '0-24',
    DIALER: {
      idFromName: (n) => n,
      get: (id) => ({ fetch: async (u) => { kicks.push(id); return new Response('ok'); } }),
    },
  };
  let n = 0;
  globalThis.fetch = async (url, init = {}) => {
    const u = String(url);
    const body = init.body ? Object.fromEntries(new URLSearchParams(String(init.body))) : {};
    const ok = (j) => new Response(JSON.stringify(j), { status: 201 });
    if (u.endsWith('/Calls.json') && init.method === 'POST') {
      const sid = `CA${String(++n).padStart(32, '0')}`;
      twilio.created.push({ sid, ...body });
      return ok({ sid, status: 'queued' });
    }
    if (u.includes('/Calls/') && init.method === 'POST') { twilio.updates.push({ u, ...body }); return ok({}); }
    if (u.endsWith('/Messages.json') && init.method === 'POST') {
      twilio.messages.push(body);
      return ok({ sid: `SM${twilio.messages.length}`, status: 'queued' });
    }
    if (u.includes('/Calls.json')) {
      return new Response(JSON.stringify({ calls: twilio.created.map((c) => ({
        sid: c.sid, direction: 'outbound-api', from: c.From, to: c.To, status: 'completed', duration: '42',
        start_time: new Date().toUTCString(), date_created: new Date().toUTCString(),
      })), next_page_uri: null }), { status: 200 });
    }
    if (u.includes('/Messages.json')) return new Response(JSON.stringify({ messages: [], next_page_uri: null }), { status: 200 });
    if (u.includes('/Recordings.json')) return new Response(JSON.stringify({ recordings: [], next_page_uri: null }), { status: 200 });
    throw new Error(`unexpected fetch ${u}`);
  };
  const token = session.sign({ sub: 'shahedul' }, SECRET, 600);
  const api = async (method, path, body) => {
    const res = await worker.fetch(new Request(`${BASE}${path}`, {
      method,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', Origin: ORIGIN },
      body: body ? JSON.stringify(body) : undefined,
    }), env);
    const text = await res.text();
    return { status: res.status, headers: res.headers, body: text ? (text.startsWith('<') ? text : JSON.parse(text)) : null };
  };
  const hook = async (path, params) => {
    const res = await worker.fetch(new Request(`${BASE}${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams(params).toString(),
    }), env);
    return { status: res.status, body: await res.text() };
  };
  return { env, DB, twilio, kicks, api, hook };
}

const attest = { consentSource: 'roofquote.com form', consentDate: '2026-11-20', attest: true };

test('API rejects missing or bad sessions and handles CORS', async () => {
  const { env } = setup();
  const res = await worker.fetch(new Request(`${BASE}/api/summary`, { headers: { Origin: ORIGIN } }), env);
  assert.equal(res.status, 401);
  assert.equal(res.headers.get('Access-Control-Allow-Origin'), ORIGIN);
  const pre = await worker.fetch(new Request(`${BASE}/api/summary`, { method: 'OPTIONS', headers: { Origin: 'https://evil.test' } }), env);
  assert.equal(pre.headers.get('Access-Control-Allow-Origin'), null);
});

test('campaign needs a list-level consent confirmation, then takes a CSV-sized upload', async () => {
  const { api, DB } = setup();
  let r = await api('POST', '/api/campaigns', { name: 'Roofing Dec' });
  assert.equal(r.status, 422);
  assert.equal(r.body.error, 'attestation_required');
  r = await api('POST', '/api/campaigns', { name: 'Roofing Dec', vertical: 'roofing', ...attest });
  assert.equal(r.status, 200);
  const id = r.body.id;
  assert.equal(r.body.consentSource, 'roofquote.com form');
  assert.equal(r.body.consentAttestedBy, 'shahedul');

  await api('POST', '/api/suppression', { phone: '6075550111', channel: 'all' });
  r = await api('POST', `/api/campaigns/${id}/leads`, { leads: [
    { phone: '(607) 663-9669', first_name: 'Dana', zip: '13850' },
    { phone: '607-663-9669', first_name: 'Dup' },
    { phone: '911' },
    { phone: '6075550111', first_name: 'Opted out' },
    { phone: '6075550122', first_name: 'Lee' },
  ] });
  assert.deepEqual(r.body, { received: 5, added: 3, duplicates: 0, invalid: 1, suppressed: 1 });
  const dnc = await DB.prepare("SELECT COUNT(*) AS n FROM leads WHERE status = 'dnc'").first();
  assert.equal(dnc.n, 1);
  r = await api('POST', `/api/campaigns/${id}/leads`, { leads: [{ phone: '6076639669' }] });
  assert.equal(r.body.duplicates, 1);
});

test('predictive flow: seat, dial, bridge to agent, abandon with opt-out, retry and auto-text', async () => {
  const { api, hook, env, DB, twilio, kicks } = setup();
  const c = (await api('POST', '/api/campaigns', {
    name: 'Solar', vertical: 'solar', dialRatio: 2, maxAttempts: 2, retryMinutes: 10,
    smsNoAnswer: 'Hi {first_name}, {company} tried to reach you.', ...attest,
  })).body;
  await api('POST', `/api/campaigns/${c.id}/leads`, { leads: [
    { phone: '6076639669', first_name: 'Dana' }, { phone: '6075550122', first_name: 'Lee' }, { phone: '6075550133', first_name: 'Sam' },
  ] });

  await DB.prepare("UPDATE campaigns SET call_hours = '0-24'").run(); // tests run at any hour
  // Nobody seated: start works, but the dialer launches nothing.
  let r = await api('POST', `/api/campaigns/${c.id}/start`);
  assert.equal(r.body.status, 'running');
  assert.ok(kicks.includes(c.id));
  await tick(env, c.id, BASE);
  assert.equal(twilio.created.length, 0);

  // Agent joins the seat conference and goes ready.
  await hook(`/twilio/seat?c=${c.id}&agent=shahedul&leg=CAseat`, { StatusCallbackEvent: 'conference-start' });
  r = await api('POST', '/api/agent', { status: 'ready', campaignId: c.id });
  assert.equal(r.body.agent.seated, true);
  assert.equal(r.body.agent.status, 'ready');

  await tick(env, c.id, BASE);
  assert.equal(twilio.created.length, 2); // 1 ready agent x ratio 2
  assert.equal(twilio.created[0].MachineDetection, 'Enable');
  assert.match(twilio.created[0].Url, /\/twilio\/answer\?c=/);
  const [a, b] = twilio.created;
  const leadOf = async (sid) => (await DB.prepare('SELECT lead_id FROM calls WHERE sid = ?').bind(sid).first()).lead_id;

  // First answer: a person, goes to the agent's seat.
  r = await hook(`/twilio/answer?c=${c.id}&l=${await leadOf(a.sid)}`, { CallSid: a.sid, AnsweredBy: 'human', To: a.To });
  assert.match(r.body, /<Conference[^>]*>seat-shahedul<\/Conference>/);
  r = await api('POST', '/api/agent', {});
  assert.equal(r.body.agent.status, 'on_call');
  assert.equal(r.body.call.lead.firstName, 'Dana');

  // Second answer at the same time: no agent free, so it's abandoned with the opt-out message.
  r = await hook(`/twilio/answer?c=${c.id}&l=${await leadOf(b.sid)}`, { CallSid: b.sid, AnsweredBy: 'human', To: b.To });
  assert.match(r.body, /AZD Global calling about your solar request/);
  assert.match(r.body, /press 9/);
  r = await hook(`/twilio/optout?c=${c.id}&l=${await leadOf(b.sid)}`, { CallSid: b.sid, Digits: '9', To: b.To });
  assert.match(r.body, /removed from our list/);
  const sup = await DB.prepare("SELECT channel FROM suppression WHERE phone = ?").bind(b.To).first();
  assert.equal(sup.channel, 'all');

  // Calls end. Agent goes to wrap, then dispositions back to ready.
  await hook(`/twilio/call-status?c=${c.id}&l=${await leadOf(a.sid)}`, { CallSid: a.sid, CallStatus: 'completed', CallDuration: '95' });
  await hook(`/twilio/call-status?c=${c.id}&l=${await leadOf(b.sid)}`, { CallSid: b.sid, CallStatus: 'completed', CallDuration: '8' });
  r = await api('POST', '/api/agent', {});
  assert.equal(r.body.agent.status, 'wrap');
  r = await api('POST', '/api/agent/disposition', { callSid: a.sid, disposition: 'appointment' });
  assert.equal(r.body.ok, true);
  const booked = await DB.prepare('SELECT status FROM leads WHERE id = ?').bind(await leadOf(a.sid)).first();
  assert.equal(booked.status, 'booked');
  const abandonedLead = await DB.prepare('SELECT status FROM leads WHERE id = ?').bind(await leadOf(b.sid)).first();
  assert.equal(abandonedLead.status, 'dnc');

  // Third lead: no answer twice -> retry, then final + auto-text.
  await tick(env, c.id, BASE);
  const third = twilio.created[2];
  assert.ok(third);
  await hook(`/twilio/call-status?c=${c.id}&l=${await leadOf(third.sid)}`, { CallSid: third.sid, CallStatus: 'no-answer' });
  let lead = await DB.prepare('SELECT * FROM leads WHERE id = ?').bind(await leadOf(third.sid)).first();
  assert.equal(lead.status, 'pending');
  assert.ok(lead.next_attempt_at > Date.now());
  await DB.prepare('UPDATE leads SET next_attempt_at = 0 WHERE id = ?').bind(lead.id).run();
  await tick(env, c.id, BASE);
  const fourth = twilio.created[3];
  await hook(`/twilio/call-status?c=${c.id}&l=${lead.id}`, { CallSid: fourth.sid, CallStatus: 'no-answer' });
  lead = await DB.prepare('SELECT * FROM leads WHERE id = ?').bind(lead.id).first();
  assert.equal(lead.status, 'no_answer');
  assert.equal(twilio.messages.length, 1);
  assert.equal(twilio.messages[0].Body, 'Hi Sam, AZD Global tried to reach you.');
  assert.equal(twilio.messages[0].From, '+16073337825');

  // Campaign stats and finish.
  r = await api('GET', `/api/campaigns/${c.id}`);
  assert.equal(r.body.stats.abandoned, 1);
  assert.equal(r.body.stats.humanAnswered, 2);
  const done = await tick(env, c.id, BASE);
  assert.equal(done.stop, true);
  r = await api('GET', `/api/campaigns/${c.id}`);
  assert.equal(r.body.status, 'done');

  // Live feed has real events.
  r = await api('GET', '/api/feed');
  const kinds = r.body.events.map((e) => e.kind);
  for (const k of ['answered', 'abandoned', 'dnc', 'disposition', 'sms_out', 'campaign', 'agent']) assert.ok(kinds.includes(k), k);
});

test('May route redirects answered calls to ai-connect and hangs up on voicemail', async () => {
  const { api, hook, env, twilio, DB } = setup();
  const c = (await api('POST', '/api/campaigns', { name: 'May roofing', route: 'may', vertical: 'roofing', maxLines: 3, ...attest })).body;
  await api('POST', `/api/campaigns/${c.id}/leads`, { leads: [{ phone: '6076639669', first_name: 'Dana' }, { phone: '6075550122' }] });
  await DB.prepare("UPDATE campaigns SET call_hours = '0-24'").run();
  await api('POST', `/api/campaigns/${c.id}/start`);
  await tick(env, c.id, BASE);
  assert.equal(twilio.created.length, 2); // May needs no agents
  const [a, b] = twilio.created;
  const lid = async (sid) => (await DB.prepare('SELECT lead_id FROM calls WHERE sid = ?').bind(sid).first()).lead_id;
  let r = await hook(`/twilio/answer?c=${c.id}&l=${await lid(a.sid)}`, { CallSid: a.sid, AnsweredBy: 'human', To: a.To });
  assert.match(r.body, /<Redirect method="POST">https:\/\/fn.test\/ai-connect\?vertical=roofing&amp;first_name=Dana<\/Redirect>/);
  r = await hook(`/twilio/answer?c=${c.id}&l=${await lid(b.sid)}`, { CallSid: b.sid, AnsweredBy: 'machine_start', To: b.To });
  assert.match(r.body, /<Hangup\/>/);
});

test('SMS: send, opt-out blocks later texts, START opts back in, missed-call text once', async () => {
  const { api, hook, env, twilio } = setup();
  let r = await api('POST', '/api/sms', { to: '6076639669', body: 'Your appointment is set for 3pm.' });
  assert.equal(r.status, 200);
  assert.equal(twilio.messages[0].To, '+16076639669');
  assert.match(twilio.messages[0].StatusCallback, /\/twilio\/sms-status$/);

  r = await worker.fetch(new Request(`${BASE}/hooks/sms-inbound`, {
    method: 'POST', headers: { 'X-PowerLine-Key': env.WEBHOOK_KEY }, body: JSON.stringify({ from: '+16076639669', body: 'STOP' }),
  }), env);
  assert.equal(r.status, 204);
  r = await api('POST', '/api/sms', { to: '6076639669', body: 'hello again' });
  assert.equal(r.status, 409);
  assert.equal(r.body.error, 'opted_out');
  await hook('/twilio/sms-inbound', { From: '+16076639669', Body: 'START' });
  r = await api('POST', '/api/sms', { to: '6076639669', body: 'welcome back' });
  assert.equal(r.status, 200);

  const bad = await worker.fetch(new Request(`${BASE}/hooks/missed-call`, { method: 'POST', body: '{}' }), env);
  assert.equal(bad.status, 403);
  await api('PUT', '/api/settings', { missed_call_sms: 'Sorry we missed you, {company} will call you back.' });
  const missed = () => worker.fetch(new Request(`${BASE}/hooks/missed-call`, {
    method: 'POST', headers: { 'X-PowerLine-Key': env.WEBHOOK_KEY }, body: JSON.stringify({ from: '+16075550122', outcome: 'voicemail' }),
  }), env);
  await missed();
  await missed();
  const toCaller = twilio.messages.filter((m) => m.To === '+16075550122');
  assert.equal(toCaller.length, 1);
  assert.equal(toCaller[0].Body, 'Sorry we missed you, AZD Global will call you back.');
});

test('webhooks refuse unsigned requests when no auth token or override is set', async () => {
  const { env } = setup();
  delete env.ALLOW_UNSIGNED_WEBHOOKS;
  const res = await worker.fetch(new Request(`${BASE}/twilio/answer`, { method: 'POST', body: 'CallSid=CA1' }), env);
  assert.equal(res.status, 403);
});

test('summary returns real counts from Twilio, not demo data', async () => {
  const { api, env, twilio } = setup();
  twilio.created.push({ sid: 'CA9', From: '+16073337825', To: '+16076639669' });
  const r = await api('GET', '/api/summary');
  assert.equal(r.status, 200);
  assert.equal(r.body.today.total, 1);
  assert.equal(r.body.today.outbound, 1);
  assert.equal(r.body.today.talkSeconds, 42);
  assert.equal(r.body.hourly.length, 24);
});
