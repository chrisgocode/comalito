import { type Context, Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv } from '../env'
import { alertOperator } from '../lib/alert'
import { ApiError, notFound } from '../lib/errors'
import { findPost, SELECT_REPLY_AUTHOR } from '../lib/posts'
import { body, param, query } from '../lib/request'
import { reportReason, uuid } from '../lib/schemas'
import { IS_PUBLIC, notBlocked } from '../lib/visibility'
import { type PublicRow, SELECT_PUBLIC, toPublicRecipe } from './publishing'

const PAGE = 20
/** This many different people reporting a recipe hides it until someone has looked. */
const REPORTS_TO_HIDE = 3

const page = z.object({ before: z.coerce.number().int().positive().optional() })

export const peopleRoutes = new Hono<AppEnv>()

/** What the people you follow have published, newest first. */
peopleRoutes.get('/feed', async (c) => {
  const { before } = query(c, page)
  const { results } = await c.env.DB.prepare(
    `${SELECT_PUBLIC} AND p.live_at < ?2
       AND p.user_id IN (SELECT followed_id FROM follows WHERE user_id = ?1)
     ORDER BY p.live_at DESC LIMIT ?3`,
  )
    .bind(c.get('userId'), before ?? Number.MAX_SAFE_INTEGER, PAGE)
    .all<PublicRow>()
  return c.json({ recipes: results.map(toPublicRecipe), next: next(results) })
})

/** Friends' public recipes that match, by name, ingredient or notes. */
peopleRoutes.get('/feed/search', async (c) => {
  const { q } = query(c, z.object({ q: z.string().trim().min(2).max(60) }))
  const { results } = await c.env.DB.prepare(
    `${SELECT_PUBLIC} AND p.user_id IN (SELECT followed_id FROM follows WHERE user_id = ?1)
       AND v.content LIKE ?2 ESCAPE '\\'
     ORDER BY p.live_at DESC LIMIT ?3`,
  )
    .bind(c.get('userId'), `%${escapeLike(q)}%`, PAGE)
    .all<PublicRow>()
  return c.json({ recipes: results.map(toPublicRecipe) })
})

const next = (rows: PublicRow[]) => (rows.length === PAGE ? (rows.at(-1)?.live_at ?? null) : null)
const escapeLike = (text: string) => text.replace(/[\\%_]/g, '\\$&')

const SELECT_PERSON = `
  SELECT u.id, u.name, u.handle,
         EXISTS (SELECT 1 FROM follows WHERE follows.user_id = ?1 AND follows.followed_id = u.id) AS following
  FROM users u WHERE u.status = 'active' AND u.handle IS NOT NULL AND ${notBlocked('?1', 'u.id')}`

type PersonRow = { id: string; name: string; handle: string; following: number }
const toPerson = (row: PersonRow) => ({ ...row, following: row.following === 1 })

/** Only people who chose a handle can be found. */
peopleRoutes.get('/people', async (c) => {
  const { q } = query(c, z.object({ q: z.string().trim().min(2).max(50) }))
  const text = escapeLike(q.replace(/^@/, ''))
  const { results } = await c.env.DB.prepare(
    `${SELECT_PERSON} AND u.id <> ?1
       AND (u.handle LIKE ?2 ESCAPE '\\' OR u.name LIKE ?2 ESCAPE '\\' OR u.name LIKE ?3 ESCAPE '\\')
     ORDER BY following DESC, length(u.handle) LIMIT ?4`,
  )
    .bind(c.get('userId'), `${text}%`, `% ${text}%`, PAGE)
    .all<PersonRow>()
  return c.json({ people: results.map(toPerson) })
})

peopleRoutes.get('/people/following', async (c) => {
  const { results } = await c.env.DB.prepare(
    `${SELECT_PERSON} AND u.id IN (SELECT followed_id FROM follows WHERE user_id = ?1)
     ORDER BY u.name COLLATE NOCASE LIMIT 1000`,
  )
    .bind(c.get('userId'))
    .all<PersonRow>()
  return c.json({ people: results.map(toPerson) })
})

