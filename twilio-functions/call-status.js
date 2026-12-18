// PROTECTED function /call-status — Twilio call status callback.
// Wired as statusCallback on outbound <Number> legs and AI calls when Airtable
// logging is on. Logs the finished call (duration, outcome, recording) to the CRM.
// Always answers 200 with empty TwiML, even when logging fails.

exports.handler = async function (context, event, callback) {
  const crm = require(Runtime.getFunctions()['airtable'].path);
  const twiml = new Twilio.twiml.VoiceResponse();
  const status = String(event.CallStatus || event.DialCallStatus || '');
  const final = ['completed', 'busy', 'no-answer', 'failed', 'canceled'].includes(status);

  if (final && crm.enabled(context)) {
    const party = crm.callParty(context, event.From, event.To);
    const isAi = String(event.ai || '') === '1';
    await crm.logConversation(context, {
      channel: 'Call',
      direction: party.direction,
      phone: party.phone,
      agent: isAi ? 'Maya (AI)' : event.agent || party.agent,
      duration: event.CallDuration || event.DialCallDuration,
      status,
      recordingUrl: event.RecordingUrl,
      sid: event.CallSid,
    });
  }
  console.log(`CALL_STATUS sid=${event.CallSid} status=${status}`);
  return callback(null, twiml);
};
