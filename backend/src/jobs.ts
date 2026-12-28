import type { Env, Job } from './env'
import { alertOperator } from './lib/alert'
import { revokeAppleToken } from './lib/apple'
import { homeFor, leave } from './lib/household'
import { checkPhoto, checkText, type Refusal, recipeText } from './lib/moderation'
import { photoFolder, photoKey, photoSizes } from './lib/photos'
import { publicChange, recipeContent } from './lib/schemas'

const MINUTE = 60_000
const DAY = 24 * 60 * MINUTE
const KEEP_DELETED = 30 * DAY
/** Longer than an access token lives, so no request can add rows after the last pass. */
const DELETION_SETTLES = 40 * MINUTE

export async function runJob(env: Env, job: Job): Promise<void> {
  switch (job.type) {
    case 'check':
      return checkPublication(env, job.recipeId, job.pendingId)
    case 'delete-account':
      return eraseAccount(env, job.userId)
  }
}

/** Decides one exact submission. If a newer one replaced it, or it was withdrawn, this does nothing. */
export async function checkPublication(env: Env, recipeId: string, pendingId: string) {
  const pending = await env.DB.prepare(
    `SELECT p.user_id, p.pending_photo_id, p.pending_changes, v.content
     FROM publications p JOIN recipe_versions v ON v.id = p.pending_version_id
     WHERE p.recipe_id = ? AND p.pending_id = ?`,
  )
    .bind(recipeId, pendingId)
    .first<{
      user_id: string
      pending_photo_id: string | null
      pending_changes: string
      content: string
    }>()
  if (!pending) return

  const text = recipeText(
    recipeContent.parse(JSON.parse(pending.content)),
    publicChange.array().parse(JSON.parse(pending.pending_changes)),
  )
  let refusal: Refusal | null = await checkText(env, text)
  if (!refusal && pending.pending_photo_id) {
    // Both sizes are uploaded separately, so both are looked at.
    for (const size of photoSizes) {
      const key = photoKey(pending.user_id, pending.pending_photo_id, size)
      const photo = await env.PHOTOS.get(key)
      if (!photo) throw new Error(`Photo ${key} is missing`)
      refusal ??= await checkPhoto(env, await photo.arrayBuffer())
    }
  }

  const clearPending = `pending_id = NULL, pending_version_id = NULL, pending_changes = NULL,
    pending_photo_id = NULL, pending_crop = NULL, updated_at = ?2, seq = (SELECT seq FROM users WHERE id = user_id)`
  const decide = refusal
    ? env.DB.prepare(
        `UPDATE publications SET state = 'refused', refusal = ?4, ${clearPending}
         WHERE recipe_id = ?1 AND pending_id = ?3`,
      ).bind(recipeId, Date.now(), pendingId, refusal)
    : env.DB.prepare(
        `UPDATE publications
         SET state = 'public', refusal = NULL, live_version_id = pending_version_id, live_changes = pending_changes,
             live_photo_id = pending_photo_id, live_crop = pending_crop, live_at = ?2, ${clearPending}
         WHERE recipe_id = ?1 AND pending_id = ?3`,
      ).bind(recipeId, Date.now(), pendingId)
  await env.DB.batch([
    env.DB.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(pending.user_id),
    decide,
  ])
  if (refusal) await alertOperator(env, `Not published (${refusal}): recipe ${recipeId}`)
}

/** Safe to run any number of times. The account row goes last, once no old access token can still work. */
async function eraseAccount(env: Env, userId: string) {
  const user = await env.DB.prepare(
    `SELECT deleting_at, apple_refresh_token FROM users WHERE id = ? AND status = 'deleting'`,
  )
    .bind(userId)
    .first<{ deleting_at: number; apple_refresh_token: string | null }>()
  if (!user) return

  // Before anything is erased: what they shared stays with the others, as copies.
  const home = await homeFor(env.DB, userId)
  if (home) await env.DB.batch(leave(env.DB, userId, home.household_id, { erases: true }))

  const remove = (sql: string) => env.DB.prepare(sql).bind(userId)
  await env.DB.batch([
    // Left before, perhaps, but the changes they made still say their name.
    remove('UPDATE household_members SET name = NULL WHERE user_id = ?'),
    remove('DELETE FROM household_plates WHERE user_id = ? AND removed_at IS NOT NULL'),
    remove('DELETE FROM household_invites WHERE invited_by = ?1 OR used_by = ?1'),
    remove('DELETE FROM publications WHERE user_id = ?'),
    remove('DELETE FROM follows WHERE user_id = ?1 OR followed_id = ?1'),
    remove('DELETE FROM blocks WHERE user_id = ?1 OR blocked_id = ?1'),
    remove('DELETE FROM reports WHERE reporter_id = ?1 OR subject_user_id = ?1'),
    remove('DELETE FROM recipe_versions WHERE user_id = ?'),
    remove('DELETE FROM recipes WHERE user_id = ?'),
    remove('DELETE FROM meals WHERE user_id = ?'),
    remove('DELETE FROM entries WHERE user_id = ?'),
    remove('DELETE FROM photos WHERE user_id = ?'),
    remove('DELETE FROM sessions WHERE user_id = ?'),
    remove('DELETE FROM draft_usage WHERE user_id = ?'),
    remove('DELETE FROM applied_changes WHERE user_id = ?'),
  ])
  await removeCredit(env, userId)

  let more = true
  while (more) {
    const page = await env.PHOTOS.list({ prefix: photoFolder(userId), limit: 1000 })
    if (page.objects.length > 0) await env.PHOTOS.delete(page.objects.map((object) => object.key))
    more = page.truncated
  }

  if (user.apple_refresh_token) {
    await revokeAppleToken(env, user.apple_refresh_token)
    await remove('UPDATE users SET apple_refresh_token = NULL WHERE id = ?').run()
  }
  if (user.deleting_at < Date.now() - DELETION_SETTLES) {
    await remove('DELETE FROM users WHERE id = ?').run()
  }
}

