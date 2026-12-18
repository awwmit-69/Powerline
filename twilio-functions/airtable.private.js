// PRIVATE function /airtable — logs PowerLine calls and texts to the Airtable CRM.
// Every call is best-effort: a slow, failing or unconfigured Airtable must never
// break a call or an SMS. With no AIRTABLE_TOKEN set, every helper does nothing.
//
// Env: AIRTABLE_TOKEN (secret), AIRTABLE_BASE_ID, AIRTABLE_CONVERSATIONS_TABLE,
//      AIRTABLE_CONTACTS_TABLE, optional AIRTABLE_TIMEOUT_MS (default 2500).

const API = 'https://api.airtable.com/v0';

function enabled(context) {
  return Boolean(context && context.AIRTABLE_TOKEN && context.AIRTABLE_BASE_ID);
}

function timeoutMs(context) {
  const n = parseInt((context && context.AIRTABLE_TIMEOUT_MS) || '2500', 10);
  return Number.isFinite(n) && n > 0 ? Math.min(n, 8000) : 2500;
}

// E.164-ish cleanup for matching: keep a leading + and digits only.
function normalizePhone(raw) {
  const s = String(raw || '').trim();
  if (!s || s.startsWith('client:') || s.startsWith('sip:')) return '';
  const digits = s.replace(/[^\d]/g, '');
  if (!digits) return '';
  if (digits.length === 10) return `+1${digits}`;
  if (digits.length === 11 && digits.startsWith('1')) return `+${digits}`;
  return s.startsWith('+') ? `+${digits}` : digits;
}

async function request(context, method, path, body, fetchImpl) {
  const doFetch = fetchImpl || global.fetch;
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), timeoutMs(context));
  try {
    const res = await doFetch(`${API}/${context.AIRTABLE_BASE_ID}/${path}`, {
      method,
      headers: { Authorization: `Bearer ${context.AIRTABLE_TOKEN}`, 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : undefined,
      signal: ctrl.signal,
    });
    if (!res.ok) {
      console.log(`AIRTABLE_FAIL ${method} status=${res.status}`);
      return null;
    }
    return await res.json();
  } finally {
    clearTimeout(timer);
  }
}

function clean(fields) {
  const out = {};
  for (const [k, v] of Object.entries(fields || {})) {
    if (v === undefined || v === null || v === '' || (typeof v === 'number' && !Number.isFinite(v))) continue;
    out[k] = typeof v === 'string' ? v.slice(0, 10000) : v;
  }
  return out;
}

// Find a contact by phone; create one if missing. Returns { id, name } or null.
async function upsertContact(context, { phone, name, source } = {}, fetchImpl) {
  if (!enabled(context)) return null;
  const e164 = normalizePhone(phone);
  if (!e164) return null;
  const table = encodeURIComponent(context.AIRTABLE_CONTACTS_TABLE || 'Contacts');
  try {
    const formula = encodeURIComponent(`{Phone}='${e164.replace(/'/g, '')}'`);
    const found = await request(context, 'GET', `${table}?maxRecords=1&filterByFormula=${formula}`, null, fetchImpl);
    const hit = found && found.records && found.records[0];
    if (hit) return { id: hit.id, name: (hit.fields && hit.fields.Name) || '' };
    const created = await request(
      context,
      'POST',
      table,
      { typecast: true, records: [{ fields: clean({ Name: name || e164, Phone: e164, Source: source }) }] },
      fetchImpl,
    );
    const rec = created && created.records && created.records[0];
    return rec ? { id: rec.id, name: (rec.fields && rec.fields.Name) || name || e164 } : null;
  } catch (err) {
    console.log(`AIRTABLE_CONTACT_ERR ${err && err.name}`);
    return null;
  }
}

// Log one conversation row; also makes sure the contact exists.
// entry: { channel, direction, phone, agent, duration, status, body, recordingUrl, sid, summary, date }
async function logConversation(context, entry = {}, fetchImpl) {
  if (!enabled(context)) return null;
  try {
    const channel = entry.channel || 'Call';
    const direction = entry.direction || 'Inbound';
    const phone = normalizePhone(entry.phone);
    const contact = phone
      ? await upsertContact(context, { phone, source: channel === 'SMS' ? 'PowerLine SMS' : 'PowerLine call' }, fetchImpl)
      : null;
    const contactName = contact && contact.name && contact.name !== phone ? contact.name : '';
    const who = contactName || phone || 'unknown';
    const summary = entry.summary || `${direction} ${channel.toLowerCase()} ${direction === 'Inbound' ? 'from' : 'to'} ${who}${entry.status ? ` (${entry.status})` : ''}`;
    const fields = clean({
      Summary: summary,
      Date: entry.date || new Date().toISOString(),
      Channel: channel,
      Direction: direction,
      Phone: phone,
      'Contact Name': contactName,
      Agent: entry.agent,
      'Duration (seconds)': entry.duration !== undefined && entry.duration !== '' ? Number(entry.duration) : undefined,
      Status: entry.status,
      'Body/Transcript': entry.body,
      'Recording URL': entry.recordingUrl,
      'Twilio SID': entry.sid,
    });
    const table = encodeURIComponent(context.AIRTABLE_CONVERSATIONS_TABLE || 'Conversations');
    const res = await request(context, 'POST', table, { typecast: true, records: [{ fields }] }, fetchImpl);
    return (res && res.records && res.records[0] && res.records[0].id) || null;
  } catch (err) {
    console.log(`AIRTABLE_LOG_ERR ${err && err.name}`);
    return null;
  }
}

// Which side of a call is the customer, given our own number(s).
function callParty(context, from, to) {
  const ours = normalizePhone(context && context.CALLER_ID);
  const f = String(from || '');
  const fromUs = f.startsWith('client:') || f.startsWith('sip:') || (ours && normalizePhone(f) === ours);
  return fromUs ? { direction: 'Outbound', phone: to, agent: agentOf(f) } : { direction: 'Inbound', phone: from, agent: '' };
}

function agentOf(from) {
  const f = String(from || '');
  if (f.startsWith('client:')) return f.slice(7);
  const m = f.match(/^sip:([^@;]+)@/i);
  return m ? m[1] : '';
}

module.exports = { enabled, normalizePhone, upsertContact, logConversation, callParty, agentOf };
