import { Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv } from '../env'
import { constraintFailed, unauthorized } from '../lib/errors'
import { homeFor, homeOf, isAtHome, listOf, refreshPlates } from '../lib/household'
import { MEAL_STATE, queueMealChecks, refreshPost, WAITING_MEALS } from '../lib/posts'
import { body, query } from '../lib/request'
import { type Change, CURRENT_SCHEMA, change } from '../lib/schemas'
import { notBlocked } from '../lib/visibility'

const PAGE_LIMIT = 200
const PUSH_LIMIT = 50

type Result = {
  id: string
  /** `conflict`: kept in history because a newer version is current. `rejected`: will never succeed. */
  status: 'applied' | 'conflict' | 'rejected'
  code?: string
}

export const syncRoutes = new Hono<AppEnv>()

syncRoutes.post('/push', async (c) => {
  // Each change is checked on its own, so one bad entry can't hold up the rest of the queue.
  const { changes } = await body(c, z.object({ changes: z.array(z.unknown()).max(PUSH_LIMIT) }))
  const results: Result[] = []
  for (const raw of changes) {
    const parsed = change.safeParse(raw)
    if (parsed.success) {
      results.push(await apply(c.env.DB, c.get('userId'), parsed.data))
    } else {
      const id = z.object({ id: z.string() }).safeParse(raw)
      const code = isNewerSchema(raw) ? 'server_too_old' : 'invalid'
      results.push({ id: id.data?.id ?? '', status: 'rejected', code })
    }
  }
  if (changes.some((raw) => z.object({ type: z.literal('meal.save') }).safeParse(raw).success)) {
    const waiting = c.env.DB.prepare(`${WAITING_MEALS} AND p.user_id = ?`).bind(c.get('userId'))
    // Cron finds whatever isn't queued here, so a full queue must not fail a push that was saved.
    c.executionCtx.waitUntil(
      queueMealChecks(c.env.JOBS, waiting).catch((error) =>
        console.error('Could not queue a check', error),
      ),
    )
  }
  return c.json({ epoch: c.env.SYNC_EPOCH, results })
})

function isNewerSchema(raw: unknown): boolean {
  const schema = z.int().gt(CURRENT_SCHEMA)
  return z.union([z.object({ schema }), z.object({ version: z.object({ schema }) })]).safeParse(raw)
    .success
}

/**
 * Applies one change in one D1 batch, which is a transaction. The first statement records the change's ID:
 * a repeat breaks the primary key and an account being deleted breaks NOT NULL, and either undoes everything.
 */
