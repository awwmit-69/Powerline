// PowerLine API (Cloudflare Worker).
// - /api/*     the PowerLine app (Bearer session from Twilio Functions /auth-verify)
// - /twilio/*  Twilio webhooks (X-Twilio-Signature checked with TWILIO_AUTH_TOKEN)
// - /hooks/*   server-to-server hooks (Twilio Functions, ElevenLabs)
import { verifySession, validTwilioSignature, mediaToken, checkMediaToken, hookKey, sameString } from './auth.js';
import { twilioClient } from './twilio.js';
import { normalizeUs, dialable } from './phone.js';
import { toCallRow, summarizeCalls, isActive, startOfDay } from './calls.js';
import { twiml, say, el, text as xmlText, spokenNumber } from './twiml.js';
import { validZone } from './tz.js';
import {
  now, logEvent, isSuppressed, suppress, getSetting, setSetting, publicBase, sendSms, smsErrorText, fillTemplate,
} from './store.js';
import { Dialer, kickDialer, finishLead } from './dialer.js';

export { Dialer };

const STOP_WORDS = new Set(['stop', 'stopall', 'unsubscribe', 'cancel', 'end', 'quit', 'revoke', 'optout', 'opt out', 'remove']);
const START_WORDS = new Set(['start', 'unstop', 'yes']);
const TERMINAL = new Set(['completed', 'busy', 'no-answer', 'failed', 'canceled']);
const VERTICALS = new Set(['roofing', 'solar', 'insurance', 'hvac', 'bath', 'windows', 'general']);

// Per-isolate cache for Twilio list calls (dashboards poll every few seconds).
const cache = new Map();
async function cached(key, ttlMs, fn) {
  const hit = cache.get(key);
  if (hit && hit.exp > Date.now()) return hit.value;
  const value = await fn();
  cache.set(key, { value, exp: Date.now() + ttlMs });
  return value;
}

// ---------- HTTP helpers ----------
function corsHeaders(env, request) {
  const origin = request.headers.get('Origin');
  const allowed = String(env.ALLOWED_ORIGINS || '').split(',').map((s) => s.trim()).filter(Boolean);
  const h = { 'Cache-Control': 'no-store' };
  if (origin && allowed.includes(origin)) {
    h['Access-Control-Allow-Origin'] = origin;
    h['Access-Control-Allow-Headers'] = 'Authorization, Content-Type';
    h['Access-Control-Allow-Methods'] = 'GET, POST, PUT, PATCH, DELETE, OPTIONS';
    h['Access-Control-Max-Age'] = '600';
    h.Vary = 'Origin';
  }
  return h;
}

const json = (env, request, status, body) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json', ...corsHeaders(env, request) } });

async function readJson(request) {
  try {
    return await request.json();
  } catch (_) {
    return {};
  }
}

async function readForm(request) {
  const out = {};
  const text = await request.text();
  for (const [k, v] of new URLSearchParams(text)) out[k] = v;
  return out;
}

const isoOrNull = (ms) => (ms ? new Date(ms).toISOString() : null);

// ---------- auth ----------
async function agentFromRequest(env, request) {
  const auth = request.headers.get('Authorization') || '';
  if (!auth.startsWith('Bearer ')) return null;
  const payload = await verifySession(auth.slice(7).trim(), env.SESSION_SECRET);
  if (!payload) return null;
  const allowed = String(env.AGENTS || '').split(',').map((p) => p.split(':')[0].trim().toLowerCase()).filter(Boolean);
  if (allowed.length && !allowed.includes(payload.sub)) return null;
  return payload.sub;
}

async function twilioParams(env, request) {
  const params = await readForm(request);
  if (env.TWILIO_AUTH_TOKEN) {
    const ok = await validTwilioSignature(env.TWILIO_AUTH_TOKEN, request.url, params, request.headers.get('X-Twilio-Signature'));
    if (!ok) return null;
  } else if (!env.ALLOW_UNSIGNED_WEBHOOKS) {
    return null;
  }
  return params;
}

// ---------- router ----------
export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, '') || '/';
    try {
      if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: corsHeaders(env, request) });
      if (path === '/health') return json(env, request, 200, { ok: true });
      if (path.startsWith('/twilio/')) return await handleTwilio(env, request, url, path);
      if (path.startsWith('/hooks/')) return await handleHooks(env, request, path);
      if (path.startsWith('/media/recording/')) return await handleMedia(env, request, url, path);
      if (path.startsWith('/api/')) {
        const agent = await agentFromRequest(env, request);
        if (!agent) return json(env, request, 401, { error: 'not_signed_in' });
        return await handleApi(env, request, url, path, agent);
      }
      return json(env, request, 404, { error: 'not_found' });
    } catch (err) {
      console.log(`ERROR ${path} ${err && err.stack}`);
      return json(env, request, err.status && err.status < 500 ? 502 : 500, { error: 'server_error', message: err.message });
    }
  },
};