/** Anyone can follow somebody with a handle, so people can see who does. Not everybody who follows has a name. */
peopleRoutes.get('/people/followers', async (c) => {
  const { results } = await c.env.DB.prepare(
    `SELECT u.id, u.name, u.handle,
            EXISTS (SELECT 1 FROM follows b WHERE b.user_id = ?1 AND b.followed_id = u.id) AS following
     FROM follows f JOIN users u ON u.id = f.user_id
     WHERE f.followed_id = ?1 AND u.status = 'active' AND ${notBlocked('?1', 'u.id')}
     ORDER BY u.name IS NULL, u.name COLLATE NOCASE LIMIT 1000`,
  )
    .bind(c.get('userId'))
    .all<PersonRow>()
  return c.json({ people: results.map(toPerson) })
})

peopleRoutes.get('/people/blocked', async (c) => {
  const { results } = await c.env.DB.prepare(
    `SELECT u.id, u.name, u.handle FROM blocks b JOIN users u ON u.id = b.blocked_id
     WHERE b.user_id = ? ORDER BY b.created_at DESC LIMIT 1000`,
  )
    .bind(c.get('userId'))
    .all()
  return c.json({ people: results })
})

peopleRoutes.get('/people/:id', async (c) => {
  const id = param(c, 'id', uuid)
  const { before } = query(c, page)
  const db = c.env.DB
  const person = await db
    .prepare(`${SELECT_PERSON} AND u.id = ?2`)
    .bind(c.get('userId'), id)
    .first<PersonRow>()
  if (!person) throw notFound()
  const { results } = await db
    .prepare(
      `${SELECT_PUBLIC} AND p.user_id = ?2 AND p.live_at < ?3 ORDER BY p.live_at DESC LIMIT ?4`,
    )
    .bind(c.get('userId'), id, before ?? Number.MAX_SAFE_INTEGER, PAGE)
    .all<PublicRow>()
  return c.json({
    person: toPerson(person),
    recipes: results.map(toPublicRecipe),
    next: next(results),
  })
})

peopleRoutes.put('/people/:id/follow', async (c) => {
  const id = param(c, 'id', uuid)
  const userId = c.get('userId')
  if (id === userId) throw new ApiError(400, 'invalid')
  const db = c.env.DB
  const [, followed] = await db.batch([
    db
      .prepare(
        `INSERT INTO follows (user_id, followed_id, created_at)
         SELECT ?1, u.id, ?3 FROM users u
         WHERE u.id = ?2 AND u.status = 'active' AND u.handle IS NOT NULL AND ${notBlocked('?1', 'u.id')}
         ON CONFLICT DO NOTHING`,
      )
      .bind(userId, id, Date.now()),
    db.prepare('SELECT 1 FROM follows WHERE user_id = ? AND followed_id = ?').bind(userId, id),
  ])
  if (!followed?.results.length) throw notFound()
  return c.body(null, 204)
})

peopleRoutes.delete('/people/:id/follow', async (c) => {
  await c.env.DB.prepare('DELETE FROM follows WHERE user_id = ? AND followed_id = ?')
    .bind(c.get('userId'), param(c, 'id', uuid))
    .run()
  return c.body(null, 204)
})

/** Hides both people from each other, and ends any following between them. */
peopleRoutes.put('/people/:id/block', async (c) => {
  const id = param(c, 'id', uuid)
  const userId = c.get('userId')
  if (id === userId) throw new ApiError(400, 'invalid')
  const db = c.env.DB
  await db.batch([
    db
      .prepare(
        `INSERT INTO blocks (user_id, blocked_id, created_at) SELECT ?, id, ? FROM users WHERE id = ?
         ON CONFLICT DO NOTHING`,
      )
      .bind(userId, Date.now(), id),
    db
      .prepare(
        `DELETE FROM follows WHERE (user_id = ?1 AND followed_id = ?2) OR (user_id = ?2 AND followed_id = ?1)`,
      )
      .bind(userId, id),
  ])
  return c.body(null, 204)
})

peopleRoutes.delete('/people/:id/block', async (c) => {
  await c.env.DB.prepare('DELETE FROM blocks WHERE user_id = ? AND blocked_id = ?')
    .bind(c.get('userId'), param(c, 'id', uuid))
    .run()
  return c.body(null, 204)
})

