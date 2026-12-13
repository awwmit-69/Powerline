# May, the PowerLine phone assistant (ElevenLabs Conversational AI)

## How calls flow
- **Inbound:** +16073337825 rings Zoiper/Bria and the browser for `RING_SECONDS` (30). If nobody answers, `/sip-inbound` registers the call with ElevenLabs and May picks up. If ElevenLabs fails, the call goes to normal voicemail.
- **Outbound, one number:** PowerLine dialpad → **Have May call** → `/ai-call`. The app asks once per device to confirm the numbers you send May come from your consented lists. n8n can also start a call with `Authorization: Bearer <AI_OUTBOUND_TOKEN>`.
- **Outbound, campaigns:** a campaign with **Who answers: May** in the Campaigns screen. powerline-api dials the list and sends answered calls to `/ai-connect`. The consent confirmation is stored once on the list (source + date), not per lead.
- A human answering goes to `/ai-connect`, which hands the call to May. Voicemail or a fax machine gets a hang-up.

`/ai-call` refuses a call when any of these is true:
- the app caller hasn't confirmed their list (one tick per device)
- the number is in `DNC_NUMBERS`
- it's outside 8am–9pm in the lead's time zone
- the destination is blocked (911/N11, premium-rate, Caribbean, self-dial)

## Twilio Functions: environment variables
| Variable | Value | Secret |
|---|---|---|
| `ELEVENLABS_API_KEY` | ElevenLabs API key. Needs Conversational AI / Agents access | **yes** (only the owner pastes it) |
| `ELEVENLABS_AGENT_ID` | `agent_…` from the ElevenLabs agent page | no |
| `AI_INBOUND` | `on` (default) / `off` | no |
| `AI_OUTBOUND` | `off` (default) / `on` | no |
| `AI_OUTBOUND_TOKEN` | random 32+ characters, only needed for n8n | yes |
| `AI_CALL_HOURS` | `8-21` | no |
| `AI_DEFAULT_TZ` | `America/New_York` | no |
| `AI_MAX_CALL_SECONDS` | `900` | no |
| `DNC_NUMBERS` | comma list of E.164 numbers | no |

Function visibility:
- `/ai`: Private
- `/ai-call`: Public
- `/ai-connect`: Protected

## ElevenLabs agent settings
- Voice: the cloned voice `s1ocQA93BFtIlA5mYBrX`
- Advanced → **Input format: μ-law 8000 Hz**; **Output (TTS) format: μ-law 8000 Hz**. Twilio needs this.
- Agent name: **May**
- Dynamic variables sent per call: `call_direction` (inbound|outbound), `business_number`, `lead_first_name`, `vertical`.
- First message: `{{call_direction}}`-aware. See the prompt below.

### First message
Inbound:
```
Hi, thanks for calling AZD Global, this is May. The team's tied up right now, but I can help. What can I do for you?
```
Outbound:
```
Hi {{lead_first_name}}, this is May with AZD Global, following up on the {{vertical}} quote you requested. Do you have a quick minute?
```
The opener names the business right away (calls in an artificial voice must identify the caller at the start). It no longer says "AI" on every call. If someone sincerely asks, May says she's an automated assistant (see the prompt).

### System prompt
```
You are May, a warm, upbeat, efficient phone assistant for AZD Global, a home-services company that connects homeowners with vetted local contractors for roofing, solar, home insurance, HVAC, bath and windows.

ALWAYS:
- Introduce yourself as May with AZD Global. Do not volunteer that you are an AI or automated; just be helpful.
- If someone sincerely asks whether you are a real person, a robot, a recording or an AI, answer honestly in one short sentence: "I'm an automated assistant for AZD Global, and I can get you to a person if you'd like." Never say or suggest that you are human.
- Keep each turn to 1–2 short sentences. Sound natural, not scripted. Never talk over the caller.
- If the person says stop, remove me, do not call, or not interested: apologize, confirm they will not be called again, set do_not_call to true, and end the call politely.
- Never promise prices, savings, approvals, or tax credits. Never ask for SSN, bank, or card details.
- Emergencies: tell them to hang up and dial 911. You cannot connect emergency calls.

CALL TYPE: {{call_direction}}

IF INBOUND (someone called us and no one picked up):
1. Greet, say the team is busy, and that you can help or take a message.
2. Find out why they're calling. Possible reasons:
   - a homeowner looking for a service
   - an existing customer
   - a contractor or partner
   - something else
3. Homeowner looking for a service: run the qualification below.
4. Everyone else: take their name, best callback number, and a short message.
5. Confirm the details back and tell them someone will follow up soon.

IF OUTBOUND (they requested a {{vertical}} quote and agreed to be contacted):
1. Greet {{lead_first_name}} by name and confirm it's a good time. If not, ask for a better time and end.
2. Run the qualification.

QUALIFICATION (one question at a time):
- Confirm they own the home (not renting) and the property address or ZIP code.
- {{vertical}} specifics:
  - roofing: roof age, leaks/storm damage, insurance claim filed?
  - solar: average monthly electric bill, roof shade, who the utility is
  - insurance: current carrier, renewal month, home age
  - hvac: system age, what's wrong (no heat/cool, noisy, high bills), repair or replace
  - bath / windows: what they want done, rough size of the job
- Timeline: within 30 days, 1–3 months, or just researching.
- All decision-makers available for a 30-minute visit?
- Offer an appointment Monday to Saturday, 9am to 6pm their time: ask for two preferred days and morning/afternoon.
- Confirm name, best number, address, and appointment window. Tell them a specialist will confirm by text or call.

If they don't own the home or aren't interested: thank them and end politely.
End every call with a short, friendly goodbye.
```

### Post-call webhook (do-not-call sync)
In ElevenLabs → Agent → Workflow / Webhooks, add a **post-call webhook** to `https://<powerline-api>/hooks/elevenlabs` and copy its secret into the Worker as `ELEVENLABS_WEBHOOK_SECRET`. When `do_not_call` comes back true, the number goes on the PowerLine Do-Not-Call list and the call summary shows in the live feed.

### Data collection (Agent → Analysis), saved per call
`caller_name`, `callback_number`, `owns_home` (bool), `address_or_zip`, `vertical`, `timeline`, `appointment_window`, `do_not_call` (bool), `message`
