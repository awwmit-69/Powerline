# powerline-api

The live backend behind PowerLine's dashboards, call log, texting and
predictive dialer. It is a Cloudflare Worker with a D1 database and one
Durable Object (`Dialer`) per running campaign.

- **Call logs, counts and talk time** come from the Twilio REST API (Calls,
  Messages, Recordings). D1 only keeps what Twilio doesn't: campaign, agent,
  disposition, answered-by and the live feed.
- **Texts** are sent through Twilio (Messaging Service if
  `MESSAGING_SERVICE_SID` is set, otherwise straight from `CALLER_ID`).
  Opt-out words (STOP, STOPALL, UNSUBSCRIBE, CANCEL, END, QUIT, ...) add the
  number to the Do-Not-Contact list. Automatic texts respect quiet hours.
- **Predictive dialer**: campaigns, CSV lead upload, adaptive dial ratio,
  abandon-rate cap, answering machine detection, lead-local calling hours,
  retries, and routing of answered calls to a ready agent seat or to May.

Nothing in this folder holds a secret. All secrets are Worker secrets.

## One-time setup

```bash
cd powerline-api
npm install
npx wrangler login
npx wrangler d1 create powerline          # copy database_id into wrangler.toml
npx wrangler d1 execute powerline --remote --file=schema.sql
```

Secrets (`npx wrangler secret put NAME`):

| Name | Value |
| --- | --- |
| `TWILIO_ACCOUNT_SID` | `AC...` |
| `TWILIO_API_KEY_SID`, `TWILIO_API_KEY_SECRET` | an API key (`SK...`) for REST calls |
| `TWILIO_AUTH_TOKEN` | used only to check Twilio webhook signatures |
| `SESSION_SECRET` | **the same value** as the Twilio Functions `SESSION_SECRET`, so one agent sign-in works for both |
| `CALLER_ID` | your Twilio number, E.164 |
| `FUNCTIONS_BASE` | `https://<service>.twil.io` (May and agent seats live there) |
| `WEBHOOK_KEY` | 32+ random chars; the same value goes in the Functions `WEBHOOK_KEY` |
| `AGENTS` | same list as the Functions `AGENTS` (`agentid:+1...`) |
| `MESSAGING_SERVICE_SID` | optional, `MG...`, A2P 10DLC registered |
| `ELEVENLABS_WEBHOOK_SECRET` | optional, for May's post-call summaries |
| `PUBLIC_BASE` | optional, the Worker's public URL if it sits behind a custom domain |

Deploy:

```bash
npx wrangler deploy
```

Then:

1. Twilio Functions: set `WORKER_URL` (the Worker URL) and `WEBHOOK_KEY`, and
   redeploy. That turns on inbound text storage, missed-call texts,
   voicemail transcripts and agent seats.
2. Your Twilio number's **Messaging** webhook stays on the Functions
   `/incoming-sms`, which forwards to the Worker.
3. GitHub: set the repository variable `POWERLINE_API_URL` to the Worker URL
   so the web build talks to it.

## Endpoints

App API (needs the agent session from Functions `/auth-verify`):
`GET /api/summary`, `/api/feed`, `/api/calls?days=`, `/api/messages?days=`,
`/api/voicemails`; `POST /api/sms`; `POST /api/calls/:sid/hangup`;
`/api/campaigns` (create, read, update, delete; `/leads` upload and list;
`/start`, `/pause`, `/stop`; `/reset-leads` to redial unanswered); `POST /api/agent` (seat heartbeat), `/api/agent/disposition`;
`GET|PUT /api/settings`; `GET|POST|DELETE /api/suppression`.

Twilio webhooks (signature checked): `/twilio/*`. Server hooks from Functions
(`X-PowerLine-Key`): `/hooks/*`.

## Compliance built in

- One consent attestation per campaign at creation (source and date of the
  list), stored with who attested and when. No per-lead consent prompts.
- DNC and opt-outs are checked before every dial and every text.
- Calls only go out inside the lead's local calling hours (default 8 AM to 9 PM).
- Abandoned answered calls get a message naming the business, a callback
  number and press-9 opt-out, and the dialer slows down to stay under the
  campaign's abandon cap (3% max).
- Texts from a number without A2P 10DLC registration are blocked by carriers
  (Twilio error 30034). The app shows that error on the message.

## Tests

```bash
npm test                       # unit + full dialer flow against a D1 shim
npx wrangler dev --local       # run locally
```
