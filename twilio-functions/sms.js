// /sms is retired. Outbound texts go through powerline-api POST /api/sms, which
// checks the agent session, STOP list and quiet hours, and logs delivery status.
exports.handler = function (context, event, callback) {
  const response = new Twilio.Response();
  response.appendHeader('Content-Type', 'application/json');
  response.setStatusCode(410);
  response.setBody({ error: 'moved', message: 'Texts are sent through powerline-api /api/sms.' });
  return callback(null, response);
};
