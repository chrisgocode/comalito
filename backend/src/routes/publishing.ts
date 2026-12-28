import { type Context, Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv } from '../env'
import { ApiError, notFound } from '../lib/errors'
import { photoKey, photoSizes } from '../lib/photos'
import { body, param } from '../lib/request'
import { publishRequest, uuid } from '../lib/schemas'
import { IS_PUBLIC, notBlocked } from '../lib/visibility'
import { WITHDRAW_PUBLICATION } from './sync'

/** Making a person's own recipe public, or private again. */
export const publishRoutes = new Hono<AppEnv>()

publishRoutes.post('/:id/publish', async (c) => {
  const recipeId = param(c, 'id', uuid)
  const input = await body(c, publishRequest)
  const userId = c.get('userId')
  const { success } = await c.env.AUTH_LIMITER.limit({ key: `publish:${userId}` })
  if (!success) throw new ApiError(429, 'slow_down')

  const db = c.env.DB
  const [profile, version, photo] = await db.batch<{
    handle: string | null
    ready: number
    link: string | null
  }>([
    db.prepare('SELECT handle, name IS NOT NULL AS ready FROM users WHERE id = ?').bind(userId),
    db
      .prepare(
        `SELECT 1 AS ready, v.content ->> '$.link' AS link FROM recipe_versions v JOIN recipes r ON r.id = v.recipe_id
         WHERE v.id = ? AND r.id = ? AND r.user_id = ? AND r.deleted_at IS NULL`,
      )
      .bind(input.versionId, recipeId, userId),
    db
      .prepare('SELECT has_large AND has_small AS ready FROM photos WHERE id = ? AND user_id = ?')
      .bind(input.photoId ?? null, userId),
  ])
  if (!profile?.results[0]?.ready || !profile.results[0].handle) {
    throw new ApiError(409, 'profile_needed')
  }
  // Both arrive through sync and background uploads. The phone waits for them, then asks again.
  if (!version?.results[0]) throw new ApiError(409, 'recipe_not_synced')
  // Somebody else's page. The app offers to share its link instead.
  if (version.results[0].link) throw new ApiError(403, 'from_a_page')
  if (input.photoId && !photo?.results[0]?.ready) throw new ApiError(409, 'photo_not_synced')

  // The check's answer names this submission, so it can't approve a later one by mistake.
  const pendingId = crypto.randomUUID()
  await db.batch([
    db.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(userId),
    db
      .prepare(
        `INSERT INTO publications (recipe_id, user_id, state, pending_id, pending_version_id, pending_changes,
                                   pending_photo_id, pending_crop, updated_at, seq)
         SELECT r.id, r.user_id, 'checking', ?3, ?4, ?5, ?6, ?7, ?8, (SELECT seq FROM users WHERE id = ?2)
         FROM recipes r WHERE r.id = ?1 AND r.user_id = ?2 AND r.deleted_at IS NULL
         ON CONFLICT (recipe_id) DO UPDATE
         SET state = 'checking', refusal = NULL, pending_id = excluded.pending_id,
             pending_version_id = excluded.pending_version_id, pending_changes = excluded.pending_changes,
             pending_photo_id = excluded.pending_photo_id, pending_crop = excluded.pending_crop,
             updated_at = excluded.updated_at, seq = excluded.seq`,
      )
      .bind(
        recipeId,
        userId,
        pendingId,
        input.versionId,
        JSON.stringify(input.changes),
        input.photoId ?? null,
        input.photoId && input.crop ? JSON.stringify(input.crop) : null,
        Date.now(),
      ),
  ])
  await c.env.JOBS.send({ type: 'check', recipeId, pendingId })
  return c.json({ state: 'checking' }, 202)
})

publishRoutes.delete('/:id/publish', async (c) => {
  const recipeId = param(c, 'id', uuid)
  const userId = c.get('userId')
  await c.env.DB.batch([
    c.env.DB.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(userId),
    c.env.DB.prepare(WITHDRAW_PUBLICATION).bind(recipeId, userId, Date.now()),
  ])
  return c.json({ state: 'private' })
})

