-- NL Lens relay. What the server remembers: which phones are genuine, and how
-- much each one used today. Never a screenshot, a question or an answer.

CREATE TABLE IF NOT EXISTS devices (
  id          TEXT PRIMARY KEY,             -- base64url SHA-256 of the phone's public key
  public_key  TEXT NOT NULL,                -- base64url, uncompressed P-256 point
  source      INTEGER,                      -- how it was installed, as Apple reports it (NULL: older iOS)
  plan        TEXT NOT NULL DEFAULT 'free', -- 'free', or 'owner' for no limits
  blocked     INTEGER NOT NULL DEFAULT 0,
  created_on  TEXT NOT NULL,                -- UTC day
  seen_on     TEXT NOT NULL                 -- UTC day, so it is written once a day at most
);

CREATE INDEX IF NOT EXISTS devices_created ON devices (created_on);
CREATE INDEX IF NOT EXISTS devices_seen ON devices (seen_on);

CREATE TABLE IF NOT EXISTS usage (
  device      TEXT NOT NULL,                -- a device id, or 'all' for everyone together
  day         TEXT NOT NULL,                -- UTC, YYYY-MM-DD
  requests    INTEGER NOT NULL DEFAULT 0,
  searches    INTEGER NOT NULL DEFAULT 0,
  cost        INTEGER NOT NULL DEFAULT 0,   -- millionths of a dollar
  PRIMARY KEY (device, day)
);

-- Models Nebius retired, and the successor found for each.
CREATE TABLE IF NOT EXISTS swaps (
  model       TEXT PRIMARY KEY,
  successor   TEXT NOT NULL,
  found_on    TEXT NOT NULL
);
