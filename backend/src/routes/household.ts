import { type Context, Hono } from 'hono'
import { z } from 'zod'
import type { AppEnv } from '../env'
import { ApiError, constraintFailed, notFound } from '../lib/errors'
import {
  catchUp,
  guard,
  guardFailed,
  homeFor,
  homeOf,
  leave,
  moveEntriesIn,
  refreshPlates,
} from '../lib/household'
import { photoKey, photoSizes } from '../lib/photos'
import { body, param, query } from '../lib/request'
import { householdName, personName, tableSize, uuid } from '../lib/schemas'
import { makeRefreshToken, sha256 } from '../lib/tokens'
import { notBlocked } from '../lib/visibility'
import { type Row, toItem } from './sync'

const MOST_PEOPLE = 10
const MOST_OPEN_INVITES = 10
const INVITE_LASTS = 7 * 24 * 60 * 60_000
const PAGE_LIMIT = 200

const inviteToken = z.string().regex(/^[0-9a-f]{64}$/)

/** One household for the people somebody eats with. See docs/household.md. */
export const householdRoutes = new Hono<AppEnv>()

const alreadyHome = () => new ApiError(409, 'already_in_household')
const notHome = () => new ApiError(404, 'no_household')

/** Runs a batch that starts with `guard`. Returns whether it was allowed. */
async function allowed(db: D1Database, statements: D1PreparedStatement[]) {
  try {
    await db.batch(statements)
    return true
  } catch (error) {
    if (guardFailed(error)) return false
    if (constraintFailed(error, 'household_members.user_id')) throw alreadyHome()
    throw error
  }
}

// Starting. The phone chooses the id, so asking again after a lost reply finds the same household.
householdRoutes.post('/', async (c) => {
  const input = await body(
    c,
    z.object({ id: uuid, name: householdName, you: personName, tableSize: tableSize.nullish() }),
  )
  const db = c.env.DB
  const userId = c.get('userId')
  const now = Date.now()
  const home = await homeFor(db, userId)
  if (home?.household_id === input.id) return c.body(null, 204)
  if (home) throw alreadyHome()
  try {
    await db.batch([
      db
        .prepare(
          `INSERT INTO households (id, name, table_size, started_by, seq, created_at)
           VALUES (?, ?, ?, ?, 1, ?)`,
        )
        .bind(input.id, input.name, input.tableSize ?? null, userId, now),
      db
        .prepare(
          `INSERT INTO household_members (household_id, user_id, name, joined_at, seq)
           VALUES (?1, ?2, ?3, ?4, 1)`,
        )
        .bind(input.id, userId, input.you, now),
      ...moveEntriesIn(db, userId, input.id),
    ])
  } catch (error) {
    if (constraintFailed(error, 'household_members.user_id')) throw alreadyHome()
    if (constraintFailed(error, 'households.id')) throw new ApiError(409, 'invalid')
    throw error
  }
  return c.body(null, 204)
})

const NEXT_SEQ = 'UPDATE households SET seq = seq + 1 WHERE id = ?'

// Everybody at home can change these.
householdRoutes.patch('/', async (c) => {
  const input = await body(
    c,
    z.object({ name: householdName.optional(), tableSize: tableSize.nullish() }),
  )
  const changed = await c.env.DB.prepare(
    `UPDATE households SET seq = seq + 1, name = COALESCE(?2, name), table_size = COALESCE(?3, table_size)
     WHERE id = ${homeOf('?1')} RETURNING id`,
  )
    .bind(c.get('userId'), input.name ?? null, input.tableSize ?? null)
    .first()
  if (!changed) throw notHome()
  return c.body(null, 204)
})