// ---------- app API ----------
async function handleApi(env, request, url, path, agent) {
  const m = request.method;
  const seg = path.split('/').slice(2); // after /api
  const reply = (status, body) => json(env, request, status, body);

  if (seg[0] === 'summary' && m === 'GET') return reply(200, await summary(env));
  if (seg[0] === 'feed' && m === 'GET') {
    const after = parseInt(url.searchParams.get('after') || '0', 10) || 0;
    const { results } = await env.DB.prepare(
      after
        ? 'SELECT * FROM events WHERE id > ? ORDER BY id DESC LIMIT 200'
        : 'SELECT * FROM events WHERE id > ? ORDER BY id DESC LIMIT 100',
    ).bind(after).all();
    return reply(200, { events: results.map((e) => ({ ...e, at: isoOrNull(e.ts) })) });
  }
  if (seg[0] === 'calls' && !seg[1] && m === 'GET') {
    const days = Math.min(90, parseInt(url.searchParams.get('days') || '7', 10) || 7);
    return reply(200, { calls: await callLog(env, days) });
  }
  if (seg[0] === 'calls' && seg[2] === 'hangup' && m === 'POST') {
    const row = await env.DB.prepare('SELECT sid FROM calls WHERE sid = ?').bind(seg[1]).first();
    if (!row) return reply(404, { error: 'unknown_call' });
    await twilioClient(env).updateCall(seg[1], { Status: 'completed' });
    return reply(200, { ok: true });
  }
  if (seg[0] === 'messages' && m === 'GET') {
    const days = Math.min(90, parseInt(url.searchParams.get('days') || '30', 10) || 30);
    return reply(200, { messages: await messageLog(env, days) });
  }
  if (seg[0] === 'sms' && m === 'POST') {
    const body = await readJson(request);
    const to = normalizeUs(body.to);
    if (!to || !dialable(to, env.CALLER_ID)) return reply(422, { error: 'bad_number' });
    if (!String(body.body || '').trim()) return reply(422, { error: 'empty' });
    let r;
    try {
      r = await sendSms(env, request, { to, body: body.body, source: agent });
    } catch (err) {
      if (!err.code) throw err;
      await logEvent(env, 'sms_failed', `Text to ${to} failed: ${smsErrorText(err.code)}`, { phone: to });
      return reply(422, { error: 'twilio_error', code: err.code, message: smsErrorText(err.code) });
    }
    if (r.skipped) return reply(409, { error: r.skipped });
    cache.delete('messages:30');
    return reply(200, r);
  }
  if (seg[0] === 'voicemails' && m === 'GET') return reply(200, { voicemails: await voicemails(env, request) });
  if (seg[0] === 'campaigns') return await campaignsApi(env, request, url, seg, agent, reply);
  if (seg[0] === 'agent' && !seg[1] && m === 'POST') return reply(200, await agentHeartbeat(env, request, agent, await readJson(request)));
  if (seg[0] === 'agent' && seg[1] === 'disposition' && m === 'POST') {
    return reply(200, await disposition(env, request, agent, await readJson(request)));
  }
  if (seg[0] === 'settings') {
    const keys = ['missed_call_sms'];
    if (m === 'PUT') {
      const body = await readJson(request);
      for (const k of keys) if (typeof body[k] === 'string') await setSetting(env, k, body[k].slice(0, 600));
    }
    const out = {};
    for (const k of keys) out[k] = await getSetting(env, k, '');
    out.callerId = env.CALLER_ID || null;
    out.a2pMessagingService = Boolean(env.MESSAGING_SERVICE_SID);
    return reply(200, out);
  }
  if (seg[0] === 'suppression') {
    if (m === 'GET') {
      const { results } = await env.DB.prepare('SELECT * FROM suppression ORDER BY created_at DESC LIMIT 1000').all();
      return reply(200, { items: results.map((r) => ({ ...r, at: isoOrNull(r.created_at) })) });
    }
    const body = await readJson(request);
    const phone = normalizeUs(body.phone);
    const channel = ['voice', 'sms', 'all'].includes(body.channel) ? body.channel : 'all';
    if (!phone) return reply(422, { error: 'bad_number' });
    if (m === 'POST') {
      await suppress(env, phone, channel, body.reason || 'manual', agent);
      await logEvent(env, 'dnc', `${phone} added to Do-Not-Contact (${channel})`, { phone });
    } else if (m === 'DELETE') {
      await env.DB.prepare('DELETE FROM suppression WHERE phone = ? AND channel = ?').bind(phone, channel).run();
    }
    return reply(200, { ok: true });
  }
  return reply(404, { error: 'not_found' });
}

async function summary(env) {
  const zone = env.DEFAULT_TZ || 'America/New_York';
  const since = startOfDay(zone);
  const client = twilioClient(env);
  const [legs, live, msgs] = await Promise.all([
    cached('today-calls', 15000, () =>
      client.listCalls({ 'StartTime>': since.toISOString().slice(0, 10) }, 3000)),
    cached('live-calls', 2500, async () => {
      const lists = await Promise.all(['queued', 'ringing', 'in-progress'].map((s) => client.listCalls({ Status: s }, 200)));
      return lists.flat();
    }),
    cached('today-msgs', 15000, () => client.listMessages({ 'DateSent>': since.toISOString().slice(0, 10) }, 3000)),
  ]);

  const meta = await callMeta(env, [...legs, ...live].map((c) => c.sid));
  const rows = legs
    .filter((c) => new Date(c.start_time || c.date_created) >= since)
    .map((c) => toCallRow(c, meta.get(c.sid)))
    .filter(Boolean);
  const liveRows = live.map((c) => toCallRow(c, meta.get(c.sid))).filter(Boolean).filter((r) => isActive(r.status));

  const todayMsgs = msgs.filter((x) => new Date(x.date_created) >= since);
  const missed = await env.DB.prepare("SELECT COUNT(*) AS n FROM events WHERE kind = 'missed' AND ts >= ?").bind(since.getTime()).first();
  const { results: agents } = await env.DB.prepare('SELECT * FROM agents WHERE last_seen > ?').bind(now() - 60000).all();
  const campaigns = await campaignList(env);

  return {
    asOf: new Date().toISOString(),
    today: {
      ...summarizeCalls(rows),
      missed: missed.n,
      smsOut: todayMsgs.filter((x) => String(x.direction).startsWith('outbound')).length,
      smsIn: todayMsgs.filter((x) => x.direction === 'inbound').length,
      smsFailed: todayMsgs.filter((x) => ['failed', 'undelivered'].includes(x.status)).length,
    },
    hourly: hourly(rows, zone),
    live: liveRows,
    agents: agents.map((a) => ({ id: a.id, status: a.status, campaignId: a.campaign_id, callSid: a.current_call_sid })),
    campaigns,
  };
}

function hourly(rows, zone) {
  const buckets = Array.from({ length: 24 }, () => 0);
  for (const r of rows) {
    if (!r.startedAt) continue;
    const h = parseInt(new Intl.DateTimeFormat('en-US', { hour: 'numeric', hourCycle: 'h23', timeZone: zone }).format(new Date(r.startedAt)), 10);
    buckets[h]++;
  }
  return buckets;
}