async function apply(db: D1Database, userId: string, change: Change): Promise<Result> {
  const statements = [
    db
      .prepare(
        `INSERT INTO applied_changes (user_id, change_id)
         VALUES ((SELECT id FROM users WHERE id = ? AND status = 'active'), ?)`,
      )
      .bind(userId, change.id),
  ]
  const nextSeq = (owner = userId) =>
    db.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(owner)
  const reject = (code: string): Result => ({ id: change.id, status: 'rejected', code })
  const now = Date.now()

  switch (change.type) {
    case 'recipe.save': {
      const { recipeId, version, forkedFrom } = change
      // A recipe never changes owner, so this can't be overtaken by another request.
      const recipe = await db
        .prepare(
          `SELECT r.user_id, v.schema, ${isAtHome('?1', '?2')} AS is_at_home
           FROM recipes r LEFT JOIN recipe_versions v ON v.id = r.version_id WHERE r.id = ?1`,
        )
        .bind(recipeId, userId)
        .first<{ user_id: string; schema: number | null; is_at_home: number }>()
      const owner = recipe?.user_id ?? userId
      if (owner !== userId) {
        if (!recipe?.is_at_home) return reject('not_found')
        // Said again inside the batch: the recipe may be taken out, or this person removed, at this very moment.
        statements[0] = db
          .prepare(
            `INSERT INTO applied_changes (user_id, change_id)
             VALUES ((SELECT id FROM users WHERE id = ?1 AND status = 'active' AND ${isAtHome('?3', '?1')}), ?2)`,
          )
          .bind(userId, change.id, recipeId)
      }
      // An old app would drop the fields it doesn't know about.
      if ((recipe?.schema ?? 0) > version.schema) return reject('app_too_old')
      const source = !recipe && forkedFrom ? await forkSource(db, userId, forkedFrom) : null

      statements.push(
        nextSeq(owner),
        db
          .prepare(
            `INSERT INTO recipe_versions
               (id, recipe_id, user_id, parent_id, schema, content, reason, created_at, seq, author_id)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, (SELECT seq FROM users WHERE id = ?3), NULLIF(?9, ?3))`,
          )
          .bind(
            version.id,
            recipeId,
            owner,
            version.parentId ?? null,
            version.schema,
            JSON.stringify(version.content),
            version.reason ?? null,
            version.createdAt,
            userId,
          ),
        nextSeq(owner),
        // Becomes current only if it was based on the current version. Deleted recipes stay deleted.
        db
          .prepare(
            `INSERT INTO recipes (id, user_id, version_id, forked_recipe_id, forked_version_id, forked_user_id,
                                  created_at, updated_at, seq)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?7, (SELECT seq FROM users WHERE id = ?2))
             ON CONFLICT (id) DO UPDATE
             SET version_id = excluded.version_id, updated_at = excluded.updated_at, seq = excluded.seq
             WHERE recipes.user_id = excluded.user_id AND recipes.version_id = ?8 AND recipes.deleted_at IS NULL`,
          )
          .bind(
            recipeId,
            owner,
            version.id,
            source?.recipeId ?? null,
            source?.versionId ?? null,
            source?.userId ?? null,
            now,
            version.parentId ?? null,
          ),
        ...(recipe ? showAtHome(db, recipeId, version.id) : []),
        db.prepare('SELECT version_id FROM recipes WHERE id = ?').bind(recipeId),
      )
      break
    }
    case 'recipe.home': {
      // Only their own recipes, and only while they are in a household. Anything else changes nothing.
      const home = await homeFor(db, userId)
      if (!home) return reject('no_household')
      statements.push(
        ...(change.home
          ? putInCookbook(db, userId, change.recipeId)
          : takeOutOfCookbook(db, userId, change.recipeId, now)),
        ...refreshPlates(db, homeOf('?1'), userId, { recipe: change.recipeId }),
      )
      break
    }
    case 'recipe.delete':
      statements.push(
        ...takeOutOfCookbook(db, userId, change.recipeId, now),
        nextSeq(),
        db
          .prepare(
            `UPDATE recipes SET deleted_at = ?1, seq = (SELECT seq FROM users WHERE id = ?3)
             WHERE id = ?2 AND user_id = ?3 AND deleted_at IS NULL`,
          )
          .bind(now, change.recipeId, userId),
        nextSeq(),
        db.prepare(WITHDRAW_PUBLICATION).bind(change.recipeId, userId, now),
        ...refreshPlates(db, homeOf('?1'), userId, { recipe: change.recipeId }),
      )
      break
    case 'recipe.restore':
      statements.push(
        nextSeq(),
        db
          .prepare(
            `UPDATE recipes SET deleted_at = NULL, seq = (SELECT seq FROM users WHERE id = ?2)
             WHERE id = ?1 AND user_id = ?2 AND EXISTS (SELECT 1 FROM recipe_versions v WHERE v.id = version_id)`,
          )
          .bind(change.recipeId, userId),
      )
      break
    case 'meal.save': {
      const meal = await db
        .prepare('SELECT user_id, schema FROM meals WHERE id = ?')
        .bind(change.mealId)
        .first<{ user_id: string; schema: number }>()
      if (meal && meal.user_id !== userId) return reject('not_found')
      if ((meal?.schema ?? 0) > change.schema) return reject('app_too_old')
      statements.push(
        nextSeq(),
        db
          .prepare(
            `INSERT INTO meals (id, user_id, photo_id, schema, content, updated_at, seq)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, (SELECT seq FROM users WHERE id = ?2))
             ON CONFLICT (id) DO UPDATE
             SET photo_id = excluded.photo_id, schema = excluded.schema, content = excluded.content,
                 updated_at = excluded.updated_at, seq = excluded.seq
             WHERE meals.user_id = excluded.user_id AND meals.updated_at < excluded.updated_at
               AND meals.deleted_at IS NULL`,
          )
          .bind(
            change.mealId,
            userId,
            change.photoId ?? null,
            change.schema,
            JSON.stringify(change.content),
            change.updatedAt,
          ),
        ...refreshPlates(db, homeOf('?1'), userId, { meal: change.mealId }),
        ...refreshPost(db, userId, change.mealId),
      )
      break
    }
    case 'meal.delete':
      statements.push(
        nextSeq(),
        db
          .prepare(
            `UPDATE meals SET deleted_at = ?1, seq = (SELECT seq FROM users WHERE id = ?3)
             WHERE id = ?2 AND user_id = ?3 AND deleted_at IS NULL`,
          )
          .bind(now, change.mealId, userId),
        ...refreshPlates(db, homeOf('?1'), userId, { meal: change.mealId }),
        ...refreshPost(db, userId, change.mealId),
      )
      break
    case 'grocery.save':
    case 'plan.save': {
      const type = change.type === 'plan.save' ? 'plan' : 'grocery'
      const entry = await db
        .prepare(
          `SELECT user_id = ${listOf('?2')} AS is_on_list, type, schema FROM entries WHERE id = ?1`,
        )
        .bind(change.entryId, userId)
        .first<{ is_on_list: number; type: string; schema: number }>()
      if (entry && (!entry.is_on_list || entry.type !== type)) return reject('not_found')
      if ((entry?.schema ?? 0) > change.schema) return reject('app_too_old')
      // A phone whose clock is ahead would otherwise win against everybody until that time comes.
      const updatedAt = Math.min(change.updatedAt, now)
      const content: Record<string, unknown> = { ...change.content }
      if (change.type === 'grocery.save') {
        const checkedAt = Math.min(change.content.checkedAt ?? change.updatedAt, now)
        Object.assign(content, { checkedAt, addedBy: userId, changedBy: userId, checkedBy: userId })
      }
      statements.push(
        ...nextListSeq(db, userId),
        db
          .prepare(
            `INSERT INTO entries (id, user_id, type, schema, content, updated_at, seq)
             VALUES (?1, ${listOf('?2')}, ?3, ?4, ?5, ?6, ${LIST_SEQ})
             ON CONFLICT (id) DO UPDATE SET ${type === 'plan' ? NEWER_PLAN : MERGED_GROCERY}`,
          )
          .bind(change.entryId, userId, type, change.schema, JSON.stringify(content), updatedAt),
      )
      break
    }
    case 'entry.delete':
      statements.push(
        ...nextListSeq(db, userId),
        db
          .prepare(
            `UPDATE entries SET deleted_at = ?1, seq = ${LIST_SEQ}
             WHERE id = ?3 AND user_id = ${listOf('?2')} AND deleted_at IS NULL`,
          )
          .bind(now, userId, change.entryId),
      )
  }

  try {
    const outcome = await db.batch<{ version_id?: string }>(statements)
    if (change.type === 'recipe.save') {
      const current = outcome.at(-1)?.results[0]?.version_id
      return { id: change.id, status: current === change.version.id ? 'applied' : 'conflict' }
    }
    return { id: change.id, status: 'applied' }
  } catch (error) {
    if (constraintFailed(error, 'applied_changes.user_id, applied_changes.change_id')) {
      const kept =
        change.type === 'recipe.save' && !(await wasCurrent(db, userId, change.version.id))
      return { id: change.id, status: kept ? 'conflict' : 'applied' }
    }
    if (constraintFailed(error, 'applied_changes.user_id')) {
      // Either the account is being deleted, or somebody else's recipe just left the cookbook.
      const user = await db
        .prepare(`SELECT 1 FROM users WHERE id = ? AND status = 'active'`)
        .bind(userId)
        .first()
      if (user) return reject('not_found')
      throw unauthorized()
    }
    if (constraintFailed(error, 'recipe_versions.id')) return reject('duplicate_version')
    throw error
  }
}