householdRoutes.patch('/me', async (c) => {
  const input = await body(
    c,
    z.object({ name: personName.optional(), showsPlates: z.boolean().optional() }),
  )
  const db = c.env.DB
  const userId = c.get('userId')
  const home = await homeFor(db, userId)
  if (!home) throw notHome()
  await db.batch([
    db.prepare(NEXT_SEQ).bind(home.household_id),
    db
      .prepare(
        `UPDATE household_members
         SET name = COALESCE(?3, name), shows_plates = COALESCE(?4, shows_plates),
             seq = (SELECT seq FROM households WHERE id = ?1)
         WHERE household_id = ?1 AND user_id = ?2 AND left_at IS NULL`,
      )
      .bind(
        home.household_id,
        userId,
        input.name ?? null,
        input.showsPlates === undefined ? null : Number(input.showsPlates),
      ),
    ...(input.showsPlates === undefined
      ? []
      : refreshPlates(db, homeOf('?1'), userId, { user: userId })),
  ])
  return c.body(null, 204)
})

// Leaving, or being removed by the person who started it. Doing it twice is the same as once.
householdRoutes.delete('/people/:id', async (c) => {
  const person = param(c, 'id', uuid)
  const db = c.env.DB
  const userId = c.get('userId')
  const home = await homeFor(db, userId)
  if (!home) {
    if (person === userId) return c.body(null, 204)
    throw notHome()
  }
  if (person !== userId && home.started_by !== userId) throw new ApiError(403, 'not_allowed')
  await allowed(db, leave(db, person, home.household_id))
  return c.body(null, 204)
})

// MARK: Inviting

householdRoutes.get('/invitations', async (c) => {
  const { results } = await c.env.DB.prepare(
    `SELECT i.id, i.created_at AS createdAt, i.expires_at AS expiresAt, m.name AS invitedBy
     FROM household_invites i
       LEFT JOIN household_members m ON m.household_id = i.household_id AND m.user_id = i.invited_by
     WHERE i.household_id = ${homeOf('?1')} AND i.used_at IS NULL AND i.cancelled_at IS NULL AND i.expires_at > ?2
     ORDER BY i.created_at DESC`,
  )
    .bind(c.get('userId'), Date.now())
    .all()
  return c.json({ invitations: results })
})

householdRoutes.post('/invitations', async (c) => {
  const db = c.env.DB
  const now = Date.now()
  const id = crypto.randomUUID()
  // The same 256 random bits as a session. Only the hash is kept, so the database can't open any door.
  const token = makeRefreshToken()
  const made = await db
    .prepare(
      `INSERT INTO household_invites (id, household_id, invited_by, token_hash, created_at, expires_at)
       SELECT ?2, h.id, ?1, ?3, ?4, ?5 FROM households h
       WHERE h.id = ${homeOf('?1')}
         AND (SELECT COUNT(*) FROM household_invites i WHERE i.household_id = h.id AND i.used_at IS NULL
                AND i.cancelled_at IS NULL AND i.expires_at > ?4) < ${MOST_OPEN_INVITES}
       RETURNING id`,
    )
    .bind(c.get('userId'), id, await sha256(token), now, now + INVITE_LASTS)
    .first()
  if (!made) {
    if (await homeFor(db, c.get('userId'))) throw new ApiError(409, 'too_many_invitations')
    throw notHome()
  }
  return c.json({ id, token, expiresAt: now + INVITE_LASTS }, 201)
})

householdRoutes.delete('/invitations/:id', async (c) => {
  await c.env.DB.prepare(
    `UPDATE household_invites SET cancelled_at = ?3
     WHERE id = ?2 AND household_id = ${homeOf('?1')} AND used_at IS NULL AND cancelled_at IS NULL`,
  )
    .bind(c.get('userId'), param(c, 'id', uuid), Date.now())
    .run()
  return c.body(null, 204)
})

/** SQL that is true for an invitation `i` that still lets somebody in. `?2` is now. */
const IS_OPEN = `i.used_at IS NULL AND i.cancelled_at IS NULL AND i.expires_at > ?2
  AND EXISTS (SELECT 1 FROM household_members m JOIN users u ON u.id = m.user_id AND u.status = 'active'
              WHERE m.household_id = i.household_id AND m.left_at IS NULL)`

export type Invitation = { household: string; invitedBy: string | null }

