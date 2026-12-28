-- Every synced row has `seq`, taken from its owner's counter in the same batch as the write.
-- Phones ask for rows with a higher number than the last one they saw.

CREATE TABLE users (
  id TEXT PRIMARY KEY,
  apple_sub TEXT NOT NULL UNIQUE,
  name TEXT,
  handle TEXT UNIQUE COLLATE NOCASE,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'deleting')),
  seq INTEGER NOT NULL DEFAULT 0,
  apple_refresh_token TEXT,
  created_at INTEGER NOT NULL,
  deleting_at INTEGER
) STRICT;
CREATE INDEX users_deleting ON users (deleting_at) WHERE deleting_at IS NOT NULL;

CREATE TABLE sessions (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL
) STRICT;
CREATE INDEX sessions_by_user ON sessions (user_id);
CREATE INDEX sessions_by_use ON sessions (last_used_at);

-- The first statement of every sync write inserts here. A repeated change fails the whole batch,
-- and a NULL user (the account is being deleted) fails it too.
CREATE TABLE applied_changes (
  user_id TEXT NOT NULL,
  change_id TEXT NOT NULL,
  PRIMARY KEY (user_id, change_id)
) STRICT, WITHOUT ROWID;

CREATE TABLE recipes (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  version_id TEXT NOT NULL,
  forked_recipe_id TEXT,
  forked_version_id TEXT,
  forked_user_id TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  seq INTEGER NOT NULL
) STRICT;
CREATE INDEX recipes_by_seq ON recipes (user_id, seq);
CREATE INDEX recipes_by_fork ON recipes (forked_user_id) WHERE forked_user_id IS NOT NULL;
CREATE INDEX recipes_deleted ON recipes (deleted_at) WHERE deleted_at IS NOT NULL;

CREATE TABLE recipe_versions (
  id TEXT PRIMARY KEY,
  recipe_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  parent_id TEXT,
  schema INTEGER NOT NULL,
  content TEXT NOT NULL,
  reason TEXT,
  created_at INTEGER NOT NULL,
  seq INTEGER NOT NULL
) STRICT;
CREATE INDEX recipe_versions_by_seq ON recipe_versions (user_id, seq);
CREATE INDEX recipe_versions_by_recipe ON recipe_versions (recipe_id);

CREATE TABLE meals (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  photo_id TEXT,
  schema INTEGER NOT NULL,
  content TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER,
  seq INTEGER NOT NULL
) STRICT;
CREATE INDEX meals_by_seq ON meals (user_id, seq);
CREATE INDEX meals_by_photo ON meals (photo_id) WHERE photo_id IS NOT NULL;

CREATE TABLE photos (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  has_large INTEGER NOT NULL DEFAULT 0,
  has_small INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  -- When the daily cleanup first found nothing using it.
  unused_since INTEGER,
  seq INTEGER NOT NULL
) STRICT;
CREATE INDEX photos_by_seq ON photos (user_id, seq);
CREATE INDEX photos_unused ON photos (unused_since) WHERE unused_since IS NOT NULL;

-- What other people can see. `live_*` has passed the check; `pending_*` is waiting for it.
CREATE TABLE publications (
  recipe_id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('checking', 'public', 'refused', 'private')),
  refusal TEXT,
  live_version_id TEXT,
  live_changes TEXT,
  live_photo_id TEXT,
  live_crop TEXT,
  live_at INTEGER,
  pending_id TEXT,
  pending_version_id TEXT,
  pending_changes TEXT,
  pending_photo_id TEXT,
  pending_crop TEXT,
  hidden_at INTEGER,
  updated_at INTEGER NOT NULL,
  seq INTEGER NOT NULL
) STRICT;
CREATE INDEX publications_by_seq ON publications (user_id, seq);
CREATE INDEX publications_feed ON publications (user_id, live_at) WHERE live_at IS NOT NULL;
CREATE INDEX publications_waiting ON publications (updated_at) WHERE pending_id IS NOT NULL;
CREATE INDEX publications_by_live_photo ON publications (live_photo_id) WHERE live_photo_id IS NOT NULL;
CREATE INDEX publications_by_pending_photo ON publications (pending_photo_id) WHERE pending_photo_id IS NOT NULL;

CREATE TABLE follows (
  user_id TEXT NOT NULL,
  followed_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, followed_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX follows_by_followed ON follows (followed_id);

CREATE TABLE blocks (
  user_id TEXT NOT NULL,
  blocked_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, blocked_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX blocks_by_blocked ON blocks (blocked_id);

CREATE TABLE reports (
  id TEXT PRIMARY KEY,
  reporter_id TEXT NOT NULL,
  subject_user_id TEXT NOT NULL,
  recipe_id TEXT,
  reason TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  resolved_at INTEGER
) STRICT;
CREATE UNIQUE INDEX reports_once ON reports (reporter_id, subject_user_id, IFNULL(recipe_id, ''));
CREATE INDEX reports_open ON reports (recipe_id) WHERE resolved_at IS NULL;

-- `user_id` is '*' for the whole service.
CREATE TABLE draft_usage (
  day TEXT NOT NULL,
  user_id TEXT NOT NULL,
  count INTEGER NOT NULL,
  PRIMARY KEY (day, user_id)
) STRICT, WITHOUT ROWID;
