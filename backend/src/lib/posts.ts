import { homeOf } from './household'
import { IS_PUBLIC, notBlocked } from './visibility'

/**
 * The SQL behind the home page. `?1` is always the person who is looking.
 * Every read and every like or reply goes through `SEES_MEAL` and `SEES_RECIPE`, so there is one answer to who sees what.
 */

const isHomeOfAuthor = `p.household_id = ${homeOf('?1')} AND p.household_id = ${homeOf('p.user_id')}`

/** For a row `p` of `meal_posts` and its author `u`. */
const SEES_MEAL = `u.status = 'active' AND ${notBlocked('?1', 'p.user_id')} AND (
  (p.user_id = ?1 AND (p.hidden_at IS NULL OR EXISTS (
    SELECT 1 FROM meals WHERE meals.id = p.meal_id AND meals.content ->> '$.audience' IN ('home', 'followers'))))
  OR (p.hidden_at IS NULL AND ((${isHomeOfAuthor})
      OR (p.audience = 'followers' AND p.checked_at IS NOT NULL
          AND EXISTS (SELECT 1 FROM follows WHERE follows.user_id = ?1 AND follows.followed_id = p.user_id)))))`

/** For a row `p` of `publications` and its author `u`. */
const SEES_RECIPE = `${IS_PUBLIC} AND ${notBlocked('?1', 'p.user_id')}`

/** Whose posts are on somebody's page: their own, those of people they follow and of people at home. */
export const ON_MY_PAGE = `p.user_id IN (
  SELECT ?1 UNION ALL SELECT followed_id FROM follows WHERE user_id = ?1
  UNION ALL SELECT user_id FROM household_members WHERE left_at IS NULL AND household_id = ${homeOf('?1')})`

/** For a like or reply `row`: hides people the reader or the author blocked, and what was only said at home. */
const said = (row: string, author: string) => `
  EXISTS (SELECT 1 FROM users WHERE users.id = ${row}.user_id AND users.status = 'active')
  AND ${notBlocked('?1', `${row}.user_id`)} AND ${notBlocked(author, `${row}.user_id`)}
  AND (${row}.household_id IS NULL OR ${row}.user_id = ?1 OR ${row}.household_id = ${homeOf('?1')})`

const seesReply = (r: string) =>
  `${said(r, `${r}.post_user_id`)} AND (${r}.hidden_at IS NULL OR ${r}.user_id = ?1)`
/** An answer goes with the reply it answers. */
const REPLIES_OF = (post: string) => `
  FROM replies r WHERE r.post_id = ${post} AND ${seesReply('r')}
    AND (r.answers_id IS NULL OR EXISTS (
      SELECT 1 FROM replies a WHERE a.id = r.answers_id AND ${seesReply('a')}))`

/** What the reader calls somebody: their name at home, or the public one. */
const nameOf = (user: string) => `COALESCE(
  (SELECT m.name FROM household_members m WHERE m.user_id = ${user} AND m.household_id = ${homeOf('?1')}),
  (SELECT name FROM users WHERE users.id = ${user}))`

/** The posts the reader may see that match `condition`, which can use `p`, and `id` for the post's own id. */
export const selectPosts = (condition: (id: string) => string) => `
  WITH posts AS (
    SELECT 'meal' AS kind, p.meal_id AS id, p.user_id, p.shared_at, p.audience, p.household_id, p.recipe_id, p.photo_id,
           p.content -> '$.crop' AS crop, p.content ->> '$.title' AS title, p.content ->> '$.caption' AS caption,
           p.content ->> '$.rim' AS rim, p.content ->> '$.cookedAt' AS cooked_at,
           NULL AS servings, NULL AS ingredients,
           CASE WHEN p.user_id = ?1 THEN ${MEAL_STATE} END AS state, p.refusal
    FROM meal_posts p JOIN users u ON u.id = p.user_id
    WHERE ${condition('p.meal_id')} AND ${SEES_MEAL}
    UNION ALL
    SELECT 'recipe', p.recipe_id, p.user_id, p.shared_at, 'followers', NULL, p.recipe_id, p.live_photo_id,
           p.live_crop, v.content ->> '$.title', NULL, v.content ->> '$.rim', NULL,
           v.content ->> '$.servings', json_array_length(v.content, '$.ingredients'), NULL, NULL
    FROM publications p JOIN users u ON u.id = p.user_id JOIN recipe_versions v ON v.id = p.live_version_id
    WHERE ${condition('p.recipe_id')} AND ${SEES_RECIPE}
  )
  SELECT posts.*, ${nameOf('posts.user_id')} AS author_name,
    (SELECT handle FROM users WHERE users.id = posts.user_id) AS author_handle,
    EXISTS (SELECT 1 FROM follows WHERE follows.user_id = ?1 AND follows.followed_id = posts.user_id) AS following,
    EXISTS (SELECT 1 FROM recipes c WHERE posts.user_id <> ?1 AND c.id = posts.recipe_id
              AND (c.user_id = ?1 OR (c.user_id = posts.user_id AND c.forked_user_id = ?1))) AS is_my_recipe,
    EXISTS (SELECT 1 FROM likes WHERE likes.post_id = posts.id AND likes.user_id = ?1) AS liked,
    (SELECT COUNT(*) ${REPLIES_OF('posts.id')}) AS replies
  FROM posts`

/** What the author is told about a meal `p`. */
export const MEAL_STATE = `CASE
  WHEN p.hidden_at IS NOT NULL THEN 'hidden' WHEN p.refusal IS NOT NULL THEN 'refused'
  WHEN p.check_id IS NOT NULL THEN 'checking' WHEN p.audience = 'followers' THEN 'followers' ELSE 'home' END`

