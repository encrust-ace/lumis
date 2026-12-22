-- Lumis (uk.encrustace.lumis) Local-First SQLite Registry Schema
-- Version: 1
-- No internet or Home Assistant connection required at startup.

PRAGMA foreign_keys = ON;
PRAGMA journal_mode = WAL;

CREATE TABLE IF NOT EXISTS schema_meta (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

INSERT OR IGNORE INTO schema_meta (key, value) VALUES ('schema_version', '1');

CREATE TABLE IF NOT EXISTS rooms (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
);

CREATE TABLE IF NOT EXISTS devices (
  id                TEXT PRIMARY KEY,
  name              TEXT NOT NULL,
  room_id           TEXT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
  protocol          TEXT NOT NULL CHECK (protocol IN ('wled', 'wiz', 'esphome', 'mock')),
  host              TEXT NOT NULL,
  port              INTEGER,
  mac_address       TEXT,
  mdns_name         TEXT,
  ha_entity_id      TEXT,
  streaming_enabled INTEGER NOT NULL DEFAULT 0,
  -- JSON-encoded DeviceCapabilities
  capabilities_json TEXT NOT NULL,
  -- Cached reachability status
  reachability      TEXT NOT NULL DEFAULT 'unknown'
                    CHECK (reachability IN ('unknown', 'reachable', 'lanOnly', 'timeout', 'offline')),
  last_rtt_ms       INTEGER,
  last_seen_at      INTEGER,
  created_at        INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
  updated_at        INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
);

CREATE INDEX IF NOT EXISTS idx_devices_room_id ON devices(room_id);
CREATE INDEX IF NOT EXISTS idx_devices_protocol ON devices(protocol);

CREATE TABLE IF NOT EXISTS device_state (
  device_id          TEXT PRIMARY KEY REFERENCES devices(id) ON DELETE CASCADE,
  is_on              INTEGER NOT NULL DEFAULT 0,
  brightness         INTEGER NOT NULL DEFAULT 200 CHECK (brightness BETWEEN 0 AND 255),
  color_r            INTEGER NOT NULL DEFAULT 255 CHECK (color_r BETWEEN 0 AND 255),
  color_g            INTEGER NOT NULL DEFAULT 198 CHECK (color_g BETWEEN 0 AND 255),
  color_b            INTEGER NOT NULL DEFAULT 138 CHECK (color_b BETWEEN 0 AND 255),
  color_temp_kelvin  INTEGER NOT NULL DEFAULT 3000,
  preset_id          INTEGER,
  effect_id          INTEGER,
  updated_at         INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
);

CREATE TABLE IF NOT EXISTS scenes (
  id                TEXT PRIMARY KEY,
  name              TEXT NOT NULL,
  room_id           TEXT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
  color_r           INTEGER NOT NULL CHECK (color_r BETWEEN 0 AND 255),
  color_g           INTEGER NOT NULL CHECK (color_g BETWEEN 0 AND 255),
  color_b           INTEGER NOT NULL CHECK (color_b BETWEEN 0 AND 255),
  brightness        INTEGER NOT NULL DEFAULT 200 CHECK (brightness BETWEEN 0 AND 255),
  color_temp_kelvin INTEGER NOT NULL DEFAULT 3000,
  effect_mode       TEXT NOT NULL DEFAULT 'off'
);

CREATE INDEX IF NOT EXISTS idx_scenes_room_id ON scenes(room_id);

CREATE TABLE IF NOT EXISTS stream_telemetry (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  captured_at     INTEGER NOT NULL,
  target_fps      INTEGER NOT NULL,
  actual_fps      REAL NOT NULL,
  packets_per_sec REAL NOT NULL,
  dropped_frames  INTEGER NOT NULL DEFAULT 0,
  active_effect   TEXT NOT NULL
);