/** Takes the next number of whichever list this person's groceries and plans are on. */
const nextListSeq = (db: D1Database, userId: string) =>
  ['users', 'households'].map((table) =>
    db.prepare(`UPDATE ${table} SET seq = seq + 1 WHERE id = ${listOf('?1')}`).bind(userId),
  )
/** The number just taken. The person is parameter 2. */
const LIST_SEQ = `COALESCE((SELECT seq FROM households WHERE id = ${homeOf('?2')}), (SELECT seq FROM users WHERE id = ?2))`

const NEWER_PLAN = `
  schema = excluded.schema, content = excluded.content, updated_at = excluded.updated_at, seq = excluded.seq
  WHERE entries.user_id = excluded.user_id AND entries.deleted_at IS NULL AND excluded.updated_at > entries.updated_at`

/** The text and the tick each keep their latest change, so ticking milk can't undo somebody's "2 gallons". */
const MERGED_GROCERY = (() => {
  const isNewText = 'excluded.updated_at > entries.updated_at'
  const tickedAt = (row: string) => `COALESCE(${row}.content ->> '$.checkedAt', ${row}.updated_at)`
  const isNewTick = `${tickedAt('excluded')} > ${tickedAt('entries')}`
  const latest = (isNew: string, field: string) =>
    `'$.${field}', json(CASE WHEN ${isNew} THEN excluded.content -> '$.${field}' ELSE entries.content -> '$.${field}' END)`
  return `
    schema = excluded.schema, updated_at = MAX(excluded.updated_at, entries.updated_at), seq = excluded.seq,
    content = json_set(CASE WHEN ${isNewText} THEN excluded.content ELSE entries.content END,
      '$.addedBy', entries.content ->> '$.addedBy', ${latest(isNewText, 'changedBy')},
      ${latest(isNewTick, 'checked')}, ${latest(isNewTick, 'checkedBy')},
      '$.checkedAt', MAX(${tickedAt('excluded')}, ${tickedAt('entries')}))
    WHERE entries.user_id = excluded.user_id AND entries.deleted_at IS NULL AND (${isNewText} OR ${isNewTick})`
})()

