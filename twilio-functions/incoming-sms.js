// PROTECTED function /incoming-sms — Messaging webhook of the PowerLine number.
// Hands every inbound text to powerline-api (inbox, live feed, STOP/START list).
// Twilio itself answers STOP/START/HELP with the carrier-required replies, so this
// function sends no reply of its own (that would double the STOP confirmation).

exports.handler = async function (context, event, callback) {
  const empty = new Twilio.twiml.MessagingResponse();
  const { hookKey } = require(Runtime.getFunctions()['session'].path);
  const worker = String(context.WORKER_URL || '').replace(/\/$/, '');
  const key = hookKey(context);
  if (!worker || !key) {
    console.log('SMS_IN no WORKER_URL or SESSION_SECRET, message not stored');
    return callback(null, empty);
  }
  try {
    const r = await fetch(`${worker}/hooks/sms-inbound`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-PowerLine-Key': key },
      body: JSON.stringify({
        sid: event.MessageSid, from: event.From, to: event.To, body: event.Body, numMedia: event.NumMedia,
        optOutType: event.OptOutType,
      }),
    });
    if (!r.ok) console.log(`SMS_IN hook status=${r.status}`);
  } catch (err) {
    console.log(`SMS_IN hook error=${err.message}`);
  }
  return callback(null, empty);
};
