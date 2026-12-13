// Small helpers over D1 shared by the API, webhooks and the dialer.
import { twilioClient } from './twilio.js';
import { callableNow } from './tz.js';

export const now = () => Date.now();

export async function logEvent(env, kind, text, f = {}) {
  await env.DB.prepare('INSERT INTO events (ts, kind, call_sid, campaign_id, phone, text) VALUES (?, ?, ?, ?, ?, ?)')
    .bind(now(), kind, f.callSid || null, f.campaignId || null, f.phone || null, String(text).slice(0, 500))
    .run();
}

export async function isSuppressed(env, phone, channel) {
  const row = await env.DB.prepare("SELECT 1 FROM suppression WHERE phone = ? AND channel IN (?, 'all') LIMIT 1")
    .bind(phone, channel)
    .first();
  return Boolean(row);
}

export async function suppress(env, phone, channel, reason, source) {
  await env.DB.prepare('INSERT OR IGNORE INTO suppression (phone, channel, reason, source, created_at) VALUES (?, ?, ?, ?, ?)')
    .bind(phone, channel, reason || null, source || null, now())
    .run();
  if (channel !== 'sms') {
    await env.DB.prepare("UPDATE leads SET status = 'dnc', updated_at = ? WHERE phone = ? AND status IN ('pending', 'dialing', 'talking', 'no_answer', 'busy', 'machine')")
      .bind(now(), phone)
      .run();
  }
}

export async function getSetting(env, key, fallback = '') {
  const row = await env.DB.prepare('SELECT value FROM settings WHERE key = ?').bind(key).first();
  return row ? row.value : fallback;
}

export async function setSetting(env, key, value) {
  await env.DB.prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value')
    .bind(key, String(value))
    .run();
}

export function publicBase(env, request) {
  if (env.PUBLIC_BASE) return env.PUBLIC_BASE.replace(/\/$/, '');
  const u = new URL(request.url);
  return `${u.protocol}//${u.host}`;
}

const SMS_ERRORS = {
  30034: 'Blocked by carriers: this number is not registered for A2P 10DLC',
  30007: 'Filtered by the carrier as spam',
  30003: 'The phone is off or unreachable',
  30005: 'Unknown or inactive number',
  30006: 'Landline or a number that cannot receive texts',
  21610: 'The person has opted out (replied STOP)',
  21211: 'Invalid phone number',
};
export const smsErrorText = (code) => SMS_ERRORS[code] || (code ? `Twilio error ${code}` : 'Failed');

// Sends one SMS after the opt-out and quiet-hour checks. Returns { sid } or { skipped }.
export async function sendSms(env, request, { to, body, source, campaignId, lead, respectHours }) {
  const text = String(body || '').trim();
  if (!text) return { skipped: 'empty' };
  if (text.length > 1000) return { skipped: 'too_long' };
  if (await isSuppressed(env, to, 'sms')) return { skipped: 'opted_out' };
  if (respectHours && !callableNow(lead || {}, env.CALL_HOURS || '8-21')) return { skipped: 'quiet_hours' };
  const client = twilioClient(env);
  const params = {
    To: to,
    Body: text,
    StatusCallback: `${publicBase(env, request)}/twilio/sms-status`,
  };
  if (env.MESSAGING_SERVICE_SID) params.MessagingServiceSid = env.MESSAGING_SERVICE_SID;
  else params.From = env.CALLER_ID;
  const msg = await client.sendMessage(params);
  await logEvent(env, 'sms_out', `${source === 'auto' ? 'Auto-text' : 'Text'} sent to ${to}: ${text.slice(0, 80)}`, {
    phone: to,
    campaignId,
  });
  return { sid: msg.sid, status: msg.status };
}

// Fills template fields like {first_name} and {company}.
export function fillTemplate(tpl, lead, env) {
  return String(tpl || '')
    .replace(/\{first_name\}/g, (lead && lead.first_name) || 'there')
    .replace(/\{company\}/g, env.COMPANY_NAME || 'our team')
    .replace(/\{number\}/g, env.CALLER_ID || '');
}
