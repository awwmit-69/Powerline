// Minimal Twilio REST client for Workers (fetch + basic auth).

export function twilioClient(env) {
  const base = (env.TWILIO_API_BASE || 'https://api.twilio.com').replace(/\/$/, '');
  const account = env.TWILIO_ACCOUNT_SID;
  // An API key pair is preferred; the account SID + auth token also work.
  const user = env.TWILIO_API_KEY_SID && env.TWILIO_API_KEY_SECRET ? env.TWILIO_API_KEY_SID : account;
  const pass = env.TWILIO_API_KEY_SID && env.TWILIO_API_KEY_SECRET ? env.TWILIO_API_KEY_SECRET : env.TWILIO_AUTH_TOKEN;
  const auth = 'Basic ' + btoa(`${user}:${pass}`);
  const root = `${base}/2010-04-01/Accounts/${account}`;

  async function request(method, path, params) {
    const url = path.startsWith('http') ? path : `${root}${path}`;
    const init = { method, headers: { Authorization: auth } };
    let target = url;
    if (params && method === 'GET') {
      const qs = new URLSearchParams(params).toString();
      if (qs) target += (url.includes('?') ? '&' : '?') + qs;
    } else if (params) {
      const body = new URLSearchParams();
      for (const [k, v] of Object.entries(params)) {
        if (v === undefined || v === null) continue;
        if (Array.isArray(v)) v.forEach((x) => body.append(k, x));
        else body.append(k, String(v));
      }
      init.body = body;
      init.headers['Content-Type'] = 'application/x-www-form-urlencoded';
    }
    const res = await fetch(target, init);
    const text = await res.text();
    let json = {};
    try { json = JSON.parse(text); } catch (_) { json = { raw: text }; }
    if (!res.ok) {
      const err = new Error(json.message || `Twilio ${res.status}`);
      err.status = res.status;
      err.code = json.code;
      throw err;
    }
    return json;
  }

  // Follows next_page_uri up to maxItems.
  async function list(path, key, params, maxItems = 1000) {
    const out = [];
    let page = await request('GET', path, { PageSize: Math.min(1000, maxItems), ...params });
    for (;;) {
      out.push(...(page[key] || []));
      if (out.length >= maxItems || !page.next_page_uri) break;
      page = await request('GET', `${base}${page.next_page_uri}`);
    }
    return out.slice(0, maxItems);
  }

  return {
    createCall: (p) => request('POST', '/Calls.json', p),
    updateCall: (sid, p) => request('POST', `/Calls/${sid}.json`, p),
    sendMessage: (p) => request('POST', '/Messages.json', p),
    listCalls: (p, max) => list('/Calls.json', 'calls', p, max),
    listMessages: (p, max) => list('/Messages.json', 'messages', p, max),
    listRecordings: (p, max) => list('/Recordings.json', 'recordings', p, max),
    recordingMedia: (sid) =>
      fetch(`${root}/Recordings/${sid}.mp3`, { headers: { Authorization: auth } }),
  };
}
