import { Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv } from '../env'
import { checkStoredPhoto } from '../jobs'
import { ApiError, constraintFailed, notFound } from '../lib/errors'
import { checkText } from '../lib/moderation'
import { photoKey, photoSizes } from '../lib/photos'
import {
  findPost,
  ON_MY_PAGE,
  type PostRow,
  SELECT_LIKERS,
  SELECT_REPLIES,
  SELECT_REPLY_AUTHOR,
  selectPosts,
  toPost,
} from '../lib/posts'
import { body, param, query } from '../lib/request'
import { crop, uuid } from '../lib/schemas'
import { findPublic, type PublicRow, toPublicRecipe } from './publishing'

const PAGE = 20
const MOST_REPLIES = 500

/** The home page: shared meals and public recipes, and what people say about them. */
export const postRoutes = new Hono<AppEnv>()

/** Time and id of the last post, since two can have the same time. */
const cursor = z
  .string()
  .regex(/^\d{1,16}_[0-9a-f-]{36}$/)
  .transform((value) => {
    const [at, id] = value.split('_') as [string, string]
    return { at: Number(at), id }
  })

postRoutes.get('/', async (c) => {
  const { before } = query(c, z.object({ before: cursor.optional() }))
  const { results } = await c.env.DB.prepare(
    `${selectPosts((id) => `${ON_MY_PAGE} AND (p.shared_at, ${id}) < (?2, ?3)`)}
     ORDER BY posts.shared_at DESC, posts.id DESC LIMIT ?4`,
  )
    .bind(c.get('userId'), before?.at ?? Number.MAX_SAFE_INTEGER, before?.id ?? '', PAGE + 1)
    .all<PostRow>()
  const page = results.slice(0, PAGE)
  const last = page.at(-1)
  return c.json({
    posts: page.map(toPost),
    next: results.length > PAGE && last ? `${last.shared_at}_${last.id}` : null,
  })
})

postRoutes.get('/:id', async (c) => {
  const id = param(c, 'id', uuid)
  const db = c.env.DB
  const viewer = c.get('userId')
  const post = await findPost(db, viewer, id)
  if (!post) throw notFound()
  const [likers, replies, source] = await db.batch<Record<string, unknown>>([
    db.prepare(SELECT_LIKERS).bind(viewer, id, post.user_id),
    db.prepare(SELECT_REPLIES).bind(viewer, id),
    // Whoever cooked a copy of somebody's recipe passes on the recipe it came from.
    db
      .prepare('SELECT forked_recipe_id AS id FROM recipes WHERE id = ? AND user_id = ?')
      .bind(post.recipe_id, post.user_id),
  ])
  let recipe: PublicRow | null = null
  for (const candidate of [post.recipe_id, source?.results[0]?.id as string | null | undefined]) {
    if (!recipe && candidate) recipe = await findPublic(c, candidate)
  }
  return c.json({
    post: toPost(post),
    recipeId: post.recipe_id,
    recipe: recipe && toPublicRecipe(recipe),
    likers: (likers?.results ?? []).map((row) => row.name).filter((name) => name !== null),
    otherLikes: likers?.results[0]?.total ?? 0,
    replies: (replies?.results ?? []).map((row) => ({
      ...row,
      crop: row.crop && JSON.parse(row.crop as string),
      canRemove: row.canRemove === 1,
    })),
  })
})

postRoutes.get('/:id/photo/:size', async (c) => {
  const size = param(c, 'size', z.enum(photoSizes))
  const post = await findPost(c.env.DB, c.get('userId'), param(c, 'id', uuid))
  return photo(c.env.PHOTOS, post, size)
})

postRoutes.get('/:id/replies/:reply/photo/:size', async (c) => {
  const size = param(c, 'size', z.enum(photoSizes))
  const id = param(c, 'id', uuid)
  const viewer = c.get('userId')
  const post = await findPost(c.env.DB, viewer, id)
  if (!post) throw notFound()
  const reply = await c.env.DB.prepare(SELECT_REPLY_AUTHOR)
    .bind(viewer, id, param(c, 'reply', uuid))
    .first<{ user_id: string; photo_id: string | null }>()
  return photo(c.env.PHOTOS, reply, size)
})

async function photo(
  photos: R2Bucket,
  row: { user_id: string; photo_id: string | null } | null,
  size: (typeof photoSizes)[number],
) {
  const object = row?.photo_id && (await photos.get(photoKey(row.user_id, row.photo_id, size)))
  if (!object) throw notFound()
  // Not kept by anything on the way, so taking a meal back works at once.
  return new Response(object.body, {
    headers: {
      'content-type': 'image/jpeg',
      'content-length': String(object.size),
      'cache-control': 'private, no-store',
    },
  })
}

