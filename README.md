# Powerline

Powerline is AZD Global's cross-platform communications workspace. This
repository currently ships a deterministic product preview for web and Windows.

## Current status

- **Live calling** through Twilio Voice in the browser (agent ID + PIN sign-in).
- **Live dashboards**: Home, Calls, Analytics, Messages and Voicemail read real
  call and text data from Twilio through the `powerline-api` Worker. There is
  no sample data. When the Worker is not configured, each screen says so.
- **Texting**: two-way SMS, automatic texts (missed call, no answer, after
  call), STOP handling and a Do-Not-Contact list.
- **Predictive dialer**: campaigns, CSV homeowner list upload, predictive or
  power dialing, answering machine detection, abandon-rate cap, calling hours,
  retries, and answered calls routed to an agent or to May.
- **May**, the voice assistant (ElevenLabs), answers missed inbound calls and
  can work campaigns. She doesn't announce that she's automated, and she
  answers honestly if someone asks.
- Native Android/iOS calling is not implemented; use the web app.

## Run locally

Install the current stable Flutter SDK, then:

```bash
cd flutter_app
flutter pub get
flutter run
```

Run the quality gate with:

```bash
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test
```

## Builds

Every pull request must pass formatting, analysis, and tests before web and
Windows builds run. Pushes to `main` also deploy the web preview to GitHub
Pages. Windows ZIPs are retained as workflow artifacts; tagged releases are
published deliberately rather than overwritten by every commit.

## Fonts

Manrope and JetBrains Mono are committed in `flutter_app/assets/fonts` for
reproducible builds. Their Open Font License texts are in
`flutter_app/assets/licenses`.

## Live setup

Three pieces work together:

1. `twilio-functions/`: sign-in, browser voice tokens, inbound routing, May.
   See `twilio-functions/ENVIRONMENT.md`.
2. `powerline-api/`: live data, texting and the predictive dialer. See
   `powerline-api/README.md`.
3. `flutter_app/`: the web app. Build settings (non-secret):

```bash
flutter build web --release --base-href /Powerline/ \
  --dart-define=POWERLINE_VOICE_TOKEN_URL=https://<service>.twil.io/voice-token \
  --dart-define=POWERLINE_CALLER_ID=+1XXXXXXXXXX \
  --dart-define=POWERLINE_API_URL=https://<worker>.workers.dev
```

The GitHub workflow reads these from repository variables of the same names.
Never put Twilio auth tokens, API secrets or provider credentials in Dart
defines or browser code. Do not use PowerLine for 911.
