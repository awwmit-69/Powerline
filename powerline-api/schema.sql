-- PowerLine API schema (Cloudflare D1 / SQLite). Safe to run more than once.
CREATE TABLE IF NOT EXISTS campaigns (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  mode TEXT NOT NULL DEFAULT 'predictive',      -- predictive | power | preview
  route TEXT NOT NULL DEFAULT 'agents',         -- agents | may
  vertical TEXT NOT NULL DEFAULT 'general',
  dial_ratio REAL NOT NULL DEFAULT 2.0,         -- lines per ready agent (adaptive in predictive mode)
  max_ratio REAL NOT NULL DEFAULT 4.0,
  max_abandon_pct REAL NOT NULL DEFAULT 3.0,
  max_lines INTEGER NOT NULL DEFAULT 10,        -- hard cap on simultaneous outbound lines
  max_attempts INTEGER NOT NULL DEFAULT 3,
  retry_minutes INTEGER NOT NULL DEFAULT 120,
  ring_seconds INTEGER NOT NULL DEFAULT 22,
  wrap_seconds INTEGER NOT NULL DEFAULT 10,
  call_hours TEXT NOT NULL DEFAULT '8-21',
  caller_id TEXT,
  consent_source TEXT NOT NULL,                 -- list-level attestation
  consent_date TEXT NOT NULL,
  consent_attested_by TEXT NOT NULL,
  consent_attested_at TEXT NOT NULL,
  sms_no_answer TEXT,                           -- auto-SMS after final no-answer/voicemail (empty = off)
  sms_after_call TEXT,                          -- auto-SMS after an answered call (empty = off)
  status TEXT NOT NULL DEFAULT 'draft',         -- draft | running | paused | stopped | done
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS leads (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  campaign_id TEXT NOT NULL,
  phone TEXT NOT NULL,
  first_name TEXT, last_name TEXT, address TEXT, city TEXT, state TEXT, zip TEXT, tz TEXT,
  extra TEXT,
  status TEXT NOT NULL DEFAULT 'pending',       -- pending | dialing | talking | no_answer | busy | machine | failed | abandoned | done | dnc | booked
  attempts INTEGER NOT NULL DEFAULT 0,
  next_attempt_at INTEGER NOT NULL DEFAULT 0,
  last_call_sid TEXT,
  last_result TEXT,
  disposition TEXT,
  updated_at INTEGER NOT NULL,
  UNIQUE(campaign_id, phone)
);
CREATE INDEX IF NOT EXISTS leads_queue ON leads(campaign_id, status, next_attempt_at, attempts);

CREATE TABLE IF NOT EXISTS calls (
  sid TEXT PRIMARY KEY,
  campaign_id TEXT, lead_id INTEGER,
  direction TEXT, from_num TEXT, to_num TEXT,
  status TEXT, answered_by TEXT, agent_id TEXT, route TEXT,
  abandoned INTEGER NOT NULL DEFAULT 0,
  disposition TEXT,
  created_at INTEGER NOT NULL, answered_at INTEGER, ended_at INTEGER, duration INTEGER
);
CREATE INDEX IF NOT EXISTS calls_campaign ON calls(campaign_id, status);
CREATE INDEX IF NOT EXISTS calls_created ON calls(created_at);

CREATE TABLE IF NOT EXISTS events (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  ts INTEGER NOT NULL,
  kind TEXT NOT NULL,
  call_sid TEXT, campaign_id TEXT, phone TEXT,
  text TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS events_ts ON events(ts);

CREATE TABLE IF NOT EXISTS suppression (
  phone TEXT NOT NULL,
  channel TEXT NOT NULL,                        -- voice | sms | all
  reason TEXT, source TEXT,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (phone, channel)
);

CREATE TABLE IF NOT EXISTS agents (
  id TEXT PRIMARY KEY,
  status TEXT NOT NULL DEFAULT 'offline',       -- offline | ready | on_call | wrap | paused
  campaign_id TEXT,
  current_call_sid TEXT,
  seat_call_sid TEXT,                          -- agent's open seat (conference) leg; NULL = not seated
  wrap_until INTEGER,
  last_seen INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS voicemail_text (
  recording_sid TEXT PRIMARY KEY,
  text TEXT, created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