postRoutes.put('/:id/like', async (c) => {
  const id = param(c, 'id', uuid)
  const db = c.env.DB
  const viewer = c.get('userId')
  const post = await findPost(db, viewer, id)
  if (!post) throw notFound()
  await db
    .prepare(
      `INSERT INTO likes (post_id, user_id, household_id, created_at) VALUES (?, ?, ?, ?)
       ON CONFLICT DO NOTHING`,
    )
    .bind(id, viewer, post.audience === 'home' ? post.household_id : null, Date.now())
    .run()
  return c.body(null, 204)
})

postRoutes.delete('/:id/like', async (c) => {
  await c.env.DB.prepare('DELETE FROM likes WHERE post_id = ? AND user_id = ?')
    .bind(param(c, 'id', uuid), c.get('userId'))
    .run()
  return c.body(null, 204)
})

const newReply = z
  .object({
    id: uuid,
    text: z.string().trim().max(1000),
    answers: uuid.nullish(),
    photoId: uuid.nullish(),
    crop: crop.nullish(),
  })
  .refine((reply) => reply.text !== '' || reply.photoId, 'text: empty')

/** The phone makes the id, so sending it again after a lost answer doesn't say it twice. */
postRoutes.post('/:id/replies', async (c) => {
  const id = param(c, 'id', uuid)
  const input = await body(c, newReply)
  const db = c.env.DB
  const viewer = c.get('userId')
  const { success } = await c.env.AUTH_LIMITER.limit({ key: `reply:${viewer}` })
  if (!success) throw new ApiError(429, 'slow_down')
  const post = await findPost(db, viewer, id)
  if (!post) throw notFound()
  const home = post.audience === 'home' ? post.household_id : null

  const [me, picture, answered, count] = await db.batch<Record<string, unknown>>([
    db.prepare('SELECT name FROM users WHERE id = ?').bind(viewer),
    db
      .prepare('SELECT has_large AND has_small AS ready FROM photos WHERE id = ? AND user_id = ?')
      .bind(input.photoId ?? null, viewer),
    db
      .prepare('SELECT COALESCE(answers_id, id) AS id FROM replies WHERE id = ? AND post_id = ?')
      .bind(input.answers ?? null, id),
    db.prepare('SELECT COUNT(*) AS n FROM replies WHERE post_id = ?').bind(id),
  ])
  if (input.photoId && !picture?.results[0]?.ready) throw new ApiError(409, 'photo_not_synced')
  if (input.answers && !answered?.results[0]) throw notFound()
  if (Number(count?.results[0]?.n) >= MOST_REPLIES) throw new ApiError(409, 'too_many_replies')

  // At home people may send each other a phone number. What strangers can read is checked first.
  if (!home) {
    if (!me?.results[0]?.name) throw new ApiError(409, 'profile_needed')
    let refusal: string | null
    try {
      refusal = input.text ? await checkText(c.env, input.text) : null
      refusal ??= await checkStoredPhoto(c.env, viewer, input.photoId ?? null)
    } catch (error) {
      console.error('Reply check failed', error)
      throw new ApiError(503, 'check_unavailable')
    }
    if (refusal) throw new ApiError(422, refusal)
  }

  try {
    await db
      .prepare(
        `INSERT INTO replies (id, post_id, post_user_id, user_id, household_id, answers_id, text, photo_id, crop, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(
        input.id,
        id,
        post.user_id,
        viewer,
        home,
        answered?.results[0]?.id ?? null,
        input.text,
        input.photoId ?? null,
        input.photoId && input.crop ? JSON.stringify(input.crop) : null,
        Date.now(),
      )
      .run()
  } catch (error) {
    if (!constraintFailed(error, 'replies.id')) throw error
  }
  return c.body(null, 204)
})

/** By whoever wrote it, or whose post it is. Its answers go too. */
postRoutes.delete('/:id/replies/:reply', async (c) => {
  await c.env.DB.prepare(
    `DELETE FROM replies WHERE post_id = ?1 AND (id = ?2 OR answers_id = ?2)
       AND EXISTS (SELECT 1 FROM replies r WHERE r.id = ?2 AND r.post_id = ?1 AND ?3 IN (r.user_id, r.post_user_id))`,
  )
    .bind(param(c, 'id', uuid), param(c, 'reply', uuid), c.get('userId'))
    .run()
  return c.body(null, 204)
})