async function callMeta(env, sids) {
  const map = new Map();
  const unique = [...new Set(sids)].slice(0, 2000);
  for (let i = 0; i < unique.length; i += 90) {
    const chunk = unique.slice(i, i + 90);
    const { results } = await env.DB.prepare(`SELECT * FROM calls WHERE sid IN (${chunk.map(() => '?').join(',')})`).bind(...chunk).all();
    for (const r of results) map.set(r.sid, r);
  }
  return map;
}

async function callLog(env, days) {
  const since = new Date(Date.now() - days * 86400000);
  const legs = await cached(`calls:${days}`, 10000, () =>
    twilioClient(env).listCalls({ 'StartTime>': since.toISOString().slice(0, 10) }, 2000));
  const meta = await callMeta(env, legs.map((c) => c.sid));
  const leadIds = [...meta.values()].map((x) => x.lead_id).filter(Boolean);
  const leads = new Map();
  for (let i = 0; i < leadIds.length; i += 90) {
    const chunk = leadIds.slice(i, i + 90);
    const { results } = await env.DB.prepare(
      `SELECT id, first_name, last_name FROM leads WHERE id IN (${chunk.map(() => '?').join(',')})`,
    ).bind(...chunk).all();
    for (const l of results) leads.set(l.id, l);
  }
  return legs
    .map((c) => {
      const row = toCallRow(c, meta.get(c.sid));
      if (!row) return null;
      const l = meta.get(c.sid) && leads.get(meta.get(c.sid).lead_id);
      if (l) row.name = [l.first_name, l.last_name].filter(Boolean).join(' ') || null;
      return row;
    })
    .filter(Boolean);
}

async function messageLog(env, days) {
  const since = new Date(Date.now() - days * 86400000);
  const msgs = await cached(`messages:${days}`, 8000, () =>
    twilioClient(env).listMessages({ 'DateSent>': since.toISOString().slice(0, 10) }, 2000));
  return msgs.map((x) => {
    const inbound = x.direction === 'inbound';
    return {
      sid: x.sid,
      direction: inbound ? 'inbound' : 'outbound',
      remote: inbound ? x.from : x.to,
      body: x.body,
      status: x.status,
      error: x.error_code ? smsErrorText(x.error_code) : null,
      at: new Date(x.date_sent || x.date_created).toISOString(),
    };
  });
}

async function voicemails(env, request) {
  const client = twilioClient(env);
  const since = new Date(Date.now() - 60 * 86400000).toISOString().slice(0, 10);
  const [recs, legs] = await Promise.all([
    cached('recordings', 15000, () => client.listRecordings({ 'DateCreated>': since }, 300)),
    cached('calls:60', 30000, () => client.listCalls({ 'StartTime>': since }, 3000)),
  ]);
  const callers = new Map(legs.map((c) => [c.sid, c.from]));
  const texts = new Map();
  const { results } = await env.DB.prepare('SELECT * FROM voicemail_text ORDER BY created_at DESC LIMIT 500').all();
  for (const t of results) texts.set(t.recording_sid, t.text);
  const base = publicBase(env, request);
  const out = [];
  for (const r of recs) {
    if (r.source && r.source !== 'RecordVerb') continue;
    out.push({
      sid: r.sid,
      callSid: r.call_sid,
      from: callers.get(r.call_sid) || null,
      duration: parseInt(r.duration || '0', 10),
      at: new Date(r.date_created).toISOString(),
      transcript: texts.get(r.sid) || null,
      audioUrl: `${base}/media/recording/${r.sid}?t=${await mediaToken(env.SESSION_SECRET, r.sid)}`,
    });
  }
  return out;
}

async function handleMedia(env, request, url, path) {
  const sid = path.split('/').pop();
  if (!/^RE[0-9a-f]{32}$/i.test(sid) || !(await checkMediaToken(env.SESSION_SECRET, sid, url.searchParams.get('t')))) {
    return new Response('Not found', { status: 404 });
  }
  const res = await twilioClient(env).recordingMedia(sid);
  if (!res.ok) return new Response('Not found', { status: 404 });
  return new Response(res.body, {
    headers: { 'Content-Type': 'audio/mpeg', 'Cache-Control': 'private, max-age=3600', ...corsHeaders(env, request) },
  });
}

// ---------- campaigns ----------
async function campaignList(env) {
  const { results } = await env.DB.prepare("SELECT * FROM campaigns WHERE status != 'deleted' ORDER BY created_at DESC LIMIT 100").all();
  const out = [];
  for (const c of results) out.push(await withStats(env, c));
  return out;
}

async function withStats(env, c) {
  const { results: byStatus } = await env.DB.prepare('SELECT status, COUNT(*) AS n FROM leads WHERE campaign_id = ? GROUP BY status').bind(c.id).all();
  const s = await env.DB.prepare(
    `SELECT COUNT(*) AS dialed,
       SUM(CASE WHEN answered_by IN ('human', 'unknown') THEN 1 ELSE 0 END) AS human,
       SUM(CASE WHEN answered_by LIKE 'machine%' OR answered_by = 'fax' THEN 1 ELSE 0 END) AS machine,
       SUM(abandoned) AS abandoned,
       SUM(CASE WHEN status IN ('queued', 'initiated', 'ringing') THEN 1 ELSE 0 END) AS ringing,
       SUM(CASE WHEN status = 'in-progress' THEN 1 ELSE 0 END) AS talking,
       SUM(COALESCE(duration, 0)) AS talk_seconds
     FROM calls WHERE campaign_id = ?`,
  ).bind(c.id).first();
  const ready = await env.DB.prepare("SELECT COUNT(*) AS n FROM agents WHERE campaign_id = ? AND status = 'ready' AND seat_call_sid IS NOT NULL AND last_seen > ?")
    .bind(c.id, now() - 45000).first();
  const leads = Object.fromEntries(byStatus.map((r) => [r.status, r.n]));
  const total = byStatus.reduce((a, r) => a + r.n, 0);
  const human = s.human || 0;
  return {
    id: c.id,
    name: c.name,
    mode: c.mode,
    route: c.route,
    vertical: c.vertical,
    status: c.status,
    dialRatio: c.dial_ratio,
    maxRatio: c.max_ratio,
    maxAbandonPct: c.max_abandon_pct,
    maxLines: c.max_lines,
    maxAttempts: c.max_attempts,
    retryMinutes: c.retry_minutes,
    callHours: c.call_hours,
    consentSource: c.consent_source,
    consentDate: c.consent_date,
    consentAttestedBy: c.consent_attested_by,
    smsNoAnswer: c.sms_no_answer || '',
    smsAfterCall: c.sms_after_call || '',
    createdAt: isoOrNull(c.created_at),
    stats: {
      leads: total,
      byStatus: leads,
      remaining: (leads.pending || 0) + (leads.dialing || 0),
      dialed: s.dialed || 0,
      humanAnswered: human,
      machine: s.machine || 0,
      abandoned: s.abandoned || 0,
      abandonPct: human ? Math.round(((s.abandoned || 0) / human) * 1000) / 10 : 0,
      ringing: s.ringing || 0,
      talking: s.talking || 0,
      talkSeconds: s.talk_seconds || 0,
      readyAgents: ready.n,
    },
  };
}

