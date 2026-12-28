import { Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv } from '../env'
import { ApiError, notFound } from '../lib/errors'
import { photoKey, photoSizes } from '../lib/photos'
import { queueMealChecks, WAITING_MEALS } from '../lib/posts'
import { param } from '../lib/request'
import { uuid } from '../lib/schemas'

const MAX_BYTES = { large: 4_000_000, small: 400_000 }

/** A person's own photos. What others may see is served with the published recipe instead. */
export const photoRoutes = new Hono<AppEnv>()

photoRoutes.put('/:id/:size', async (c) => {
  const id = param(c, 'id', uuid)
  const size = param(c, 'size', z.enum(photoSizes))
  const userId = c.get('userId')
  // A length is required, so an oversized upload is refused before it is read.
  const length = Number(c.req.header('content-length') ?? Number.NaN)
  if (!(length > 0)) throw new ApiError(411, 'length_required')
  if (length > MAX_BYTES[size]) throw new ApiError(413, 'too_large')
  const bytes = await c.req.arrayBuffer()
  const [first, second, third] = new Uint8Array(bytes)
  if (first !== 0xff || second !== 0xd8 || third !== 0xff) throw new ApiError(415, 'not_a_jpeg')

  const db = c.env.DB
  await db
    .prepare(
      `INSERT INTO photos (id, user_id, created_at, seq) VALUES (?, ?, ?, 0) ON CONFLICT (id) DO NOTHING`,
    )
    .bind(id, userId, Date.now())
    .run()
  const photo = await db.prepare('SELECT user_id FROM photos WHERE id = ?').bind(id).first()
  if (photo?.user_id !== userId) throw notFound()

  // Photos never change. A repeat upload keeps the first copy and still reports success.
  await c.env.PHOTOS.put(photoKey(userId, id, size), bytes, {
    onlyIf: { etagDoesNotMatch: '*' },
    httpMetadata: { contentType: 'image/jpeg' },
  })
  await db.batch([
    db.prepare('UPDATE users SET seq = seq + 1 WHERE id = ?').bind(userId),
    db
      .prepare(
        `UPDATE photos SET ${size === 'large' ? 'has_large' : 'has_small'} = 1,
           seq = (SELECT seq FROM users WHERE id = ?2)
         WHERE id = ?1 AND user_id = ?2`,
      )
      .bind(id, userId),
  ])
  // The meal is often saved first, and waited for this.
  await queueMealChecks(
    c.env.JOBS,
    db.prepare(`${WAITING_MEALS} AND p.photo_id = ? AND p.user_id = ?`).bind(id, userId),
  )
  return c.body(null, 204)
})

photoRoutes.get('/:id/:size', async (c) => {
  const id = param(c, 'id', uuid)
  const size = param(c, 'size', z.enum(photoSizes))
  // The key holds the owner, so nobody can ask for someone else's photo.
  const object = await c.env.PHOTOS.get(photoKey(c.get('userId'), id, size))
  if (!object) throw notFound()
  return c.body(object.body, 200, {
    'content-type': 'image/jpeg',
    'content-length': String(object.size),
    'cache-control': 'private, max-age=31536000, immutable',
  })
})