/**
 * Selects public recipes for the viewer in `?1`, with what the original said when the viewer may see it:
 * it is their own, or it is still public.
 */
export const SELECT_PUBLIC = `
  SELECT p.recipe_id, p.live_version_id, p.live_changes, p.live_photo_id, p.live_crop, p.live_at,
         v.schema, v.content, u.id AS author_id, u.name AS author_name, u.handle AS author_handle,
         EXISTS (SELECT 1 FROM follows WHERE follows.user_id = ?1 AND follows.followed_id = u.id) AS following,
         r.forked_recipe_id, r.forked_version_id, r.forked_user_id, f.name AS forked_name,
         CASE WHEN r.forked_user_id = ?1 OR EXISTS (
           SELECT 1 FROM publications s
           WHERE s.recipe_id = r.forked_recipe_id AND s.live_version_id IS NOT NULL AND s.hidden_at IS NULL
             AND f.status = 'active' AND ${notBlocked('?1', 's.user_id')}
         ) THEN b.content END AS base_content
  FROM publications p
  JOIN users u ON u.id = p.user_id
  JOIN recipes r ON r.id = p.recipe_id
  JOIN recipe_versions v ON v.id = p.live_version_id
  LEFT JOIN users f ON f.id = r.forked_user_id
  LEFT JOIN recipe_versions b ON b.id = r.forked_version_id
  WHERE ${IS_PUBLIC} AND ${notBlocked('?1', 'p.user_id')}`

export type PublicRow = {
  recipe_id: string
  live_version_id: string
  live_changes: string
  live_photo_id: string | null
  live_crop: string | null
  live_at: number
  schema: number
  content: string
  author_id: string
  author_name: string
  author_handle: string
  following: number
  forked_recipe_id: string | null
  forked_version_id: string | null
  forked_user_id: string | null
  forked_name: string | null
  base_content: string | null
}

export function toPublicRecipe(row: PublicRow) {
  return {
    recipeId: row.recipe_id,
    versionId: row.live_version_id,
    schema: row.schema,
    content: JSON.parse(row.content),
    changes: JSON.parse(row.live_changes),
    photoId: row.live_photo_id,
    crop: row.live_crop && JSON.parse(row.live_crop),
    publishedAt: row.live_at,
    author: {
      id: row.author_id,
      name: row.author_name,
      handle: row.author_handle,
      following: row.following === 1,
    },
    forkedFrom: row.forked_recipe_id &&
      row.forked_name && {
        recipeId: row.forked_recipe_id,
        versionId: row.forked_version_id,
        userId: row.forked_user_id,
        name: row.forked_name,
        content: row.base_content && JSON.parse(row.base_content),
      },
  }
}

export async function findPublic(c: Context<AppEnv>, recipeId: string): Promise<PublicRow | null> {
  return c.env.DB.prepare(`${SELECT_PUBLIC} AND p.recipe_id = ?2`)
    .bind(c.get('userId') ?? '', recipeId)
    .first<PublicRow>()
}

/** Public recipes, for anyone with the link. A signed-in reader's blocks still apply. */
export const publicRoutes = new Hono<AppEnv>()

publicRoutes.get('/:id', async (c) => {
  const row = await findPublic(c, param(c, 'id', uuid))
  if (!row) throw notFound()
  return c.json(toPublicRecipe(row))
})

publicRoutes.get('/:id/photo/:size', async (c) => {
  const size = param(c, 'size', z.enum(photoSizes))
  const row = await findPublic(c, param(c, 'id', uuid))
  if (!row?.live_photo_id) throw notFound()
  // Asked again every time, so going back to "Only me" works at once. An unchanged photo costs a 304.
  const etag = `"${row.live_photo_id}-${size}"`
  const headers = { etag, 'cache-control': 'private, no-cache' }
  if (c.req.header('if-none-match') === etag) return c.body(null, 304, headers)
  const object = await c.env.PHOTOS.get(photoKey(row.author_id, row.live_photo_id, size))
  if (!object) throw notFound()
  return c.body(object.body, 200, { ...headers, 'content-type': 'image/jpeg' })
})