function campaignFields(body, existing) {
  const num = (v, lo, hi, d) => {
    const n = Number(v);
    return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : d;
  };
  const e = existing || {};
  const mode = ['predictive', 'power', 'preview'].includes(body.mode) ? body.mode : e.mode || 'predictive';
  const route = ['agents', 'may'].includes(body.route) ? body.route : e.route || 'agents';
  const vertical = VERTICALS.has(String(body.vertical || '').toLowerCase()) ? String(body.vertical).toLowerCase() : e.vertical || 'general';
  const hours = /^\d{1,2}-\d{1,2}$/.test(String(body.callHours || '')) ? body.callHours : e.call_hours || '8-21';
  const [hs, he] = hours.split('-').map(Number);
  return {
    name: String(body.name ?? e.name ?? '').trim().slice(0, 80),
    mode,
    route,
    vertical,
    dial_ratio: num(body.dialRatio, 1, 6, e.dial_ratio ?? 2),
    max_ratio: num(body.maxRatio, 1, 8, e.max_ratio ?? 4),
    max_abandon_pct: num(body.maxAbandonPct, 0.5, 3, e.max_abandon_pct ?? 3),
    max_lines: Math.round(num(body.maxLines, 1, 50, e.max_lines ?? 10)),
    max_attempts: Math.round(num(body.maxAttempts, 1, 10, e.max_attempts ?? 3)),
    retry_minutes: Math.round(num(body.retryMinutes, 10, 10080, e.retry_minutes ?? 120)),
    call_hours: hs >= 8 && he <= 21 && hs < he ? hours : '8-21',
    sms_no_answer: typeof body.smsNoAnswer === 'string' ? body.smsNoAnswer.slice(0, 600) : e.sms_no_answer ?? '',
    sms_after_call: typeof body.smsAfterCall === 'string' ? body.smsAfterCall.slice(0, 600) : e.sms_after_call ?? '',
  };
}