/** Copies stay with the people who made them, without the name. One recipe at a time, so each gets its own number. */
async function removeCredit(env: Env, userId: string) {
  while (true) {
    const { results } = await env.DB.prepare(
      'SELECT id, user_id FROM recipes WHERE forked_user_id = ? LIMIT 40',
    )
      .bind(userId)
      .all<{ id: string; user_id: string }>()
    if (results.length === 0) return
    await env.DB.batch(
      results.flatMap((recipe) => [
        env.DB.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(recipe.user_id),
        env.DB.prepare(
          `UPDATE recipes SET forked_user_id = NULL, forked_recipe_id = NULL, forked_version_id = NULL,
             seq = (SELECT seq FROM users WHERE id = user_id)
           WHERE id = ?`,
        ).bind(recipe.id),
      ]),
    )
  }
}

/** Picks up work whose queue message was lost. Reads the database, which is the real list of what is unfinished. */
export async function requeueStuckJobs(env: Env, now: number) {
  const [checks, deletions] = await env.DB.batch<Record<string, string>>([
    env.DB.prepare(
      `SELECT recipe_id, pending_id FROM publications
       WHERE pending_id IS NOT NULL AND updated_at < ? ORDER BY updated_at LIMIT 50`,
    ).bind(now - 10 * MINUTE),
    env.DB.prepare('SELECT id FROM users WHERE deleting_at < ? LIMIT 50').bind(now - 10 * MINUTE),
  ])
  const jobs = [
    ...(checks?.results ?? []).map((row) => ({
      type: 'check',
      recipeId: row.recipe_id,
      pendingId: row.pending_id,
    })),
    ...(deletions?.results ?? []).map((row) => ({ type: 'delete-account', userId: row.id })),
  ] as Job[]
  if (jobs.length > 0) await env.JOBS.sendBatch(jobs.map((body) => ({ body })))
}

const PHOTO_IN_USE = `
  EXISTS (SELECT 1 FROM meals WHERE meals.photo_id = photos.id)
  OR EXISTS (SELECT 1 FROM publications WHERE live_photo_id = photos.id)
  OR EXISTS (SELECT 1 FROM publications WHERE pending_photo_id = photos.id)`

/** Once a day: erases what has been deleted, or unused, for 30 days. */
export async function cleanUp(env: Env, now: number) {
  const cutoff = now - KEEP_DELETED
  await env.DB.batch([
    env.DB.prepare(
      'DELETE FROM recipe_versions WHERE recipe_id IN (SELECT id FROM recipes WHERE deleted_at < ?)',
    ).bind(cutoff),
    env.DB.prepare(
      `UPDATE meals SET content = '{}', photo_id = NULL WHERE deleted_at < ? AND content <> '{}'`,
    ).bind(cutoff),
    env.DB.prepare(
      `UPDATE entries SET content = '{}' WHERE deleted_at < ? AND content <> '{}'`,
    ).bind(cutoff),
    // Closed households: everybody who was in one has their own copies.
    ...[
      'entries WHERE user_id',
      'household_recipes WHERE household_id',
      'household_versions WHERE household_id',
      'household_plates WHERE household_id',
      'household_invites WHERE household_id',
    ].map((rows) =>
      env.DB.prepare(`DELETE FROM ${rows} IN (SELECT id FROM households WHERE closed_at < ?)`).bind(
        cutoff,
      ),
    ),
    env.DB.prepare('DELETE FROM household_invites WHERE expires_at < ?').bind(cutoff),
    env.DB.prepare('DELETE FROM sessions WHERE last_used_at < ?').bind(now - 180 * DAY),
    env.DB.prepare('DELETE FROM draft_usage WHERE day < ?').bind(
      new Date(now - 7 * DAY).toISOString().slice(0, 10),
    ),
    env.DB.prepare(
      `UPDATE photos SET unused_since = NULL WHERE unused_since IS NOT NULL AND (${PHOTO_IN_USE})`,
    ),
    env.DB.prepare(
      `UPDATE photos SET unused_since = ? WHERE unused_since IS NULL AND NOT (${PHOTO_IN_USE})`,
    ).bind(now),
  ])
  const { results } = await env.DB.prepare(
    'DELETE FROM photos WHERE id IN (SELECT id FROM photos WHERE unused_since < ? LIMIT 500) RETURNING id, user_id',
  )
    .bind(cutoff)
    .all<{ id: string; user_id: string }>()
  const keys = results.flatMap((row) =>
    photoSizes.map((size) => photoKey(row.user_id, row.id, size)),
  )
  if (keys.length > 0) await env.PHOTOS.delete(keys)
}