/** Whatever household has this recipe in its cookbook gets the new version too, also when an old app saved it. */
const showAtHome = (db: D1Database, recipeId: string, versionId: string) => {
  const homes =
    'SELECT household_id FROM household_recipes WHERE recipe_id = ?1 AND removed_at IS NULL'
  const nextHomeSeq = db
    .prepare(`UPDATE households SET seq = seq + 1 WHERE id IN (${homes})`)
    .bind(recipeId)
  return [
    nextHomeSeq,
    db
      .prepare(
        `INSERT INTO household_versions (household_id, version_id, recipe_id, seq)
         SELECT h.id, ?2, ?1, h.seq FROM households h WHERE h.id IN (${homes})`,
      )
      .bind(recipeId, versionId),
    nextHomeSeq,
    db
      .prepare(
        `UPDATE household_recipes SET seq = (SELECT seq FROM households WHERE id = household_id)
         WHERE recipe_id = ?1 AND removed_at IS NULL`,
      )
      .bind(recipeId),
  ]
}

/** The others see it as it is now. What it was before stays with its owner. */
const putInCookbook = (db: D1Database, userId: string, recipeId: string) => {
  const nextHomeSeq = db
    .prepare(`UPDATE households SET seq = seq + 1 WHERE id = ${homeOf('?1')}`)
    .bind(userId)
  const mine = `FROM recipes r JOIN households h ON h.id = ${homeOf('?1')}
                WHERE r.id = ?2 AND r.user_id = ?1 AND r.deleted_at IS NULL`
  return [
    nextHomeSeq,
    db
      .prepare(
        `INSERT INTO household_versions (household_id, version_id, recipe_id, seq)
         SELECT h.id, r.version_id, r.id, h.seq ${mine}
         ON CONFLICT (household_id, version_id) DO UPDATE SET seq = excluded.seq`,
      )
      .bind(userId, recipeId),
    nextHomeSeq,
    db
      .prepare(
        `INSERT INTO household_recipes (household_id, recipe_id, seq) SELECT h.id, r.id, h.seq ${mine}
         ON CONFLICT (household_id, recipe_id) DO UPDATE SET removed_at = NULL, seq = excluded.seq`,
      )
      .bind(userId, recipeId),
  ]
}

const takeOutOfCookbook = (db: D1Database, userId: string, recipeId: string, now: number) => [
  db.prepare(`UPDATE households SET seq = seq + 1 WHERE id = ${homeOf('?')}`).bind(userId),
  db
    .prepare(
      `UPDATE household_recipes SET removed_at = ?3, seq = (SELECT seq FROM households WHERE id = household_id)
       WHERE household_id = ${homeOf('?1')} AND recipe_id = ?2 AND removed_at IS NULL
         AND EXISTS (SELECT 1 FROM recipes WHERE id = ?2 AND user_id = ?1)`,
    )
    .bind(userId, recipeId, now),
]

/** Gives a repeated request the answer its first attempt got: a version was current if it is, or was built upon. */
async function wasCurrent(db: D1Database, userId: string, versionId: string): Promise<boolean> {
  const row = await db
    .prepare(
      `SELECT 1 FROM recipe_versions v JOIN recipes r ON r.id = v.recipe_id
       WHERE v.id = ?1 AND COALESCE(v.author_id, v.user_id) = ?2
         AND (r.version_id = v.id
              OR EXISTS (SELECT 1 FROM recipe_versions n WHERE n.recipe_id = v.recipe_id AND n.parent_id = v.id))`,
    )
    .bind(versionId, userId)
    .first()
  return row !== null
}