/** Says whose household it is and who sent it, and nothing else. */
export async function findInvitation(db: D1Database, token: string): Promise<Invitation | null> {
  if (!inviteToken.safeParse(token).success) return null
  return db
    .prepare(
      `SELECT h.name AS household, p.name AS invitedBy FROM household_invites i
         JOIN households h ON h.id = i.household_id
         LEFT JOIN household_members p ON p.household_id = i.household_id AND p.user_id = i.invited_by
       WHERE i.token_hash = ?1 AND ${IS_OPEN}`,
    )
    .bind(await sha256(token), Date.now())
    .first<Invitation>()
}

/** For whoever has the link, signed in or not. */
export const invitationRoutes = new Hono<AppEnv>()

invitationRoutes.get('/:token', async (c) => {
  const invitation = await findInvitation(c.env.DB, c.req.param('token'))
  if (!invitation) throw new ApiError(404, 'invitation_closed')
  c.header('cache-control', 'no-store')
  return c.json(invitation)
})

householdRoutes.post('/join', async (c) => {
  const input = await body(c, z.object({ token: inviteToken, you: personName }))
  const db = c.env.DB
  const userId = c.get('userId')
  const now = Date.now()
  const hash = await sha256(input.token)
  const [home, invite] = await Promise.all([
    homeFor(db, userId),
    db
      .prepare('SELECT household_id, used_by FROM household_invites WHERE token_hash = ?')
      .bind(hash)
      .first<{ household_id: string; used_by: string | null }>(),
  ])
  if (home) {
    // The reply to the first try was lost.
    if (invite?.used_by === userId && invite.household_id === home.household_id) {
      return c.json({ id: home.household_id })
    }
    throw alreadyHome()
  }
  // Used, expired, cancelled, full and blocked all read the same. The difference is nobody's business.
  const closed = new ApiError(404, 'invitation_closed')
  if (!invite) throw closed
  const household = invite.household_id
  const joined = await allowed(db, [
    guard(
      db,
      `(SELECT u.id FROM users u JOIN household_invites i ON i.token_hash = ?3
        WHERE u.id = ?1 AND u.status = 'active' AND ${IS_OPEN}
          AND (SELECT COUNT(*) FROM household_members m WHERE m.household_id = i.household_id AND m.left_at IS NULL)
              < ${MOST_PEOPLE}
          AND NOT EXISTS (SELECT 1 FROM household_members m WHERE m.household_id = i.household_id
                            AND m.left_at IS NULL AND NOT ${notBlocked('?1', 'm.user_id')}))`,
      userId,
      now,
      hash,
    ),
    db
      .prepare('UPDATE household_invites SET used_by = ?, used_at = ? WHERE token_hash = ?')
      .bind(userId, now, hash),
    db
      .prepare(
        `INSERT INTO household_members (household_id, user_id, name, joined_at, seq)
         VALUES (?1, ?2, ?3, ?4, (SELECT seq + 1 FROM households WHERE id = ?1))
         ON CONFLICT (household_id, user_id) DO UPDATE
         SET name = excluded.name, joined_at = excluded.joined_at, left_at = NULL, shows_plates = 1,
             seq = excluded.seq`,
      )
      .bind(household, userId, input.you, now),
    catchUp(db, household, 'household_members'),
    ...moveEntriesIn(db, userId, household),
  ])
  if (!joined) throw closed
  return c.json({ id: household })
})

// MARK: Reading

const TABLES = {
  person: `SELECT user_id AS id, name, shows_plates, joined_at, left_at, seq
           FROM household_members t WHERE t.household_id = ?1`,
  version: `SELECT v.id, v.recipe_id, v.parent_id, v.schema, v.content, v.reason, v.created_at, t.seq,
              COALESCE(v.author_id, v.user_id) AS author_id,
              (SELECT name FROM household_members WHERE household_members.user_id = COALESCE(v.author_id, v.user_id)
               ORDER BY household_id = ?1 DESC, joined_at DESC LIMIT 1) AS author_name
            FROM household_versions t JOIN recipe_versions v ON v.id = t.version_id
              JOIN household_recipes r ON r.household_id = t.household_id AND r.recipe_id = t.recipe_id
                AND r.removed_at IS NULL
            WHERE t.household_id = ?1`,
  recipe: `SELECT t.recipe_id AS id, r.user_id AS owner_id, r.version_id, r.created_at, r.updated_at, t.removed_at,
             t.replaced_by, t.seq
           FROM household_recipes t LEFT JOIN recipes r ON r.id = t.recipe_id AND t.removed_at IS NULL
           WHERE t.household_id = ?1`,
  plate: `SELECT meal_id AS id, user_id, recipe_id, photo_id, crop, title, cooked_at, removed_at, seq
          FROM household_plates t WHERE t.household_id = ?1`,
  entry: `SELECT id, type, schema, content, updated_at, deleted_at, seq FROM entries t WHERE t.user_id = ?1`,
} as const

