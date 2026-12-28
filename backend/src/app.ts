import { type Context, Hono, type Next } from 'hono'
import { HTTPException } from 'hono/http-exception'
import type { AppEnv } from './env'
import { ApiError, unauthorized } from './lib/errors'
import { readAccessToken } from './lib/tokens'
import { authRoutes, meRoutes } from './routes/account'
import { draftRoutes } from './routes/draft'
import { householdRoutes, invitationRoutes } from './routes/household'
import { peopleRoutes } from './routes/people'
import { photoRoutes } from './routes/photos'
import { postRoutes } from './routes/posts'
import { publicRoutes, publishRoutes } from './routes/publishing'
import { syncRoutes } from './routes/sync'
import { webRoutes } from './routes/web'

export const app = new Hono<AppEnv>()

const clientIp = (c: Context<AppEnv>) => c.req.header('cf-connecting-ip') ?? 'local'

app.use('*', async (c, next) => {
  const { success } = await c.env.IP_LIMITER.limit({ key: clientIp(c) })
  if (!success) throw new ApiError(429, 'slow_down')
  await next()
  c.header('x-content-type-options', 'nosniff')
  c.header('strict-transport-security', 'max-age=31536000')
})

app.use('/v1/auth/*', async (c, next) => {
  const { success } = await c.env.AUTH_LIMITER.limit({ key: `auth:${clientIp(c)}` })
  if (!success) throw new ApiError(429, 'slow_down')
  await next()
})

function bearerToken(c: Context<AppEnv>): string | null {
  return c.req.header('authorization')?.match(/^Bearer (.+)$/)?.[1] ?? null
}

async function signedIn(c: Context<AppEnv>, next: Next) {
  const token = bearerToken(c)
  if (!token) throw unauthorized()
  c.set('userId', await readAccessToken(c.env, token))
  // An access token outlives account deletion by up to 30 minutes. Reads find nothing; writes stop here.
  if (c.req.method !== 'GET') {
    const active = await c.env.DB.prepare(`SELECT 1 FROM users WHERE id = ? AND status = 'active'`)
      .bind(c.get('userId'))
      .first()
    if (!active) throw unauthorized()
  }
  await next()
}

async function maybeSignedIn(c: Context<AppEnv>, next: Next) {
  const token = bearerToken(c)
  if (token) c.set('userId', await readAccessToken(c.env, token))
  await next()
}

app.route('/', webRoutes)
app.route('/v1/auth', authRoutes)
app.use('/v1/public/*', maybeSignedIn)
app.route('/v1/public', publicRoutes)
app.route('/v1/public/invitations', invitationRoutes)

const members = new Hono<AppEnv>()
members.use('*', signedIn)
members.route('/me', meRoutes)
members.route('/sync', syncRoutes)
members.route('/photos', photoRoutes)
members.route('/recipes', publishRoutes)
members.route('/draft', draftRoutes)
members.route('/household', householdRoutes)
members.route('/posts', postRoutes)
members.route('/', peopleRoutes)
app.route('/v1', members)

app.notFound((c) => c.json({ error: { code: 'not_found' } }, 404))

app.onError((error, c) => {
  if (error instanceof ApiError) {
    return c.json({ error: { code: error.code, message: error.message } }, error.status)
  }
  if (error instanceof HTTPException) return error.getResponse()
  // The route pattern, not the address, which can hold IDs or search words.
  console.error(`${c.req.method} ${c.req.routePath} failed`, error)
  // D1 being busy or restarting looks like this too, and every request is safe to repeat.
  return c.json({ error: { code: 'try_again' } }, 503)
})