/** Parameters: recipe, owner, now. Takes the recipe away from everyone else at once. */
export const WITHDRAW_PUBLICATION = `
  UPDATE publications
  SET state = 'private', refusal = NULL, updated_at = ?3, seq = (SELECT seq FROM users WHERE id = ?2),
      live_version_id = NULL, live_changes = NULL, live_photo_id = NULL, live_crop = NULL, live_at = NULL,
      shared_at = NULL,      pending_id = NULL, pending_version_id = NULL, pending_changes = NULL, pending_photo_id = NULL,
      pending_crop = NULL
  WHERE recipe_id = ?1 AND user_id = ?2 AND state <> 'private'`

/** Credit is given only for a recipe this person could really see. Otherwise the copy is saved without it. */
async function forkSource(
  db: D1Database,
  userId: string,
  source: { recipeId: string; versionId: string },
) {
  const row = await db
    .prepare(
      `SELECT p.user_id FROM publications p JOIN users u ON u.id = p.user_id AND u.status = 'active'
       WHERE p.recipe_id = ?1 AND p.live_version_id = ?2 AND p.hidden_at IS NULL AND p.user_id <> ?3
         AND ${notBlocked('?3', 'p.user_id')}`,
    )
    .bind(source.recipeId, source.versionId, userId)
    .first<{ user_id: string }>()
  return row ? { ...source, userId: row.user_id } : null
}

export type Row = Record<string, string | number | null> & { seq: number }

const TABLES = {
  version: `SELECT id, recipe_id, parent_id, schema, content, reason, created_at, seq, author_id,
              (SELECT name FROM household_members WHERE household_members.user_id = author_id
               ORDER BY joined_at DESC LIMIT 1) AS author_name FROM recipe_versions`,
  recipe: `SELECT id, version_id, forked_recipe_id, forked_version_id, copied_from, created_at, updated_at, deleted_at, seq,
             (SELECT name FROM users WHERE id = recipes.forked_user_id) AS forked_name FROM recipes`,
  meal: `SELECT id, photo_id, schema, content, updated_at, deleted_at, seq, share.state AS share_state, share.refusal
         FROM meals LEFT JOIN (SELECT p.meal_id, p.refusal, ${MEAL_STATE} AS state FROM meal_posts p) share
           ON share.meal_id = meals.id`,
  entry: `SELECT id, type, schema, content, updated_at, deleted_at, seq FROM entries`,
  photo: `SELECT id, has_large AND has_small AS ready, seq FROM photos`,
  publication: `SELECT recipe_id AS id, state, refusal, live_version_id, live_photo_id,
                  hidden_at IS NOT NULL AS hidden, seq FROM publications`,
} as const

syncRoutes.get('/pull', async (c) => {
  const { after, limit } = query(
    c,
    z.object({
      after: z.coerce.number().int().min(0).default(0),
      limit: z.coerce.number().int().min(1).max(PAGE_LIMIT).default(PAGE_LIMIT),
    }),
  )
  // One batch, so every table is read at the same moment. One extra row per table shows whether more remain.
  const kinds = Object.keys(TABLES) as (keyof typeof TABLES)[]
  const tables = await c.env.DB.batch<Row>(
    kinds.map((kind) =>
      c.env.DB.prepare(`${TABLES[kind]} WHERE user_id = ? AND seq > ? ORDER BY seq LIMIT ?`).bind(
        c.get('userId'),
        after,
        limit + 1,
      ),
    ),
  )
  const rows = tables
    .flatMap((table, index) => table.results.map((row) => ({ kind: kinds[index], row })))
    .sort((a, b) => a.row.seq - b.row.seq)
  const page = rows.slice(0, limit)
  return c.json({
    epoch: c.env.SYNC_EPOCH,
    // The last number actually sent, never the counter: anything later must still be asked for.
    cursor: page.at(-1)?.row.seq ?? after,
    more: rows.length > page.length,
    items: page.map(({ kind, row }) => ({ kind, ...toItem(row) })),
  })
})

export function toItem(row: Row) {
  const item: Record<string, unknown> = {}
  for (const [column, value] of Object.entries(row)) {
    if (column === 'seq') continue
    const key = column.replace(/_([a-z])/g, (_, letter: string) => letter.toUpperCase())
    item[key] =
      (column === 'content' || column === 'crop') && typeof value === 'string'
        ? JSON.parse(value)
        : value
  }
  return item
}
