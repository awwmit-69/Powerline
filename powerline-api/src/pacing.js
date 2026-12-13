// Predictive pacing. Pure functions so they can be tested without Twilio.

// How many new calls to launch this tick.
export function linesToDial({ mode, route, readyAgents, ratio, inFlight, talking, maxLines }) {
  const cap = Math.max(0, maxLines - inFlight - (route === 'may' ? talking : 0));
  if (route === 'may') return cap; // May takes every answered call
  if (mode === 'preview') return 0; // agent clicks to dial
  if (readyAgents <= 0) return 0;
  const perAgent = mode === 'power' ? Math.max(1, Math.round(ratio)) : ratio;
  const want = Math.floor(readyAgents * perAgent) - inFlight;
  return Math.max(0, Math.min(cap, want));
}

// Abandon rate in percent: answered by a person but no agent was free.
export function abandonRate(humanAnswered, abandoned) {
  if (!humanAnswered) return 0;
  return (abandoned / humanAnswered) * 100;
}

// Adjusts the dial ratio after each tick in predictive mode.
// Backs off fast when abandons run over the cap, creeps up slowly when agents sit idle.
export function adjustRatio({ ratio, maxRatio, maxAbandonPct, rate, sample, idleAgents }) {
  if (sample < 20) return Math.min(ratio, 2.0); // not enough data: stay modest
  if (rate > maxAbandonPct) return Math.max(1.0, round(ratio - 0.3));
  if (rate < maxAbandonPct * 0.5 && idleAgents > 0) return Math.min(maxRatio, round(ratio + 0.1));
  return ratio;
}

const round = (n) => Math.round(n * 100) / 100;