export type PostRow = {
  kind: 'meal' | 'recipe'
  id: string
  user_id: string
  shared_at: number
  audience: 'home' | 'followers'
  household_id: string | null
  recipe_id: string | null
  photo_id: string | null
  crop: string | null
  title: string
  caption: string | null
  rim: string
  cooked_at: number | null
  servings: number | null
  ingredients: number | null
  state: string | null
  refusal: string | null
  author_name: string | null
  author_handle: string | null
  following: number
  is_my_recipe: number
  liked: number
  replies: number
}

export function toPost(row: PostRow) {
  return {
    id: row.id,
    kind: row.kind,
    author: {
      id: row.user_id,
      name: row.author_name,
      handle: row.author_handle,
      following: row.following === 1,
    },
    sharedAt: row.shared_at,
    title: row.title,
    caption: row.caption || null,
    photoId: row.photo_id,
    crop: row.crop && JSON.parse(row.crop),
    rim: row.rim,
    cookedAt: row.cooked_at,
    servings: row.servings,
    ingredients: row.ingredients,
    isMyRecipe: row.is_my_recipe === 1,
    state: row.state,
    refusal: row.refusal,
    liked: row.liked === 1,
    replies: row.replies,
  }
}

export const findPost = (db: D1Database, viewer: string, id: string) =>
  db
    .prepare(selectPosts((post) => `${post} = ?2`))
    .bind(viewer, id)
    .first<PostRow>()

/** Post `?2`. People at home and people the reader follows come first, since those names say something. */
export const SELECT_LIKERS = `
  SELECT ${nameOf('l.user_id')} AS name, COUNT(*) OVER () AS total
  FROM likes l WHERE l.post_id = ?2 AND l.user_id <> ?1 AND ${said('l', '?3')}
  ORDER BY name IS NULL, l.user_id IN (SELECT user_id FROM household_members WHERE household_id = ${homeOf('?1')}) DESC,
    l.user_id IN (SELECT followed_id FROM follows WHERE user_id = ?1) DESC, l.created_at LIMIT 2`

export const SELECT_REPLIES = `
  SELECT r.id, r.answers_id AS answersId, r.text, r.photo_id AS photoId, r.crop, r.created_at AS createdAt,
         r.user_id AS authorId, ${nameOf('r.user_id')} AS authorName,
         (r.user_id = ?1 OR r.post_user_id = ?1) AS canRemove
  ${REPLIES_OF('?2')} ORDER BY r.created_at, r.id LIMIT 500`

/** Who wrote reply `?3` on post `?2`, and its photo. */
export const SELECT_REPLY_AUTHOR = `SELECT r.user_id, r.photo_id ${REPLIES_OF('?2')} AND r.id = ?3`

/**
 * Makes the post of a meal follow the meal, in the same batch. The meal's own row decides, so a change that lost
 * against a newer one changes nothing here either. A post that reads the same keeps its check. One that was hidden after
 * reports stays until its meal is deleted, or taking it back and showing it again would undo that.
 */
export const refreshPost = (db: D1Database, userId: string, mealId: string) => [
  db
    .prepare(
      `DELETE FROM meal_posts WHERE meal_id = ?1 AND user_id = ?2 AND NOT EXISTS (
         SELECT 1 FROM meals m WHERE m.id = ?1 AND m.deleted_at IS NULL
           AND (meal_posts.hidden_at IS NOT NULL OR m.content ->> '$.audience' IN ('home', 'followers')))`,
    )
    .bind(mealId, userId),
  db
    .prepare(
      `INSERT INTO meal_posts (meal_id, user_id, audience, household_id, recipe_id, photo_id, content, shared_at,
                               updated_at, check_id)
       SELECT m.id, m.user_id, m.content ->> '$.audience', ${homeOf('?2')}, m.content ->> '$.recipeId', m.photo_id,
              json_object('title', m.content ->> '$.title', 'caption', COALESCE(m.content ->> '$.caption', ''),
                'crop', json(m.content -> '$.crop'), 'rim', m.content ->> '$.rim', 'cookedAt', m.content ->> '$.cookedAt'),
              ?3, ?3, CASE m.content ->> '$.audience' WHEN 'followers' THEN ?4 END
       FROM meals m WHERE m.id = ?1 AND m.user_id = ?2 AND m.deleted_at IS NULL
         AND m.content ->> '$.audience' IN ('home', 'followers')
       ON CONFLICT (meal_id) DO UPDATE
       SET audience = excluded.audience, household_id = excluded.household_id, recipe_id = excluded.recipe_id,
           photo_id = excluded.photo_id, content = excluded.content, updated_at = excluded.updated_at,
           check_id = excluded.check_id, checked_at = NULL, refusal = NULL
       WHERE meal_posts.audience <> excluded.audience OR meal_posts.content <> excluded.content
         OR meal_posts.photo_id IS NOT excluded.photo_id OR meal_posts.recipe_id IS NOT excluded.recipe_id`,
    )
    .bind(mealId, userId, Date.now(), crypto.randomUUID()),
]

/** Meals that wait for their check and whose photo has arrived. A photo that arrives later queues the check itself. */
export const WAITING_MEALS = `
  SELECT p.meal_id, p.check_id FROM meal_posts p
  WHERE p.check_id IS NOT NULL AND (p.photo_id IS NULL OR EXISTS (
    SELECT 1 FROM photos WHERE photos.id = p.photo_id AND photos.user_id = p.user_id AND has_large AND has_small))`

export async function queueMealChecks(jobs: Queue, find: D1PreparedStatement) {
  const { results } = await find.all<{ meal_id: string; check_id: string }>()
  if (results.length === 0) return
  await jobs.sendBatch(
    results.map((row) => ({
      body: { type: 'check-meal', mealId: row.meal_id, checkId: row.check_id },
    })),
  )
}
