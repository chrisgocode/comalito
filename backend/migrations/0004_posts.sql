-- The home page: meals somebody chose to share, and what people say about meals and public recipes.
-- A post is a meal or a recipe and has its id. Public recipes stay in `publications`.

-- What others get of a shared meal. Stars and notes are never copied here, so no query can send them.
CREATE TABLE meal_posts (
  meal_id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  audience TEXT NOT NULL CHECK (audience IN ('home', 'followers')),
  -- The household it was shared with, also when followers see it. Another household later on doesn't.
  household_id TEXT,
  recipe_id TEXT,
  photo_id TEXT,
  content TEXT NOT NULL,
  shared_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  -- Followers see it only once exactly this content has passed. The household doesn't wait.
  check_id TEXT,
  checked_at INTEGER,
  refusal TEXT,
  hidden_at INTEGER
) STRICT;
CREATE INDEX meal_posts_by_user ON meal_posts (user_id, shared_at);
CREATE INDEX meal_posts_by_photo ON meal_posts (photo_id) WHERE photo_id IS NOT NULL;
CREATE INDEX meal_posts_waiting ON meal_posts (updated_at) WHERE check_id IS NOT NULL;

-- `household_id` on a like or reply: said while only that household could see the post, so nobody else ever sees it.
CREATE TABLE likes (
  post_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  household_id TEXT,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (post_id, user_id)
) STRICT, WITHOUT ROWID;
CREATE INDEX likes_by_user ON likes (user_id);

CREATE TABLE replies (
  id TEXT PRIMARY KEY,
  post_id TEXT NOT NULL,
  -- Whose post it is. They can remove replies too.
  post_user_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  household_id TEXT,
  -- The reply this one answers. Answers to an answer belong to the same first reply.
  answers_id TEXT,
  text TEXT NOT NULL,
  photo_id TEXT,
  crop TEXT,
  created_at INTEGER NOT NULL,
  hidden_at INTEGER
) STRICT;
CREATE INDEX replies_by_post ON replies (post_id, created_at);
CREATE INDEX replies_by_user ON replies (user_id);
CREATE INDEX replies_by_post_user ON replies (post_user_id);
CREATE INDEX replies_by_photo ON replies (photo_id) WHERE photo_id IS NOT NULL;

-- Reports of a meal or a reply. Those of recipes and people stay in `reports`.
CREATE TABLE post_reports (
  subject_id TEXT NOT NULL,
  reporter_id TEXT NOT NULL,
  subject_user_id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('meal', 'reply')),
  reason TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  resolved_at INTEGER,
  PRIMARY KEY (subject_id, reporter_id)
) STRICT, WITHOUT ROWID;

-- When a recipe first became public. Publishing changes doesn't move it up the page again.
ALTER TABLE publications ADD COLUMN shared_at INTEGER;
UPDATE publications SET shared_at = live_at WHERE live_at IS NOT NULL;
CREATE INDEX publications_by_share ON publications (user_id, shared_at) WHERE shared_at IS NOT NULL;
