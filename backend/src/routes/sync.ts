import { Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv } from '../env'
import { constraintFailed, unauthorized } from '../lib/errors'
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
  const nextSeq = () => db.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(userId)
  const reject = (code: string): Result => ({ id: change.id, status: 'rejected', code })
  const now = Date.now()

  // IDs never change owner, so these lookups can't be overtaken by another request.
  switch (change.type) {
    case 'recipe.save': {
      const { recipeId, version, forkedFrom } = change
      const recipe = await db
        .prepare(
          `SELECT r.user_id, v.schema FROM recipes r LEFT JOIN recipe_versions v ON v.id = r.version_id
           WHERE r.id = ?`,
        )
        .bind(recipeId)
        .first<{ user_id: string; schema: number | null }>()
      if (recipe && recipe.user_id !== userId) return reject('not_found')
      // An old app would drop the fields it doesn't know about.
      if ((recipe?.schema ?? 0) > version.schema) return reject('app_too_old')
      const source = !recipe && forkedFrom ? await forkSource(db, userId, forkedFrom) : null

      statements.push(
        nextSeq(),
        db
          .prepare(
            `INSERT INTO recipe_versions (id, recipe_id, user_id, parent_id, schema, content, reason, created_at, seq)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, (SELECT seq FROM users WHERE id = ?3))`,
          )
          .bind(
            version.id,
            recipeId,
            userId,
            version.parentId ?? null,
            version.schema,
            JSON.stringify(version.content),
            version.reason ?? null,
            version.createdAt,
          ),
        nextSeq(),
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
            userId,
            version.id,
            source?.recipeId ?? null,
            source?.versionId ?? null,
            source?.userId ?? null,
            now,
            version.parentId ?? null,
          ),
        db.prepare('SELECT version_id FROM recipes WHERE id = ?').bind(recipeId),
      )
      break
    }
    case 'recipe.delete':
      statements.push(
        nextSeq(),
        db
          .prepare(
            `UPDATE recipes SET deleted_at = ?1, seq = (SELECT seq FROM users WHERE id = ?3)
             WHERE id = ?2 AND user_id = ?3 AND deleted_at IS NULL`,
          )
          .bind(now, change.recipeId, userId),
        nextSeq(),
        db.prepare(WITHDRAW_PUBLICATION).bind(change.recipeId, userId, now),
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
      )
      break
    case 'grocery.save':
    case 'plan.save': {
      const type = change.type === 'plan.save' ? 'plan' : 'grocery'
      const entry = await db
        .prepare('SELECT user_id, type, schema FROM entries WHERE id = ?')
        .bind(change.entryId)
        .first<{ user_id: string; type: string; schema: number }>()
      if (entry && (entry.user_id !== userId || entry.type !== type)) return reject('not_found')
      if ((entry?.schema ?? 0) > change.schema) return reject('app_too_old')
      statements.push(
        nextSeq(),
        db
          .prepare(
            `INSERT INTO entries (id, user_id, type, schema, content, updated_at, seq)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, (SELECT seq FROM users WHERE id = ?2))
             ON CONFLICT (id) DO UPDATE
             SET schema = excluded.schema, content = excluded.content, updated_at = excluded.updated_at,
                 seq = excluded.seq
             WHERE entries.user_id = excluded.user_id AND entries.updated_at < excluded.updated_at
               AND entries.deleted_at IS NULL`,
          )
          .bind(
            change.entryId,
            userId,
            type,
            change.schema,
            JSON.stringify(change.content),
            change.updatedAt,
          ),
      )
      break
    }
    case 'entry.delete':
      statements.push(
        nextSeq(),
        db
          .prepare(
            `UPDATE entries SET deleted_at = ?1, seq = (SELECT seq FROM users WHERE id = ?3)
             WHERE id = ?2 AND user_id = ?3 AND deleted_at IS NULL`,
          )
          .bind(now, change.entryId, userId),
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
    if (constraintFailed(error, 'applied_changes.user_id')) throw unauthorized()
    if (constraintFailed(error, 'recipe_versions.id')) return reject('duplicate_version')
    throw error
  }
}

/** Gives a repeated request the answer its first attempt got: a version was current if it is, or was built upon. */
async function wasCurrent(db: D1Database, userId: string, versionId: string): Promise<boolean> {
  const row = await db
    .prepare(
      `SELECT 1 FROM recipe_versions v JOIN recipes r ON r.id = v.recipe_id
       WHERE v.id = ?1 AND v.user_id = ?2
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
      pending_id = NULL, pending_version_id = NULL, pending_changes = NULL, pending_photo_id = NULL,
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

type Row = Record<string, string | number | null> & { seq: number }

const TABLES = {
  version: `SELECT id, recipe_id, parent_id, schema, content, reason, created_at, seq FROM recipe_versions`,
  recipe: `SELECT id, version_id, forked_recipe_id, forked_version_id, created_at, updated_at, deleted_at, seq,
             (SELECT name FROM users WHERE id = recipes.forked_user_id) AS forked_name FROM recipes`,
  meal: `SELECT id, photo_id, schema, content, updated_at, deleted_at, seq FROM meals`,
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

function toItem(row: Row) {
  const item: Record<string, unknown> = {}
  for (const [column, value] of Object.entries(row)) {
    if (column === 'seq') continue
    const key = column.replace(/_([a-z])/g, (_, letter: string) => letter.toUpperCase())
    item[key] = column === 'content' && typeof value === 'string' ? JSON.parse(value) : value
  }
  return item
}
