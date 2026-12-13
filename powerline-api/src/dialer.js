// Predictive dialer: one Durable Object per running campaign, ticking every 2s.
import { linesToDial, abandonRate, adjustRatio } from './pacing.js';
import { callableNow } from './tz.js';
import { twilioClient } from './twilio.js';
import { logEvent, now, publicBase, fillTemplate, sendSms } from './store.js';
import { dialable } from './phone.js';

const TICK_MS = 2000;
const DAY = 24 * 3600 * 1000;

export async function tick(env, campaignId, base) {
  const db = env.DB;
  const t = now();
  const c = await db.prepare('SELECT * FROM campaigns WHERE id = ?').bind(campaignId).first();
  if (!c || c.status !== 'running') return { stop: true };

  // Agents: finish wrap-up, drop agents whose app stopped checking in.
  await db.batch([
    db.prepare("UPDATE agents SET status = 'ready', current_call_sid = NULL, updated_at = ? WHERE status = 'wrap' AND wrap_until <= ?").bind(t, t),
    db.prepare("UPDATE agents SET status = 'offline', updated_at = ? WHERE last_seen < ? AND status IN ('ready', 'wrap', 'paused')").bind(t, t - 45000),
  ]);

  const counts = await db.prepare(
    `SELECT
       (SELECT COUNT(*) FROM agents WHERE campaign_id = ?1 AND status = 'ready' AND seat_call_sid IS NOT NULL) AS ready,
       (SELECT COUNT(*) FROM calls WHERE campaign_id = ?1 AND status IN ('queued', 'initiated', 'ringing') AND created_at > ?2) AS inflight,
       (SELECT COUNT(*) FROM calls WHERE campaign_id = ?1 AND status = 'in-progress' AND created_at > ?3) AS talking,
       (SELECT COUNT(*) FROM calls WHERE campaign_id = ?1 AND answered_by IN ('human', 'unknown') AND created_at > ?4) AS human,
       (SELECT COUNT(*) FROM calls WHERE campaign_id = ?1 AND abandoned = 1 AND created_at > ?4) AS abandoned`,
  ).bind(campaignId, t - 120000, t - 3600000, t - 30 * DAY).first();

  let ratio = c.dial_ratio;
  if (c.mode === 'predictive' && c.route === 'agents') {
    const next = adjustRatio({
      ratio,
      maxRatio: c.max_ratio,
      maxAbandonPct: c.max_abandon_pct,
      rate: abandonRate(counts.human, counts.abandoned),
      sample: counts.human,
      idleAgents: counts.ready,
    });
    if (next !== ratio) {
      ratio = next;
      await db.prepare('UPDATE campaigns SET dial_ratio = ?, updated_at = ? WHERE id = ?').bind(ratio, t, campaignId).run();
    }
  }

  const n = linesToDial({
    mode: c.mode,
    route: c.route,
    readyAgents: counts.ready,
    ratio,
    inFlight: counts.inflight,
    talking: counts.talking,
    maxLines: c.max_lines,
  });

  let dialed = 0;
  if (n > 0) dialed = await dialLeads(env, c, n, base);

  if (dialed === 0 && counts.inflight === 0 && counts.talking === 0) {
    const left = await db.prepare(
      "SELECT COUNT(*) AS n FROM leads WHERE campaign_id = ? AND status IN ('pending', 'dialing', 'talking')",
    ).bind(campaignId).first();
    if (!left.n) {
      await db.prepare("UPDATE campaigns SET status = 'done', updated_at = ? WHERE id = ?").bind(t, campaignId).run();
      await logEvent(env, 'campaign', `Campaign "${c.name}" finished: every lead has been worked.`, { campaignId });
      return { stop: true };
    }
  }
  return { stop: false, dialed, ready: counts.ready, inFlight: counts.inflight, ratio };
}

