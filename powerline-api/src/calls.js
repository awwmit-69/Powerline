// Turns raw Twilio call legs into customer calls (one row per real conversation
// with an outside number). Agent browser/softphone legs are folded away.

const isPstn = (n) => /^\+\d{8,15}$/.test(String(n || ''));

export function customerLeg(c) {
  const dir = String(c.direction || '');
  if (dir === 'inbound') {
    if (!isPstn(c.from)) return null; // browser/softphone originate leg
    return { direction: 'inbound', remote: c.from, ours: c.to };
  }
  if (dir.startsWith('outbound')) {
    if (!isPstn(c.to)) return null; // ringing an agent device
    return { direction: 'outbound', remote: c.to, ours: c.from };
  }
  return null;
}

export function toCallRow(c, meta) {
  const leg = customerLeg(c);
  if (!leg) return null;
  const m = meta || {};
  return {
    sid: c.sid,
    direction: leg.direction,
    remote: leg.remote,
    ours: leg.ours,
    status: c.status,
    answeredBy: m.answered_by || c.answered_by || null,
    startedAt: c.start_time ? new Date(c.start_time).toISOString() : (c.date_created ? new Date(c.date_created).toISOString() : null),
    endedAt: c.end_time ? new Date(c.end_time).toISOString() : null,
    duration: parseInt(c.duration || '0', 10) || 0,
    campaignId: m.campaign_id || null,
    agentId: m.agent_id || null,
    route: m.route || null,
    abandoned: Boolean(m.abandoned),
    disposition: m.disposition || null,
  };
}

const ACTIVE = new Set(['queued', 'initiated', 'ringing', 'in-progress']);
export const isActive = (status) => ACTIVE.has(String(status));

export function summarizeCalls(rows) {
  const s = { total: 0, inbound: 0, outbound: 0, connected: 0, noAnswer: 0, busy: 0, failed: 0, machine: 0, talkSeconds: 0 };
  for (const r of rows) {
    s.total++;
    s[r.direction]++;
    if (r.answeredBy && String(r.answeredBy).startsWith('machine')) s.machine++;
    else if (r.status === 'completed' && r.duration > 0) s.connected++;
    if (r.status === 'no-answer') s.noAnswer++;
    if (r.status === 'busy') s.busy++;
    if (r.status === 'failed' || r.status === 'canceled') s.failed++;
    s.talkSeconds += r.duration;
  }
  return s;
}

// Midnight today in the given zone, as a Date.
export function startOfDay(zone, now = new Date()) {
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat('en-US', {
      timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
    }).formatToParts(now).map((p) => [p.type, p.value]),
  );
  const asUtc = Date.UTC(+parts.year, +parts.month - 1, +parts.day, +parts.hour, +parts.minute, +parts.second);
  const offset = asUtc - now.getTime();
  return new Date(Date.UTC(+parts.year, +parts.month - 1, +parts.day) - offset);
}