async function campaignsApi(env, request, url, seg, agent, reply) {
  const m = request.method;
  const db = env.DB;
  if (!seg[1] && m === 'GET') return reply(200, { campaigns: await campaignList(env) });
  if (!seg[1] && m === 'POST') {
    const body = await readJson(request);
    const f = campaignFields(body);
    if (f.name.length < 2) return reply(422, { error: 'name_required' });
    // List-level consent attestation (replaces the old per-lead consent fields).
    const source = String(body.consentSource || '').trim();
    const date = String(body.consentDate || '').trim();
    if (source.length < 3 || !/^\d{4}-\d{2}-\d{2}$/.test(date) || Date.parse(date) > Date.now() + 86400000 || body.attest !== true) {
      return reply(422, { error: 'attestation_required', message: 'Confirm where and when this list gave consent.' });
    }
    const id = `cmp_${crypto.randomUUID().slice(0, 12)}`;
    const t = now();
    await db.prepare(
      `INSERT INTO campaigns (id, name, mode, route, vertical, dial_ratio, max_ratio, max_abandon_pct, max_lines, max_attempts,
        retry_minutes, call_hours, caller_id, consent_source, consent_date, consent_attested_by, consent_attested_at,
        sms_no_answer, sms_after_call, status, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'draft', ?, ?)`,
    ).bind(
      id, f.name, f.mode, f.route, f.vertical, f.dial_ratio, f.max_ratio, f.max_abandon_pct, f.max_lines, f.max_attempts,
      f.retry_minutes, f.call_hours, env.CALLER_ID || null, source.slice(0, 120), date, agent, new Date(t).toISOString(),
      f.sms_no_answer, f.sms_after_call, t, t,
    ).run();
    await logEvent(env, 'campaign', `Campaign "${f.name}" created by ${agent}`, { campaignId: id });
    return reply(200, await withStats(env, await db.prepare('SELECT * FROM campaigns WHERE id = ?').bind(id).first()));
  }

  const c = await db.prepare('SELECT * FROM campaigns WHERE id = ?').bind(seg[1]).first();
  if (!c) return reply(404, { error: 'unknown_campaign' });

  if (!seg[2] && m === 'GET') return reply(200, await withStats(env, c));
  if (!seg[2] && m === 'PATCH') {
    const f = campaignFields(await readJson(request), c);
    await db.prepare(
      `UPDATE campaigns SET name = ?, mode = ?, route = ?, vertical = ?, dial_ratio = ?, max_ratio = ?, max_abandon_pct = ?,
        max_lines = ?, max_attempts = ?, retry_minutes = ?, call_hours = ?, sms_no_answer = ?, sms_after_call = ?, updated_at = ?
       WHERE id = ?`,
    ).bind(f.name || c.name, f.mode, f.route, f.vertical, f.dial_ratio, f.max_ratio, f.max_abandon_pct, f.max_lines,
      f.max_attempts, f.retry_minutes, f.call_hours, f.sms_no_answer, f.sms_after_call, now(), c.id).run();
    return reply(200, await withStats(env, await db.prepare('SELECT * FROM campaigns WHERE id = ?').bind(c.id).first()));
  }
  if (seg[2] === 'leads' && m === 'POST') return reply(200, await uploadLeads(env, c, await readJson(request)));
  if (seg[2] === 'leads' && m === 'GET') {
    const status = url.searchParams.get('status');
    const q = status
      ? db.prepare('SELECT * FROM leads WHERE campaign_id = ? AND status = ? ORDER BY updated_at DESC LIMIT 500').bind(c.id, status)
      : db.prepare('SELECT * FROM leads WHERE campaign_id = ? ORDER BY updated_at DESC LIMIT 500').bind(c.id);
    const { results } = await q.all();
    return reply(200, { leads: results.map((l) => ({ ...l, updated_at: isoOrNull(l.updated_at) })) });
  }
  if (['start', 'pause', 'stop'].includes(seg[2]) && m === 'POST') {
    const status = { start: 'running', pause: 'paused', stop: 'stopped' }[seg[2]];
    if (status === 'running') {
      const pending = await db.prepare("SELECT COUNT(*) AS n FROM leads WHERE campaign_id = ? AND status = 'pending'").bind(c.id).first();
      if (!pending.n) return reply(409, { error: 'no_leads', message: 'Upload a list before starting.' });
      if (!env.TWILIO_ACCOUNT_SID || !env.CALLER_ID) return reply(503, { error: 'twilio_not_configured' });
      if (c.route === 'may' && !env.FUNCTIONS_BASE) return reply(503, { error: 'may_not_configured' });
    }
    await db.prepare('UPDATE campaigns SET status = ?, updated_at = ? WHERE id = ?').bind(status, now(), c.id).run();
    await logEvent(env, 'campaign', `Campaign "${c.name}" ${status === 'running' ? 'started' : status} by ${agent}`, { campaignId: c.id });
    if (status === 'running') await kickDialer(env, request, c.id, '/start');
    return reply(200, await withStats(env, await db.prepare('SELECT * FROM campaigns WHERE id = ?').bind(c.id).first()));
  }
  if (seg[2] === 'reset-leads' && m === 'POST') {
    // Puts unanswered leads back in the queue (never DNC, booked or completed ones).
    await db.prepare(
      "UPDATE leads SET status = 'pending', attempts = 0, next_attempt_at = 0, updated_at = ? WHERE campaign_id = ? AND status IN ('no_answer', 'busy', 'machine', 'failed')",
    ).bind(now(), c.id).run();
    return reply(200, await withStats(env, c));
  }
  if (!seg[2] && m === 'DELETE') {
    if (c.status === 'running') return reply(409, { error: 'running' });
    await db.batch([
      db.prepare('DELETE FROM leads WHERE campaign_id = ?').bind(c.id),
      db.prepare("UPDATE campaigns SET status = 'deleted', updated_at = ? WHERE id = ?").bind(now(), c.id),
    ]);
    return reply(200, { ok: true });
  }
  return reply(404, { error: 'not_found' });
}

