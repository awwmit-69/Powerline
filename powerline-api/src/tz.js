// Lead time zones for calling-hour rules (TCPA: 8am-9pm called party local time).
// Order: explicit IANA tz on the lead, then ZIP prefix, then a conservative
// fallback that only allows hours valid in every continental US zone.

const ZIP3 = [
  // [from, to, zone] on the first three ZIP digits. Unlisted = Eastern.
  [324, 325, 'America/Chicago'], [350, 369, 'America/Chicago'], [370, 374, 'America/Chicago'],
  [380, 397, 'America/Chicago'], [420, 424, 'America/Chicago'], [463, 464, 'America/Chicago'],
  [476, 477, 'America/Chicago'], [500, 576, 'America/Chicago'], [577, 577, 'America/Denver'],
  [580, 585, 'America/Chicago'], [586, 588, 'America/Denver'], [590, 599, 'America/Denver'],
  [600, 689, 'America/Chicago'], [690, 693, 'America/Denver'], [700, 797, 'America/Chicago'],
  [798, 799, 'America/Denver'], [800, 834, 'America/Denver'], [835, 835, 'America/Los_Angeles'],
  [836, 837, 'America/Denver'], [838, 838, 'America/Los_Angeles'], [840, 847, 'America/Denver'],
  [850, 865, 'America/Phoenix'], [870, 884, 'America/Denver'], [889, 961, 'America/Los_Angeles'],
  [967, 968, 'Pacific/Honolulu'], [970, 994, 'America/Los_Angeles'], [995, 999, 'America/Anchorage'],
];

export function zoneForZip(zip) {
  const m = String(zip ?? '').match(/^\s*(\d{5})/);
  if (!m) return null;
  const p = parseInt(m[1].slice(0, 3), 10);
  if (p < 10) return null; // 000-009: Puerto Rico / territories, not dialed
  for (const [a, b, zone] of ZIP3) if (p >= a && p <= b) return zone;
  return 'America/New_York';
}

export function validZone(tz) {
  if (!tz) return false;
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: tz });
    return true;
  } catch (_) {
    return false;
  }
}

export function localHour(zone, now = new Date()) {
  return parseInt(
    new Intl.DateTimeFormat('en-US', { hour: 'numeric', hourCycle: 'h23', timeZone: zone }).format(now),
    10,
  );
}

export function parseHours(spec) {
  const [a, b] = String(spec || '8-21').split('-').map((n) => parseInt(n, 10));
  return [Number.isFinite(a) ? a : 8, Number.isFinite(b) ? b : 21];
}

// Zones to check for a lead: one when known, all mainland zones when not.
export function zonesForLead(lead) {
  if (lead && validZone(lead.tz)) return [lead.tz];
  const z = lead && zoneForZip(lead.zip);
  if (z) return [z];
  return ['America/New_York', 'America/Chicago', 'America/Denver', 'America/Los_Angeles'];
}

export function callableNow(lead, hoursSpec, now = new Date()) {
  const [start, end] = parseHours(hoursSpec);
  return zonesForLead(lead).every((zone) => {
    const h = localHour(zone, now);
    return h >= start && h < end;
  });
}