async function dialLeads(env, c, n, base) {
  const db = env.DB;
  const t = now();
  const { results } = await db.prepare(
    "SELECT * FROM leads WHERE campaign_id = ? AND status = 'pending' AND next_attempt_at <= ? ORDER BY attempts, id LIMIT ?",
  ).bind(c.id, t, n * 4).all();
  if (!results.length) return 0;

  const phones = results.map((l) => l.phone);
  const blocked = new Set(
    (await db.prepare(
      `SELECT phone FROM suppression WHERE channel IN ('voice', 'all') AND phone IN (${phones.map(() => '?').join(',')})`,
    ).bind(...phones).all()).results.map((r) => r.phone),
  );

  const client = twilioClient(env);
  const callerId = c.caller_id || env.CALLER_ID;
  let dialed = 0;
  for (const lead of results) {
    if (dialed >= n) break;
    if (blocked.has(lead.phone) || !dialable(lead.phone, callerId)) {
      await db.prepare("UPDATE leads SET status = 'dnc', last_result = 'suppressed', updated_at = ? WHERE id = ?").bind(t, lead.id).run();
      continue;
    }
    if (!callableNow(lead, c.call_hours || env.CALL_HOURS)) {
      await db.prepare('UPDATE leads SET next_attempt_at = ?, updated_at = ? WHERE id = ?').bind(t + 30 * 60000, t, lead.id).run();
      continue;
    }
    const claim = await db.prepare(
      "UPDATE leads SET status = 'dialing', attempts = attempts + 1, updated_at = ? WHERE id = ? AND status = 'pending'",
    ).bind(t, lead.id).run();
    if (!claim.meta || claim.meta.changes !== 1) continue;

    const q = `c=${encodeURIComponent(c.id)}&l=${lead.id}`;
    try {
      const call = await client.createCall({
        To: lead.phone,
        From: callerId,
        Url: `${base}/twilio/answer?${q}`,
        Method: 'POST',
        StatusCallback: `${base}/twilio/call-status?${q}`,
        StatusCallbackMethod: 'POST',
        StatusCallbackEvent: ['initiated', 'ringing', 'answered', 'completed'],
        MachineDetection: 'Enable',
        MachineDetectionTimeout: c.route === 'may' ? 6 : 4,
        Timeout: c.ring_seconds || 22,
        TimeLimit: 3600,
      });
      await db.batch([
        db.prepare(
          "INSERT OR REPLACE INTO calls (sid, campaign_id, lead_id, direction, from_num, to_num, status, route, created_at) VALUES (?, ?, ?, 'outbound', ?, ?, 'queued', ?, ?)",
        ).bind(call.sid, c.id, lead.id, callerId, lead.phone, c.route, t),
        db.prepare('UPDATE leads SET last_call_sid = ? WHERE id = ?').bind(call.sid, lead.id),
      ]);
      dialed++;
    } catch (err) {
      await db.prepare("UPDATE leads SET status = 'failed', last_result = ?, updated_at = ? WHERE id = ?")
        .bind(`twilio ${err.code || err.status || 'error'}`, t, lead.id).run();
      await logEvent(env, 'error', `Could not dial ${lead.phone}: ${err.message}`, { campaignId: c.id, phone: lead.phone });
      if (err.status === 401 || err.status === 403 || err.status === 429) break;
    }
  }
  if (dialed) await logEvent(env, 'dial', `Dialing ${dialed} lead${dialed > 1 ? 's' : ''} for "${c.name}"`, { campaignId: c.id });
  return dialed;
}

// Called from the call status webhook when a dialer call ends.
export async function finishLead(env, request, call, status, answeredBy) {
  const db = env.DB;
  const t = now();
  if (!call.lead_id) return;
  const lead = await db.prepare('SELECT * FROM leads WHERE id = ?').bind(call.lead_id).first();
  const c = await db.prepare('SELECT * FROM campaigns WHERE id = ?').bind(call.campaign_id).first();
  if (!lead || !c) return;
  if (['dnc', 'booked'].includes(lead.status)) return;

  const machine = String(answeredBy || '').startsWith('machine') || answeredBy === 'fax';
  let result;
  if (call.abandoned) result = 'abandoned';
  else if (machine) result = 'machine';
  else if (status === 'completed' && call.answered_at) result = 'done';
  else if (status === 'busy') result = 'busy';
  else if (status === 'no-answer' || status === 'canceled') result = 'no_answer';
  else result = 'failed';

  const retryable = ['machine', 'busy', 'no_answer'].includes(result);
  if (retryable && lead.attempts < c.max_attempts) {
    await db.prepare("UPDATE leads SET status = 'pending', next_attempt_at = ?, last_result = ?, updated_at = ? WHERE id = ?")
      .bind(t + c.retry_minutes * 60000, result, t, lead.id).run();
    return;
  }
  await db.prepare('UPDATE leads SET status = ?, last_result = ?, updated_at = ? WHERE id = ?')
    .bind(result, result, t, lead.id).run();

  const tpl = result === 'done' ? c.sms_after_call : retryable ? c.sms_no_answer : null;
  if (tpl) {
    try {
      const r = await sendSms(env, request, {
        to: lead.phone, body: fillTemplate(tpl, lead, env), source: 'auto', campaignId: c.id, lead, respectHours: true,
      });
      if (r.skipped) await logEvent(env, 'sms_skip', `Auto-text to ${lead.phone} skipped (${r.skipped})`, { campaignId: c.id, phone: lead.phone });
    } catch (err) {
      await logEvent(env, 'error', `Auto-text to ${lead.phone} failed: ${err.message}`, { campaignId: c.id, phone: lead.phone });
    }
  }
}

export class Dialer {
  constructor(state, env) {
    this.state = state;
    this.env = env;
  }

  async fetch(request) {
    const url = new URL(request.url);
    const cid = url.searchParams.get('c');
    const base = url.searchParams.get('base');
    if (cid) await this.state.storage.put('cid', cid);
    if (base) await this.state.storage.put('base', base);
    const current = await this.state.storage.getAlarm();
    const soon = Date.now() + (url.pathname === '/start' ? 50 : 300);
    if (!current || current > soon) await this.state.storage.setAlarm(soon);
    return new Response('ok');
  }

  async alarm() {
    const cid = await this.state.storage.get('cid');
    const base = await this.state.storage.get('base');
    if (!cid || !base) return;
    let result = { stop: false };
    try {
      result = await tick(this.env, cid, base);
    } catch (err) {
      await logEvent(this.env, 'error', `Dialer error: ${err.message}`, { campaignId: cid }).catch(() => {});
    }
    if (!result.stop) await this.state.storage.setAlarm(Date.now() + TICK_MS);
  }
}

export async function kickDialer(env, request, campaignId, path = '/kick') {
  const id = env.DIALER.idFromName(campaignId);
  const base = publicBase(env, request);
  await env.DIALER.get(id).fetch(`https://dialer${path}?c=${encodeURIComponent(campaignId)}&base=${encodeURIComponent(base)}`);
}
