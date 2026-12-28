-- People who eat together share a week, a grocery list and a cookbook. See docs/household.md.
-- `households.seq` numbers what they share, the way `users.seq` numbers what is one person's own.
-- Shared groceries and planned meals are ordinary `entries` whose `user_id` is the household's id.

CREATE TABLE households (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  table_size INTEGER,
  -- The only one who can remove people. Passes on when they leave.
  started_by TEXT NOT NULL,
  seq INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  closed_at INTEGER
) STRICT;

CREATE TABLE household_members (
  household_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  -- What they are called at home. Kept after they leave, for the changes they made, and erased with their account.
  name TEXT,
  shows_plates INTEGER NOT NULL DEFAULT 1,
  joined_at INTEGER NOT NULL,
  left_at INTEGER,
  seq INTEGER NOT NULL,
  PRIMARY KEY (household_id, user_id)
) STRICT, WITHOUT ROWID;
CREATE UNIQUE INDEX household_members_once ON household_members (user_id) WHERE left_at IS NULL;
CREATE INDEX household_members_by_user ON household_members (user_id, joined_at);
CREATE INDEX household_members_by_seq ON household_members (household_id, seq);

CREATE TABLE household_invites (
  id TEXT PRIMARY KEY,
  household_id TEXT NOT NULL,
  invited_by TEXT NOT NULL,
  token_hash TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  used_by TEXT,
  used_at INTEGER,
  cancelled_at INTEGER
) STRICT;
CREATE INDEX household_invites_by_household ON household_invites (household_id);

-- The cookbook. A recipe stays its owner's; this lets the others see and change it.
CREATE TABLE household_recipes (
  household_id TEXT NOT NULL,
  recipe_id TEXT NOT NULL,
  removed_at INTEGER,
  -- The copy that took its place when its owner left.
  replaced_by TEXT,
  seq INTEGER NOT NULL,
  PRIMARY KEY (household_id, recipe_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX household_recipes_by_seq ON household_recipes (household_id, seq);
CREATE INDEX household_recipes_by_recipe ON household_recipes (recipe_id);

-- The versions the others may see: the one that was current when a recipe was put in, and those saved since.
CREATE TABLE household_versions (
  household_id TEXT NOT NULL,
  version_id TEXT NOT NULL,
  recipe_id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  PRIMARY KEY (household_id, version_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX household_versions_by_seq ON household_versions (household_id, seq);
CREATE INDEX household_versions_by_recipe ON household_versions (household_id, recipe_id);

-- What the others see of somebody's meal. Stars and notes have no column here, so no query can send them.
CREATE TABLE household_plates (
  household_id TEXT NOT NULL,
  meal_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  recipe_id TEXT NOT NULL,
  photo_id TEXT,
  crop TEXT,
  title TEXT NOT NULL,
  cooked_at INTEGER NOT NULL,
  removed_at INTEGER,
  seq INTEGER NOT NULL,
  PRIMARY KEY (household_id, meal_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX household_plates_by_seq ON household_plates (household_id, seq);
CREATE INDEX household_plates_by_user ON household_plates (user_id);

-- Which copy was made of what while somebody leaves. Filled and emptied inside that one transaction.
CREATE TABLE household_copies (
  move_id TEXT NOT NULL,
  source_id TEXT NOT NULL,
  copy_id TEXT NOT NULL,
  -- For a version: the recipe copy it belongs to. For a recipe: nothing.
  recipe_id TEXT,
  user_id TEXT NOT NULL,
  position INTEGER NOT NULL,
  PRIMARY KEY (move_id, source_id)
) STRICT, WITHOUT ROWID;

-- Who saved it, when that wasn't the recipe's owner.
ALTER TABLE recipe_versions ADD COLUMN author_id TEXT;
-- The recipe at home it was copied from when somebody left, so phones can move meals over to it.
ALTER TABLE recipes ADD COLUMN copied_from TEXT;
