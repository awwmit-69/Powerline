// Tiny TwiML builder (no SDK in Workers).
const esc = (s) => String(s ?? '').replace(/[<>&'"]/g, (c) => ({ '<': '&lt;', '>': '&gt;', '&': '&amp;', "'": '&apos;', '"': '&quot;' })[c]);
const attrs = (o) => Object.entries(o || {}).filter(([, v]) => v !== undefined && v !== null).map(([k, v]) => ` ${k}="${esc(v)}"`).join('');

export const el = (name, a, inner) => (inner === undefined ? `<${name}${attrs(a)}/>` : `<${name}${attrs(a)}>${inner}</${name}>`);
export const say = (text) => el('Say', { voice: 'Polly.Joanna' }, esc(text));
export const text = esc;

export function twiml(...parts) {
  return new Response(`<?xml version="1.0" encoding="UTF-8"?><Response>${parts.join('')}</Response>`, {
    headers: { 'Content-Type': 'text/xml' },
  });
}

// Speaks a +1XXXXXXXXXX number digit by digit.
export function spokenNumber(e164) {
  const d = String(e164 || '').replace(/^\+1/, '').replace(/\D/g, '');
  if (d.length !== 10) return d.split('').join(' ');
  return `${d.slice(0, 3).split('').join(' ')}, ${d.slice(3, 6).split('').join(' ')}, ${d.slice(6).split('').join(' ')}`;
}
