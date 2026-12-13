// US/Canada number handling shared by the API and the dialer.
const BLOCKED_NPA = new Set([
  '900', '500', '521', '522', '523', '524', '525', '526', '527', '528', '529',
  '533', '544', '566', '577', '588', '700', '710',
  '242', '246', '264', '268', '284', '340', '345', '441', '473', '649', '658',
  '664', '670', '671', '684', '721', '758', '767', '784', '787', '809', '829',
  '849', '868', '869', '876', '939',
]);

// Returns +1XXXXXXXXXX or null.
export function normalizeUs(raw) {
  const d = String(raw ?? '').replace(/[^\d]/g, '');
  let ten = null;
  if (d.length === 10) ten = d;
  else if (d.length === 11 && d.startsWith('1')) ten = d.slice(1);
  if (!ten || !/^[2-9]\d{2}[2-9]\d{6}$/.test(ten)) return null;
  return `+1${ten}`;
}

// Same rules as twilio-functions/dialrules: no N11, premium or Caribbean NPAs.
export function dialable(e164, callerId) {
  if (!e164) return false;
  const npa = e164.slice(2, 5);
  if (BLOCKED_NPA.has(npa) || e164.slice(5, 8) === '976') return false;
  if (callerId && e164 === callerId) return false;
  return true;
}
