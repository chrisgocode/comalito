import { Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv, Env } from '../env'
import { exchangeCode, verifyIdentityToken } from '../lib/apple'
import { ApiError, constraintFailed, notFound, unauthorized } from '../lib/errors'
import { homeFor, leave } from '../lib/household'
import { checkText } from '../lib/moderation'
import { body } from '../lib/request'
import { handle } from '../lib/schemas'
import { ACCESS_TOKEN_SECONDS, makeAccessToken, makeRefreshToken, sha256 } from '../lib/tokens'

/** Signing in and out. These run before there is an access token. */
export const authRoutes = new Hono<AppEnv>()

authRoutes.post('/apple', async (c) => {
  const input = await body(
    c,
    z.object({
      identityToken: z.string().max(10_000),
      nonce: z.string().min(16).max(200),
      authorizationCode: z.string().max(2000),
    }),
  )
  const appleId = await verifyIdentityToken(c.env, input.identityToken, input.nonce)
  const session = await signIn(c.env, appleId)
  // Only needed later, to revoke access. A failure here must not stop anyone from signing in.
  c.executionCtx.waitUntil(rememberAppleToken(c.env, session.user.id, input.authorizationCode))
  return c.json(session)
})

authRoutes.post('/dev', async (c) => {
  const host = new URL(c.req.url).hostname
  if (c.env.ENVIRONMENT !== 'local' || !['localhost', '127.0.0.1'].includes(host)) throw notFound()
  const { name } = await body(c, z.object({ name: z.string().min(1).max(40) }))
  return c.json(await signIn(c.env, `dev:${name}`))
})

authRoutes.post('/refresh', async (c) => {
  const { refreshToken } = await body(c, z.object({ refreshToken: z.string().max(200) }))
  const session = await c.env.DB.prepare(
    `UPDATE sessions SET last_used_at = ?1
     WHERE token_hash = ?2 AND user_id IN (SELECT id FROM users WHERE status = 'active') RETURNING user_id`,
  )
    .bind(Date.now(), await sha256(refreshToken))
    .first<{ user_id: string }>()
  if (!session) throw new ApiError(401, 'signed_out')
  return c.json({
    accessToken: await makeAccessToken(c.env, session.user_id),
    expiresIn: ACCESS_TOKEN_SECONDS,
  })
})

authRoutes.post('/signout', async (c) => {
  const { refreshToken } = await body(c, z.object({ refreshToken: z.string().max(200) }))
  await c.env.DB.prepare('DELETE FROM sessions WHERE token_hash = ?')
    .bind(await sha256(refreshToken))
    .run()
  return c.body(null, 204)
})

type User = { id: string; name: string | null; handle: string | null }

async function signIn(env: Env, appleId: string) {
  const now = Date.now()
  const refreshToken = makeRefreshToken()
  await env.DB.prepare(
    'INSERT INTO users (id, apple_sub, created_at) VALUES (?, ?, ?) ON CONFLICT (apple_sub) DO NOTHING',
  )
    .bind(crypto.randomUUID(), appleId, now)
    .run()
  const user = await env.DB.prepare(
    `SELECT id, name, handle FROM users WHERE apple_sub = ? AND status = 'active'`,
  )
    .bind(appleId)
    .first<User>()
  // Deleted in this very moment. Trying again starts a new account.
  if (!user) throw new ApiError(409, 'account_deleting')
  await env.DB.prepare(
    'INSERT INTO sessions (id, user_id, token_hash, created_at, last_used_at) VALUES (?1, ?2, ?3, ?4, ?4)',
  )
    .bind(crypto.randomUUID(), user.id, await sha256(refreshToken), now)
    .run()
  return {
    accessToken: await makeAccessToken(env, user.id),
    expiresIn: ACCESS_TOKEN_SECONDS,
    refreshToken,
    user,
  }
}

async function rememberAppleToken(env: Env, userId: string, code: string) {
  try {
    const token = await exchangeCode(env, code)
    if (!token) return
    await env.DB.prepare('UPDATE users SET apple_refresh_token = ? WHERE id = ?')
      .bind(token, userId)
      .run()
  } catch (error) {
    console.error('Could not store the Apple token', error)
  }
}

export const meRoutes = new Hono<AppEnv>()

meRoutes.get('/', async (c) => {
  const user = await c.env.DB.prepare('SELECT id, name, handle FROM users WHERE id = ?')
    .bind(c.get('userId'))
    .first<User>()
  if (!user) throw unauthorized()
  return c.json(user)
})

meRoutes.patch('/', async (c) => {
  const input = await body(
    c,
    z.object({ name: z.string().trim().min(1).max(50), handle: handle.nullish() }),
  )
  // Names show up everywhere at once, so they are checked before they are saved.
  let refusal: string | null
  try {
    refusal = await checkText(c.env, `${input.name}\n${input.handle ?? ''}`)
  } catch (error) {
    console.error('Name check failed', error)
    throw new ApiError(503, 'check_unavailable')
  }
  if (refusal) throw new ApiError(422, refusal)
  try {
    const user = await c.env.DB.prepare(
      `UPDATE users SET name = ?, handle = COALESCE(?, handle) WHERE id = ? AND status = 'active'
       RETURNING id, name, handle`,
    )
      .bind(input.name, input.handle ?? null, c.get('userId'))
      .first<User>()
    if (!user) throw unauthorized()
    return c.json(user)
  } catch (error) {
    if (constraintFailed(error, 'users.handle')) throw new ApiError(409, 'handle_taken')
    throw error
  }
})

/** Everything disappears for other people now, and the same Apple Account can start over at once. The job erases the rest, and cron makes sure it finishes. */
meRoutes.delete('/', async (c) => {
  const userId = c.get('userId')
  // Somebody added to a household in this very moment is taken out by the job.
  const home = await homeFor(c.env.DB, userId)
  await c.env.DB.batch([
    ...(home ? leave(c.env.DB, userId, home.household_id, { erases: true }) : []),
    c.env.DB.prepare(
      `UPDATE users SET status = 'deleting', deleting_at = ?, apple_sub = 'deleted:' || id, name = NULL, handle = NULL
       WHERE id = ? AND status = 'active'`,
    ).bind(Date.now(), userId),
    c.env.DB.prepare('DELETE FROM sessions WHERE user_id = ?').bind(userId),
  ])
  await c.env.JOBS.send({ type: 'delete-account', userId })
  return c.body(null, 204)
})
