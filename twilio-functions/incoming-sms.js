// Number messaging webhook: handles STOP opt-outs and logs every inbound text
// to the Airtable CRM (best-effort; logging never blocks the reply).
exports.handler = async function (context, event, callback) {
  const response = new Twilio.twiml.MessagingResponse();
  const raw = String(event.Body || '').trim();
  const body = raw.toLowerCase();
  const optOut = ['stop', 'stopall', 'unsubscribe', 'cancel', 'end', 'quit'].includes(body);

  if (optOut) {
    response.message(
      'You have been opted out and will not receive further PowerLine messages.',
    );
  }

  try {
    const crm = require(Runtime.getFunctions()['airtable'].path);
    if (crm.enabled(context)) {
      await crm.logConversation(context, {
        channel: String(event.From || '').startsWith('whatsapp:') ? 'WhatsApp' : 'SMS',
        direction: 'Inbound',
        phone: String(event.From || '').replace(/^whatsapp:/, ''),
        status: optOut ? 'opted out' : 'received',
        body: raw,
        sid: event.MessageSid || event.SmsSid,
      });
    }
  } catch (err) {
    console.log(`SMS_LOG_ERR ${err && err.name}`);
  }

  callback(null, response);
};
