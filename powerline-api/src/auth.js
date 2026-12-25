// Session tokens are issued by the Twilio Functions /auth-verify endpoint
// (HS256, typ "pl-session") and signed with the shared SESSION_SECRET.

const enc = new TextEncoder();

function b64urlToBytes(s) {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4);
  const bin = atob(b64);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

function bytesToB64url(bytes) {
  let bin = '';
  for (const b of new Uint8Array(bytes)) bin += String.fromCharCode(b);
  return btoa(bin).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
}

async function hmac(secret, data, hash = 'SHA-256') {
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash }, false, ['sign']);
  return new Uint8Array(await crypto.subtle.sign('HMAC', key, enc.encode(data)));
}

function sameBytes(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

export async function verifySession(token, secret, nowSec = Math.floor(Date.now() / 1000)) {
  try {
    if (!secret || String(secret).length < 32) return null;
    const parts = String(token || '').split('.');
    if (parts.length !== 3) return null;
    const [h, b, s] = parts;
    const expected = await hmac(secret, `${h}.${b}`);
    if (!sameBytes(expected, b64urlToBytes(s))) return null;
    const header = JSON.parse(new TextDecoder().decode(b64urlToBytes(h)));
    if (header.alg !== 'HS256') return null;
    const payload = JSON.parse(new TextDecoder().decode(b64urlToBytes(b)));
    if (payload.typ !== 'pl-session' || typeof payload.sub !== 'string') return null;
    if (!payload.exp || payload.exp < nowSec) return null;
    return payload;
  } catch (_) {
    return null;
  }
}

// Twilio request validation: HMAC-SHA1 of the full URL plus sorted POST params.
export async function validTwilioSignature(authToken, url, params, signature) {
  if (!authToken || !signature) return false;
  const data = url + Object.keys(params).sort().map((k) => k + params[k]).join('');
  const mac = await hmac(authToken, data, 'SHA-1');
  let bin = '';
  for (const x of mac) bin += String.fromCharCode(x);
  const expected = btoa(bin);
  return expected.length === signature.length && sameBytes(enc.encode(expected), enc.encode(signature));
}

// Short-lived signed link for voicemail audio (audio tags can't send headers).
export async function mediaToken(secret, sid, ttl = 3600, nowSec = Math.floor(Date.now() / 1000)) {
  const exp = nowSec + ttl;
  return `${exp}.${bytesToB64url(await hmac(secret, `media:${sid}:${exp}`))}`;
}

export async function checkMediaToken(secret, sid, token, nowSec = Math.floor(Date.now() / 1000)) {
  const [expStr, sig] = String(token || '').split('.');
  const exp = parseInt(expStr, 10);
  if (!exp || exp < nowSec || !sig) return false;
  const expected = await hmac(secret, `media:${sid}:${exp}`);
  return sameBytes(expected, b64urlToBytes(sig));
}

// Signs a session the same way /auth-verify does (used by tests only).
// Shared key for Functions -> server hooks. WEBHOOK_KEY wins when set; otherwise
// both sides derive the same key from SESSION_SECRET, so no extra secret is needed.
export async function hookKey(env) {
  if (env.WEBHOOK_KEY) return String(env.WEBHOOK_KEY);
  if (!env.SESSION_SECRET || String(env.SESSION_SECRET).length < 32) return '';
  const mac = await hmac(String(env.SESSION_SECRET), 'powerline-hooks');
  return [...mac].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export function sameString(a, b) {
  a = String(a || ''); b = String(b || '');
  if (!a || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

export async function signSessionForTest(payload, secret, ttl = 3600) {
  const now = Math.floor(Date.now() / 1000);
  const h = bytesToB64url(enc.encode(JSON.stringify({ alg: 'HS256', typ: 'JWT' })));
  const b = bytesToB64url(enc.encode(JSON.stringify({ ...payload, typ: 'pl-session', iat: now, exp: now + ttl })));
  return `${h}.${b}.${bytesToB64url(await hmac(secret, `${h}.${b}`))}`;
}
