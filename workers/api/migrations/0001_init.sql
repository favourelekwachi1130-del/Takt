-- Takt shared meeting store. Applied to D1 database takt-meetings.
-- Ownership is the signed-in user. Cloud sync stays off until that person turns it on.

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS schema_migrations (
  id TEXT PRIMARY KEY,
  applied_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  apple_sub TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL,
  cloud_sync_enabled INTEGER NOT NULL DEFAULT 0,
  cloud_sync_enabled_at TEXT
);

CREATE TABLE IF NOT EXISTS meetings (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL,
  title TEXT NOT NULL,
  started_at TEXT NOT NULL,
  ended_at TEXT,
  source TEXT,
  consent_granted_at TEXT,
  speaker_sense TEXT,
  interpretation_json TEXT,
  sound_events_json TEXT,
  audio_object_key TEXT,
  audio_content_type TEXT,
  audio_bytes INTEGER,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  FOREIGN KEY (owner_id) REFERENCES users(id)
);

CREATE INDEX IF NOT EXISTS meetings_owner_updated
  ON meetings (owner_id, updated_at);

CREATE TABLE IF NOT EXISTS speakers (
  meeting_id TEXT NOT NULL,
  owner_id TEXT NOT NULL,
  speaker_index INTEGER NOT NULL,
  display_name TEXT,
  PRIMARY KEY (meeting_id, speaker_index),
  FOREIGN KEY (meeting_id) REFERENCES meetings(id),
  FOREIGN KEY (owner_id) REFERENCES users(id)
);

CREATE TABLE IF NOT EXISTS transcript_lines (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL,
  owner_id TEXT NOT NULL,
  spoken_at TEXT,
  spoken_until TEXT,
  text TEXT NOT NULL,
  is_final INTEGER NOT NULL DEFAULT 1,
  language TEXT,
  speaker_index INTEGER,
  speaker_label TEXT,
  turn_index INTEGER NOT NULL DEFAULT 0,
  overlap INTEGER NOT NULL DEFAULT 0,
  sort_index INTEGER NOT NULL,
  FOREIGN KEY (meeting_id) REFERENCES meetings(id),
  FOREIGN KEY (owner_id) REFERENCES users(id)
);

CREATE INDEX IF NOT EXISTS transcript_lines_meeting
  ON transcript_lines (meeting_id, sort_index);

CREATE TABLE IF NOT EXISTS recap_notes (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL,
  owner_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  body TEXT NOT NULL,
  source_id TEXT,
  source_label TEXT,
  created_at TEXT NOT NULL,
  FOREIGN KEY (meeting_id) REFERENCES meetings(id),
  FOREIGN KEY (owner_id) REFERENCES users(id)
);

CREATE INDEX IF NOT EXISTS recap_notes_meeting
  ON recap_notes (meeting_id, kind);

INSERT OR IGNORE INTO schema_migrations (id, applied_at)
VALUES ('0001_init', datetime('now'));