/** Reports a person, one of their recipes or meals, or a reply under a post (`mealId`, whichever kind it is). The author is never told. */
peopleRoutes.post('/reports', async (c) => {
  const input = await body(
    c,
    z.object({
      userId: uuid,
      recipeId: uuid.nullish(),
      mealId: uuid.nullish(),
      replyId: uuid.nullish(),
      reason: reportReason,
    }),
  )
  const reporter = c.get('userId')
  const db = c.env.DB
  const now = Date.now()
  if (input.mealId) {
    await reportPost(c, input.replyId ? 'reply' : 'meal', input.mealId, input)
    return c.body(null, 204)
  }
  const subject = input.recipeId
    ? await db
        .prepare(
          `SELECT 1 FROM publications p JOIN users u ON u.id = p.user_id
           WHERE p.recipe_id = ? AND p.user_id = ? AND ${IS_PUBLIC}`,
        )
        .bind(input.recipeId, input.userId)
        .first()
    : await db.prepare('SELECT 1 FROM users WHERE id = ?').bind(input.userId).first()
  if (!subject || input.userId === reporter) throw notFound()

  const saved = await db
    .prepare(
      `INSERT INTO reports (id, reporter_id, subject_user_id, recipe_id, reason, created_at)
       VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT DO NOTHING`,
    )
    .bind(crypto.randomUUID(), reporter, input.userId, input.recipeId ?? null, input.reason, now)
    .run()
  if (saved.meta.changes > 0) {
    if (input.recipeId) {
      await db.batch([
        db.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(input.userId),
        db
          .prepare(
            `UPDATE publications SET hidden_at = ?1, seq = (SELECT seq FROM users WHERE id = user_id)
             WHERE recipe_id = ?2 AND hidden_at IS NULL
               AND (SELECT COUNT(*) FROM reports WHERE recipe_id = ?2 AND resolved_at IS NULL) >= ?3`,
          )
          .bind(now, input.recipeId, REPORTS_TO_HIDE),
      ])
    }
    const what = input.recipeId ? `recipe ${input.recipeId}` : `person ${input.userId}`
    c.executionCtx.waitUntil(alertOperator(c.env, `Report (${input.reason}): ${what}`))
  }
  return c.body(null, 204)
})

async function reportPost(
  c: Context<AppEnv>,
  kind: 'meal' | 'reply',
  postId: string,
  input: { userId: string; replyId?: string | null | undefined; reason: string },
) {
  const db = c.env.DB
  const reporter = c.get('userId')
  const subject = kind === 'reply' ? (input.replyId as string) : postId
  // Only what they can see, so nobody can hide something by guessing.
  const post = await findPost(db, reporter, postId)
  const owner =
    kind === 'meal'
      ? post?.kind === 'meal' && post.user_id
      : post &&
        (
          await db
            .prepare(SELECT_REPLY_AUTHOR)
            .bind(reporter, postId, subject)
            .first<{ user_id: string }>()
        )?.user_id
  if (owner !== input.userId || owner === reporter) throw notFound()
  const now = Date.now()
  const saved = await db
    .prepare(
      `INSERT INTO post_reports (subject_id, reporter_id, subject_user_id, kind, reason, created_at)
       VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT DO NOTHING`,
    )
    .bind(subject, reporter, owner, kind, input.reason, now)
    .run()
  if (saved.meta.changes === 0) return
  const [table, id] = kind === 'meal' ? ['meal_posts', 'meal_id'] : ['replies', 'id']
  await db.batch([
    db
      .prepare(
        `UPDATE ${table} SET hidden_at = ?1 WHERE ${id} = ?2 AND hidden_at IS NULL
           AND (SELECT COUNT(*) FROM post_reports WHERE subject_id = ?2 AND resolved_at IS NULL) >= ?3`,
      )
      .bind(now, subject, REPORTS_TO_HIDE),
    db.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(owner),
    db
      .prepare(
        `UPDATE meals SET seq = (SELECT seq FROM users WHERE id = user_id)
         WHERE id = ? AND EXISTS (SELECT 1 FROM meal_posts WHERE meal_id = meals.id AND hidden_at = ?)`,
      )
      .bind(subject, now),
  ])
  c.executionCtx.waitUntil(alertOperator(c.env, `Report (${input.reason}): ${kind} ${subject}`))
}