householdRoutes.get('/pull', async (c) => {
  const input = query(
    c,
    z.object({
      household: uuid.optional(),
      after: z.coerce.number().int().min(0).default(0),
      limit: z.coerce.number().int().min(1).max(PAGE_LIMIT).default(PAGE_LIMIT),
    }),
  )
  const db = c.env.DB
  const userId = c.get('userId')
  const find = db
    .prepare(
      `SELECT id, name, table_size, started_by, seq FROM households WHERE id = ${homeOf('?1')}`,
    )
    .bind(userId)
  const epoch = c.env.SYNC_EPOCH
  const home = await find.first<Row>()
  if (!home) return c.json({ epoch, household: null, cursor: 0, more: false, items: [] })
  // A phone that comes from another household starts at the beginning of this one.
  const after = input.household === home.id ? input.after : 0
  // While somebody shops, phones ask every few seconds. Nothing new costs only the row above.
  if (after === home.seq) {
    return c.json({ epoch, household: toItem(home), cursor: after, more: false, items: [] })
  }

  // One batch, so the counter and every table are read at the same moment, and only by somebody who is still there.
  const kinds = Object.keys(TABLES) as (keyof typeof TABLES)[]
  const [now, ...tables] = await db.batch<Row>([
    find,
    ...kinds.map((kind) =>
      db
        .prepare(`${TABLES[kind]} AND t.seq > ?2 AND ${homeOf('?4')} = ?1 ORDER BY t.seq LIMIT ?3`)
        .bind(home.id, after, input.limit + 1, userId),
    ),
  ])
  const current = now?.results[0]
  if (!current || current.id !== home.id) throw new ApiError(503, 'try_again')
  const rows = tables
    .flatMap((table, index) => table.results.map((row) => ({ kind: kinds[index], row })))
    .sort((a, b) => a.row.seq - b.row.seq)
  const page = rows.slice(0, input.limit)
  const more = rows.length > page.length
  return c.json({
    epoch,
    household: toItem(current),
    // Everything up to the counter was read with it. Unlike a person's own stream, this one is asked for so often
    // that rows it skips (an old version, a changed name) must not make every answer look like news.
    cursor: more ? (page.at(-1)?.row.seq ?? after) : current.seq,
    more,
    items: page.map(({ kind, row }) => ({ kind, ...toItem(row) })),
  })
})

/** A photo on somebody's plate. Readable for as long as the plate is shown to the household the reader is in. */
householdRoutes.get('/plates/:id/:size', async (c: Context<AppEnv>) => {
  const id = param(c, 'id', uuid)
  const size = param(c, 'size', z.enum(photoSizes))
  const plate = await c.env.DB.prepare(
    `SELECT user_id, photo_id FROM household_plates
     WHERE meal_id = ?2 AND household_id = ${homeOf('?1')} AND removed_at IS NULL AND photo_id IS NOT NULL`,
  )
    .bind(c.get('userId'), id)
    .first<{ user_id: string; photo_id: string }>()
  const photo = plate && (await c.env.PHOTOS.get(photoKey(plate.user_id, plate.photo_id, size)))
  if (!photo) throw notFound()
  return c.body(photo.body, 200, {
    'content-type': 'image/jpeg',
    'content-length': String(photo.size),
    'cache-control': 'private, no-store',
  })
})