async function uploadLeads(env, c, body) {
  const db = env.DB;
  const rows = Array.isArray(body.leads) ? body.leads.slice(0, 1000) : [];
  const t = now();
  let invalid = 0;
  const clean = [];
  const seen = new Set();
  for (const r of rows) {
    const phone = normalizeUs(r.phone);
    if (!phone || !dialable(phone, env.CALLER_ID)) { invalid++; continue; }
    if (seen.has(phone)) continue;
    seen.add(phone);
    const s = (v, n = 80) => (v === undefined || v === null ? null : String(v).trim().slice(0, n) || null);
    clean.push({
      phone,
      first_name: s(r.first_name, 40), last_name: s(r.last_name, 40), address: s(r.address, 120), city: s(r.city, 60),
      state: s(r.state, 20), zip: s(r.zip, 10), tz: validZone(r.tz) ? r.tz : null,
      extra: r.extra && typeof r.extra === 'object' ? JSON.stringify(r.extra).slice(0, 2000) : null,
    });
  }
  const blocked = new Set();
  for (let i = 0; i < clean.length; i += 90) {
    const chunk = clean.slice(i, i + 90).map((x) => x.phone);
    const { results } = await db.prepare(
      `SELECT phone FROM suppression WHERE channel IN ('voice', 'all') AND phone IN (${chunk.map(() => '?').join(',')})`,
    ).bind(...chunk).all();
    results.forEach((x) => blocked.add(x.phone));
  }
  let added = 0;
  for (let i = 0; i < clean.length; i += 50) {
    const stmts = clean.slice(i, i + 50).map((x) =>
      db.prepare(
        `INSERT OR IGNORE INTO leads (campaign_id, phone, first_name, last_name, address, city, state, zip, tz, extra, status, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      ).bind(c.id, x.phone, x.first_name, x.last_name, x.address, x.city, x.state, x.zip, x.tz, x.extra,
        blocked.has(x.phone) ? 'dnc' : 'pending', t));
    const res = await db.batch(stmts);
    added += res.reduce((a, r) => a + ((r.meta && r.meta.changes) || 0), 0);
  }
  return {
    received: rows.length,
    added,
    duplicates: clean.length - added,
    invalid,
    suppressed: blocked.size,
  };
}

// ---------- agents ----------
async function agentHeartbeat(env, request, agent, body) {
  const db = env.DB;
  const t = now();
  await db.prepare('INSERT OR IGNORE INTO agents (id, status, last_seen, updated_at) VALUES (?, ?, ?, ?)').bind(agent, 'offline', t, t).run();
  const current = await db.prepare('SELECT * FROM agents WHERE id = ?').bind(agent).first();
  let status = current.status;
  let campaignId = current.campaign_id;
  if (body.campaignId !== undefined) campaignId = body.campaignId || null;
  if (['ready', 'paused', 'offline'].includes(body.status)) {
    // Never flip an agent who is talking to a lead.
    if (status !== 'on_call' || body.status === 'offline') status = body.status;
  }
  const clearCall = status === 'ready' || status === 'offline';
  await db.prepare('UPDATE agents SET status = ?, campaign_id = ?, last_seen = ?, updated_at = ?, current_call_sid = CASE WHEN ? THEN NULL ELSE current_call_sid END WHERE id = ?')
    .bind(status, campaignId, t, status !== current.status ? t : current.updated_at, clearCall ? 1 : 0, agent).run();
  if (status === 'ready' && current.status !== 'ready' && campaignId) await kickDialer(env, request, campaignId).catch(() => {});

  const row = await db.prepare('SELECT * FROM agents WHERE id = ?').bind(agent).first();
  let call = null;
  if (row.current_call_sid) {
    const cr = await db.prepare('SELECT * FROM calls WHERE sid = ?').bind(row.current_call_sid).first();
    const lead = cr && cr.lead_id ? await db.prepare('SELECT * FROM leads WHERE id = ?').bind(cr.lead_id).first() : null;
    call = cr && {
      sid: cr.sid, status: cr.status, campaignId: cr.campaign_id, phone: cr.to_num, answeredAt: isoOrNull(cr.answered_at),
      lead: lead && {
        id: lead.id, firstName: lead.first_name, lastName: lead.last_name, address: lead.address, city: lead.city,
        state: lead.state, zip: lead.zip, attempts: lead.attempts, extra: lead.extra ? JSON.parse(lead.extra) : null,
      },
    };
  }
  return {
    agent: { id: row.id, status: row.status, campaignId: row.campaign_id, seated: Boolean(row.seat_call_sid), wrapUntil: isoOrNull(row.wrap_until) },
    call,
  };
}

async function disposition(env, request, agent, body) {
  const db = env.DB;
  const call = await db.prepare('SELECT * FROM calls WHERE sid = ?').bind(String(body.callSid || '')).first();
  if (!call) return { error: 'unknown_call' };
  const d = String(body.disposition || '').slice(0, 40) || 'other';
  await db.prepare('UPDATE calls SET disposition = ? WHERE sid = ?').bind(d, call.sid).run();
  if (call.lead_id) {
    const status = d === 'appointment' ? 'booked' : body.dnc ? 'dnc' : null;
    await db.prepare('UPDATE leads SET disposition = ?, status = COALESCE(?, status), updated_at = ? WHERE id = ?')
      .bind(d, status, now(), call.lead_id).run();
  }
  if (body.dnc) await suppress(env, call.to_num, 'all', 'asked not to be called', agent);
  await logEvent(env, 'disposition', `${agent} marked ${call.to_num} as ${d.replace(/_/g, ' ')}${body.dnc ? ' (Do Not Call)' : ''}`, {
    callSid: call.sid, campaignId: call.campaign_id, phone: call.to_num,
  });
  if (body.ready !== false) {
    await db.prepare("UPDATE agents SET status = 'ready', current_call_sid = NULL, updated_at = ? WHERE id = ? AND status IN ('wrap', 'on_call')")
      .bind(now(), agent).run();
    if (call.campaign_id) await kickDialer(env, request, call.campaign_id).catch(() => {});
  }
  return { ok: true };
}

// ---------- Twilio webhooks ----------
async function handleTwilio(env, request, url, path) {
  const p = await twilioParams(env, request);
  if (!p) return new Response('Forbidden', { status: 403 });
  const db = env.DB;
  const t = now();
  const cid = url.searchParams.get('c');
  const leadId = parseInt(url.searchParams.get('l') || '0', 10) || null;

  if (path === '/twilio/answer') {
    const answeredBy = p.AnsweredBy || 'unknown';
    await db.prepare("UPDATE calls SET answered_by = ?, answered_at = COALESCE(answered_at, ?), status = 'in-progress' WHERE sid = ?")
      .bind(answeredBy, t, p.CallSid).run();
    const c = cid ? await db.prepare('SELECT * FROM campaigns WHERE id = ?').bind(cid).first() : null;
    const lead = leadId ? await db.prepare('SELECT * FROM leads WHERE id = ?').bind(leadId).first() : null;
    if (answeredBy.startsWith('machine') || answeredBy === 'fax') {
      await logEvent(env, 'machine', `Voicemail at ${p.To}, hung up`, { callSid: p.CallSid, campaignId: cid, phone: p.To });
      return twiml(el('Hangup'));
    }
    if (!c) return twiml(el('Hangup'));
    await db.prepare("UPDATE leads SET status = 'talking', updated_at = ? WHERE id = ?").bind(t, leadId).run();

    if (c.route === 'may') {
      const qs = new URLSearchParams({ vertical: c.vertical || 'general' });
      if (lead && lead.first_name) qs.set('first_name', lead.first_name);
      await logEvent(env, 'answered', `${p.To} answered, May is on the call`, { callSid: p.CallSid, campaignId: cid, phone: p.To });
      return twiml(el('Redirect', { method: 'POST' }, xmlText(`${env.FUNCTIONS_BASE.replace(/\/$/, '')}/ai-connect?${qs}`)));
    }

    // Hand the person to the longest-waiting ready agent, in one atomic update.
    const claimed = await db.prepare(
      `UPDATE agents SET status = 'on_call', current_call_sid = ?1, updated_at = ?2
       WHERE id = (SELECT id FROM agents WHERE status = 'ready' AND seat_call_sid IS NOT NULL AND campaign_id = ?3 AND last_seen > ?4 ORDER BY updated_at LIMIT 1)
         AND status = 'ready'
       RETURNING id`,
    ).bind(p.CallSid, t, cid, t - 45000).first();
    if (claimed) {
      await db.prepare('UPDATE calls SET agent_id = ? WHERE sid = ?').bind(claimed.id, p.CallSid).run();
      await logEvent(env, 'answered', `${p.To} answered, connected to ${claimed.id}`, { callSid: p.CallSid, campaignId: cid, phone: p.To });
      return twiml(el('Dial', {}, el('Conference', {
        beep: 'false', startConferenceOnEnter: 'true', endConferenceOnExit: 'false', waitUrl: '',
      }, xmlText(`seat-${claimed.id}`))));
    }

    // Nobody free: abandoned call. Identify the caller and offer opt-out right away.
    await db.prepare('UPDATE calls SET abandoned = 1 WHERE sid = ?').bind(p.CallSid).run();
    await logEvent(env, 'abandoned', `${p.To} answered but no agent was free`, { callSid: p.CallSid, campaignId: cid, phone: p.To });
    const company = env.COMPANY_NAME || 'our office';
    const q = `c=${encodeURIComponent(cid)}&l=${leadId || ''}`;
    return twiml(
      el('Gather', { numDigits: '1', timeout: '5', action: `${publicBase(env, request)}/twilio/optout?${q}`, method: 'POST' },
        say(`Hi, this is ${company} calling about your ${c.vertical === 'general' ? 'home service' : c.vertical} request. Sorry we missed you, we'll try again another time. To stop these calls, press 9 now, or call us at ${spokenNumber(c.caller_id || env.CALLER_ID)}.`)),
      say('Thank you. Goodbye.'),
      el('Hangup'),
    );
  }

  if (path === '/twilio/optout') {
    const to = normalizeUs(p.To);
    if (p.Digits === '9' && to) {
      await suppress(env, to, 'all', 'pressed 9 to opt out', 'ivr');
      await logEvent(env, 'dnc', `${to} pressed 9 and was added to Do-Not-Call`, { callSid: p.CallSid, campaignId: cid, phone: to });
      return twiml(say("You've been removed from our list. Goodbye."), el('Hangup'));
    }
    return twiml(say('Thank you. Goodbye.'), el('Hangup'));
  }

  if (path === '/twilio/call-status') {
    const status = p.CallStatus;
    const call = await db.prepare('SELECT * FROM calls WHERE sid = ?').bind(p.CallSid).first();
    if (!call) return new Response(null, { status: 204 });
    const terminal = TERMINAL.has(status);
    await db.prepare(
      `UPDATE calls SET status = ?, answered_by = COALESCE(?, answered_by),
         answered_at = CASE WHEN ? = 'in-progress' THEN COALESCE(answered_at, ?) ELSE answered_at END,
         ended_at = CASE WHEN ? THEN ? ELSE ended_at END, duration = COALESCE(?, duration)
       WHERE sid = ?`,
    ).bind(status, p.AnsweredBy || null, status, t, terminal ? 1 : 0, t, p.CallDuration ? parseInt(p.CallDuration, 10) : null, p.CallSid).run();
    if (!terminal) return new Response(null, { status: 204 });

    const fresh = await db.prepare('SELECT * FROM calls WHERE sid = ?').bind(p.CallSid).first();
    if (fresh.agent_id) {
      const c = await db.prepare('SELECT wrap_seconds FROM campaigns WHERE id = ?').bind(fresh.campaign_id).first();
      await db.prepare("UPDATE agents SET status = 'wrap', wrap_until = ?, updated_at = ? WHERE id = ? AND current_call_sid = ?")
        .bind(t + ((c && c.wrap_seconds) || 10) * 1000, t, fresh.agent_id, fresh.sid).run();
    }
    if (status !== 'completed' || !fresh.answered_at) {
      await logEvent(env, 'no_answer', `${fresh.to_num}: ${status.replace('-', ' ')}`, { callSid: fresh.sid, campaignId: fresh.campaign_id, phone: fresh.to_num });
    } else if (!String(fresh.answered_by || '').startsWith('machine')) {
      await logEvent(env, 'ended', `Call with ${fresh.to_num} ended after ${p.CallDuration || 0}s`, { callSid: fresh.sid, campaignId: fresh.campaign_id, phone: fresh.to_num });
    }
    await finishLead(env, request, fresh, status, fresh.answered_by);
    if (fresh.campaign_id) await kickDialer(env, request, fresh.campaign_id).catch(() => {});
    return new Response(null, { status: 204 });
  }

  if (path === '/twilio/sms-status') {
    if (['failed', 'undelivered'].includes(p.MessageStatus)) {
      await logEvent(env, 'sms_failed', `Text to ${p.To} not delivered: ${smsErrorText(parseInt(p.ErrorCode, 10))}`, { phone: p.To });
    }
    cache.delete('messages:30');
    return new Response(null, { status: 204 });
  }

  if (path === '/twilio/sms-inbound') {
    await inboundSms(env, { from: p.From, body: p.Body });
    return twiml(); // Twilio sends the carrier-required STOP/HELP replies itself
  }

  if (path === '/twilio/transcription') {
    if (p.RecordingSid && p.TranscriptionText) {
      await db.prepare('INSERT OR REPLACE INTO voicemail_text (recording_sid, text, created_at) VALUES (?, ?, ?)')
        .bind(p.RecordingSid, p.TranscriptionText.slice(0, 4000), t).run();
    }
    return new Response(null, { status: 204 });
  }

  if (path === '/twilio/seat') {
    // Conference events for an agent's seat (Functions /voice-outbound, To=seat:<campaign>).
    const agent = String(url.searchParams.get('agent') || '').toLowerCase();
    const leg = url.searchParams.get('leg') || 'seated';
    if (!agent) return new Response(null, { status: 204 });
    if (p.StatusCallbackEvent === 'conference-start') {
      await db.prepare(
        `INSERT INTO agents (id, status, campaign_id, seat_call_sid, last_seen, updated_at) VALUES (?, 'paused', ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET seat_call_sid = excluded.seat_call_sid, campaign_id = COALESCE(excluded.campaign_id, agents.campaign_id),
           last_seen = excluded.last_seen`,
      ).bind(agent, cid, leg, t, t).run();
      await logEvent(env, 'agent', `${agent} joined the dialer`, { campaignId: cid });
    } else if (p.StatusCallbackEvent === 'conference-end') {
      await db.prepare("UPDATE agents SET seat_call_sid = NULL, status = 'offline', current_call_sid = NULL, updated_at = ? WHERE id = ?")
        .bind(t, agent).run();
      await logEvent(env, 'agent', `${agent} left the dialer`, { campaignId: cid });
    }
    return new Response(null, { status: 204 });
  }

  if (path === '/twilio/agent-call') {
    // Status of calls agents place by hand (browser or softphone), for the live feed.
    if (TERMINAL.has(p.CallStatus)) {
      const who = String(p.To || '');
      await logEvent(env, p.CallStatus === 'completed' ? 'ended' : 'no_answer',
        `${who}: ${p.CallStatus === 'completed' ? `call ended after ${p.CallDuration || 0}s` : p.CallStatus.replace('-', ' ')}`,
        { callSid: p.CallSid, phone: who });
    } else if (p.CallStatus === 'in-progress') {
      await logEvent(env, 'answered', `${p.To} answered`, { callSid: p.CallSid, phone: p.To });
    }
    return new Response(null, { status: 204 });
  }

  return new Response('Not found', { status: 404 });
}

async function inboundSms(env, { from: rawFrom, body: rawBody }) {
  const db = env.DB;
  const from = normalizeUs(rawFrom) || String(rawFrom || '');
  const body = String(rawBody || '').trim();
  const word = body.toLowerCase().replace(/[^a-z ]/g, '').trim();
  cache.delete('messages:30');
  if (STOP_WORDS.has(word)) {
    await suppress(env, from, 'sms', 'replied STOP', 'sms');
    await logEvent(env, 'opt_out', `${from} replied ${body.toUpperCase()} and was opted out of texts`, { phone: from });
  } else if (START_WORDS.has(word)) {
    await db.prepare("DELETE FROM suppression WHERE phone = ? AND channel = 'sms'").bind(from).run();
    await logEvent(env, 'opt_in', `${from} replied ${body.toUpperCase()} and can be texted again`, { phone: from });
  } else {
    await logEvent(env, 'sms_in', `Text from ${from}: ${body.slice(0, 120)}`, { phone: from });
  }
}

// ---------- server hooks ----------
async function handleHooks(env, request, path) {
  const expectedKey = await hookKey(env);
  const keyOk = Boolean(expectedKey) && sameString(request.headers.get('X-PowerLine-Key'), expectedKey);
  if (path === '/hooks/sms-inbound') {
    if (!keyOk) return new Response('Forbidden', { status: 403 });
    await inboundSms(env, await readJson(request));
    return new Response(null, { status: 204 });
  }
  if (path === '/hooks/missed-call') {
    if (!keyOk) return new Response('Forbidden', { status: 403 });
    const body = await readJson(request);
    const from = normalizeUs(body.from);
    if (!from) return new Response(null, { status: 204 });
    const outcome = body.outcome === 'may' ? 'May took the call' : body.outcome === 'voicemail' ? 'went to voicemail' : 'was missed';
    await logEvent(env, 'missed', `Missed call from ${from}, ${outcome}`, { callSid: body.callSid, phone: from });
    const tpl = await getSetting(env, 'missed_call_sms', '');
    if (tpl) {
      const recent = await env.DB.prepare("SELECT 1 FROM events WHERE kind = 'sms_out' AND phone = ? AND ts > ? LIMIT 1")
        .bind(from, now() - 12 * 3600 * 1000).first();
      if (!recent) {
        try {
          const r = await sendSms(env, request, { to: from, body: fillTemplate(tpl, null, env), source: 'auto', respectHours: true });
          if (r.skipped) await logEvent(env, 'sms_skip', `Missed-call text to ${from} skipped (${r.skipped})`, { phone: from });
        } catch (err) {
          await logEvent(env, 'error', `Missed-call text to ${from} failed: ${err.message}`, { phone: from });
        }
      }
    }
    return new Response(null, { status: 204 });
  }

  if (path === '/hooks/elevenlabs') {
    // Post-call webhook: honors "don't call me" captured by May's data collection.
    const raw = await request.text();
    if (!(await validElevenLabs(env, raw, request.headers.get('ElevenLabs-Signature')))) return new Response('Forbidden', { status: 403 });
    let evt = {};
    try { evt = JSON.parse(raw); } catch (_) { return new Response(null, { status: 400 }); }
    const data = (evt.data && evt.data.analysis && evt.data.analysis.data_collection_results) || {};
    const val = (k) => data[k] && (data[k].value ?? data[k]);
    const meta = (evt.data && evt.data.metadata && evt.data.metadata.phone_call) || {};
    const phone = normalizeUs(meta.external_number || val('callback_number'));
    const summaryText = evt.data && evt.data.analysis && evt.data.analysis.transcript_summary;
    if (phone && (val('do_not_call') === true || val('do_not_call') === 'true')) {
      await suppress(env, phone, 'all', 'asked May not to be called', 'may');
      await logEvent(env, 'dnc', `${phone} asked May not to be called again and was added to Do-Not-Call`, { phone });
    }
    if (summaryText) await logEvent(env, 'may_summary', `May${phone ? ` with ${phone}` : ''}: ${summaryText}`, { phone });
    return new Response(null, { status: 204 });
  }
  return new Response('Not found', { status: 404 });
}

async function validElevenLabs(env, raw, header) {
  if (!env.ELEVENLABS_WEBHOOK_SECRET || !header) return false;
  const parts = Object.fromEntries(String(header).split(',').map((kv) => kv.split('=')));
  const ts = parseInt(parts.t, 10);
  if (!ts || Math.abs(Date.now() / 1000 - ts) > 30 * 60) return false;
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(env.ELEVENLABS_WEBHOOK_SECRET), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`${ts}.${raw}`)));
  const hex = [...mac].map((b) => b.toString(16).padStart(2, '0')).join('');
  return parts.v0 === hex;
}

// Exposed for tests.
export const _internal = { campaignFields, summary, isSuppressed };
