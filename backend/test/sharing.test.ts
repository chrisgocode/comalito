import { beforeAll, describe, expect, it } from 'vitest'
import type { Env } from '../src/env'
import { runJob } from '../src/jobs'
import { env, finishCheck, id, Phone, request, saveGrocery, saveRecipe } from './client'

type PublicRecipe = {
  recipeId: string
  versionId: string
  author: { id: string; following: boolean }
  content: { title: string }
  forkedFrom: { name: string; content: { title: string } | null } | null
}
const isPublic = async (recipeId: string, phone?: Phone) =>
  (await (phone?.send('GET', `/v1/public/${recipeId}`) ?? request(`/v1/public/${recipeId}`)))
    .status === 200
const feed = async (phone: Phone) =>
  (await phone.get<{ recipes: PublicRecipe[] }>('/v1/feed')).recipes.map(
    (recipe) => recipe.recipeId,
  )

describe('publishing', () => {
  let rosa: Phone
  beforeAll(async () => {
    rosa = await Phone.withProfile('Rosa')
  })

  it('shows a recipe, its photo and its page only after the check', async () => {
    const save = saveRecipe({ title: 'Salsa <b>verde</b>' })
    const photoId = await rosa.addPhoto()
    await rosa.push(save)
    expect(await isPublic(save.recipeId)).toBe(false)
    expect((await rosa.requestPublish(save, photoId)).status).toBe(202)
    await finishCheck(save.recipeId)

    expect(await isPublic(save.recipeId)).toBe(true)
    const photo = await request(`/v1/public/${save.recipeId}/photo/small`)
    expect(photo.headers.get('content-type')).toBe('image/jpeg')
    await photo.arrayBuffer()
    const page = await (await request(`/r/${save.recipeId}`)).text()
    expect(page).toContain('Salsa &lt;b&gt;verde&lt;/b&gt;')
    expect(await rosa.publicationOf(save.recipeId)).toMatchObject({ state: 'public' })
  })

  it('refuses contact details and says so to the author only', async () => {
    const save = saveRecipe({ notes: 'Call me at (512) 555-0147 about the chiles' })
    await rosa.publish(save)
    expect(await isPublic(save.recipeId)).toBe(false)
    expect(await rosa.publicationOf(save.recipeId)).toMatchObject({
      state: 'refused',
      refusal: 'contact_details',
    })
  })

  it('keeps the approved version up when a later one is refused', async () => {
    const good = saveRecipe()
    await rosa.publish(good)
    const bad = saveRecipe({
      recipeId: good.recipeId,
      parentId: good.version.id,
      notes: 'More at www.example.com',
    })
    await rosa.publish(bad)
    const shown = await (await request(`/v1/public/${good.recipeId}`)).json<PublicRecipe>()
    expect(shown.versionId).toBe(good.version.id)
  })

  it('ignores the answer for a submission that was withdrawn', async () => {
    const save = saveRecipe()
    await rosa.push(save)
    await env.DB.batch([
      env.DB.prepare(
        `INSERT INTO publications (recipe_id, user_id, state, pending_id, pending_version_id, pending_changes, updated_at, seq)
         VALUES (?, ?, 'checking', 'old', ?, '[]', 0, 0)`,
      ).bind(save.recipeId, rosa.userId, save.version.id),
    ])
    await rosa.send('DELETE', `/v1/recipes/${save.recipeId}/publish`)
    await runJob(env, { type: 'check', recipeId: save.recipeId, pendingId: 'old' })
    expect(await isPublic(save.recipeId)).toBe(false)
  })

  it('stops showing it at once when made private or deleted', async () => {
    const [first, second] = [saveRecipe(), saveRecipe()]
    await rosa.publish(first)
    await rosa.publish(second)
    await rosa.send('DELETE', `/v1/recipes/${first.recipeId}/publish`)
    await rosa.push({ type: 'recipe.delete', id: id(), recipeId: second.recipeId })
    expect([await isPublic(first.recipeId), await isPublic(second.recipeId)]).toEqual([
      false,
      false,
    ])
  })

  it('needs a name and handle, and a recipe that belongs to you', async () => {
    const nameless = await Phone.signIn()
    const own = saveRecipe()
    await nameless.push(own)
    expect((await nameless.requestPublish(own)).status).toBe(409)

    const theirs = saveRecipe()
    await nameless.push(theirs)
    expect((await rosa.requestPublish(theirs)).status).toBe(409)
  })
})

describe('a recipe saved from a page', () => {
  it('stays private, since it is somebody else’s', async () => {
    const rosa = await Phone.withProfile('Rosa')
    const saved = saveRecipe({ link: 'https://www.example.com/fajitas' })
    await rosa.push(saved)
    const reply = await rosa.requestPublish(saved)
    expect(reply.status).toBe(403)
    expect(await isPublic(saved.recipeId)).toBe(false)
  })
})

describe('the automatic check', () => {
  /** Stands in for Workers AI: Llama Guard's verdict on text, Clef's probability for every photo question. */
  const withAI = (safeText: boolean, photoRisk: number) =>
    ({
      ...env,
      AI: {
        async run(model: string, input: { questions?: Record<string, unknown> }) {
          if (model.includes('llama-guard')) return { response: { safe: safeText } }
          const ids = Object.keys(input.questions ?? {})
          return { answers: Object.fromEntries(ids.map((key) => [key, { noul: photoRisk }])) }
        },
      },
    }) as unknown as Env

  async function outcome(using: Env) {
    const phone = await Phone.withProfile('Lupe')
    const save = saveRecipe()
    const photoId = await phone.addPhoto()
    await phone.push(save)
    // Written directly, so the local queue consumer can't approve it first.
    await env.DB.prepare(
      `INSERT INTO publications (recipe_id, user_id, state, pending_id, pending_version_id, pending_changes, pending_photo_id, updated_at, seq)
       VALUES (?, ?, 'checking', 'now', ?, '[]', ?, 0, 1)`,
    )
      .bind(save.recipeId, phone.userId, save.version.id, photoId)
      .run()
    const failed = await finishCheck(save.recipeId, using).then(
      () => false,
      () => true,
    )
    const publication = await phone.publicationOf(save.recipeId)
    return { failed, state: publication?.state, refusal: publication?.refusal }
  }

  it.each([
    ['safe', withAI(true, 0.02), { failed: false, state: 'public', refusal: null }],
    [
      'unsafe words',
      withAI(false, 0.02),
      { failed: false, state: 'refused', refusal: 'unsafe_text' },
    ],
    [
      'unsafe photo',
      withAI(true, 0.9),
      { failed: false, state: 'refused', refusal: 'unsafe_photo' },
    ],
    // Nothing goes public unchecked: a deployed Worker without a working check leaves it waiting.
    [
      'check down',
      { ...env, ENVIRONMENT: 'production' } as Env,
      { failed: true, state: 'checking', refusal: null },
    ],
  ])('%s', async (_name, using, expected) => {
    expect(await outcome(using)).toEqual(expected)
  })
})

describe('people', () => {
  it('shows followed people’s recipes, newest first, and stops after a block', async () => {
    const [ana, beto] = [await Phone.withProfile('Ana'), await Phone.withProfile('Beto')]
    const [first, second] = [saveRecipe(), saveRecipe()]
    await ana.publish(first)
    await ana.publish(second)
    expect(await feed(beto)).toEqual([])
    expect((await beto.send('PUT', `/v1/people/${ana.userId}/follow`)).status).toBe(204)
    expect(await feed(beto)).toEqual([second.recipeId, first.recipeId])
    const shown = await beto.get<PublicRecipe>(`/v1/public/${first.recipeId}`)
    expect(shown.author).toMatchObject({ id: ana.userId, following: true })

    await ana.send('PUT', `/v1/people/${beto.userId}/block`)
    expect(await feed(beto)).toEqual([])
    expect(await isPublic(first.recipeId, beto)).toBe(false)
    expect((await beto.send('GET', `/v1/people/${ana.userId}`)).status).toBe(404)
    expect((await beto.send('PUT', `/v1/people/${ana.userId}/follow`)).status).toBe(404)
    expect((await ana.send('GET', `/v1/people/${beto.userId}`)).status).toBe(404)
    // Unblocking doesn't bring the following back.
    await ana.send('DELETE', `/v1/people/${beto.userId}/block`)
    expect(await feed(beto)).toEqual([])
  })

  it('credits a copy of a public recipe, but not of a private one', async () => {
    const [ana, beto] = [await Phone.withProfile('Ana'), await Phone.withProfile('Beto')]
    const [open, secret] = [saveRecipe({ title: 'Open' }), saveRecipe({ title: 'Secret' })]
    await ana.publish(open)
    await ana.push(secret)
    const forkOf = (save: typeof open) =>
      saveRecipe({
        title: 'Mine now',
        forkedFrom: { recipeId: save.recipeId, versionId: save.version.id },
      })
    const [credited, uncredited] = [forkOf(open), forkOf(secret)]
    await beto.publish(credited)
    await beto.publish(uncredited)

    const read = (recipeId: string, phone: Phone) =>
      phone.get<PublicRecipe>(`/v1/public/${recipeId}`)
    expect((await read(credited.recipeId, beto)).forkedFrom).toMatchObject({
      name: 'Ana',
      content: { title: 'Open' },
    })
    expect((await read(uncredited.recipeId, beto)).forkedFrom).toBeNull()

    // Once the original is private again, only its author may see what it said.
    await ana.send('DELETE', `/v1/recipes/${open.recipeId}/publish`)
    expect((await read(credited.recipeId, beto)).forkedFrom?.content).toBeNull()
    expect((await read(credited.recipeId, ana)).forkedFrom?.content?.title).toBe('Open')
  })

  it('hides a recipe once three different people report it', async () => {
    const author = await Phone.withProfile('Author')
    const save = saveRecipe()
    await author.publish(save)
    const report = { userId: author.userId, recipeId: save.recipeId, reason: 'dangerous' }
    const [one, two, three] = [await Phone.signIn(), await Phone.signIn(), await Phone.signIn()]
    for (const phone of [one, one, one, two]) await phone.send('POST', '/v1/reports', report)
    expect(await isPublic(save.recipeId)).toBe(true)
    await three.send('POST', '/v1/reports', report)
    expect(await isPublic(save.recipeId)).toBe(false)
  })
})

describe('deleting an account', () => {
  it('hides everything at once, then erases it and the name on copies', async () => {
    const [ana, beto] = [await Phone.withProfile('Ana'), await Phone.withProfile('Beto')]
    const original = saveRecipe()
    const photoId = await ana.addPhoto()
    await ana.push(saveGrocery())
    await ana.publish(original, photoId)
    const copy = saveRecipe({
      forkedFrom: { recipeId: original.recipeId, versionId: original.version.id },
    })
    await beto.push(copy)
    const { cursor } = await beto.pull()

    expect((await ana.send('DELETE', '/v1/me')).status).toBe(204)
    expect(await isPublic(original.recipeId)).toBe(false)
    expect((await ana.send('POST', '/v1/sync/push', { changes: [saveRecipe()] })).status).toBe(401)
    const refresh = await request('/v1/auth/refresh', {
      method: 'POST',
      body: JSON.stringify({ refreshToken: ana.refreshToken }),
    })
    expect(refresh.status).toBe(401)

    await runJob(env, { type: 'delete-account', userId: ana.userId })
    expect((await env.PHOTOS.list({ prefix: `photos/${ana.userId}/` })).objects).toEqual([])
    expect((await ana.pull()).items).toEqual([])
    // The person with the copy hears about it through ordinary sync, and keeps the recipe.
    expect((await beto.pull(cursor)).items).toMatchObject([
      {
        kind: 'recipe',
        id: copy.recipeId,
        forkedRecipeId: null,
        forkedName: null,
        deletedAt: null,
      },
    ])

    const account = () =>
      env.DB.prepare('SELECT 1 FROM users WHERE id = ?').bind(ana.userId).first()
    expect(await account()).not.toBeNull()
    await env.DB.prepare('UPDATE users SET deleting_at = 0 WHERE id = ?').bind(ana.userId).run()
    await runJob(env, { type: 'delete-account', userId: ana.userId })
    expect(await account()).toBeNull()
  })

  it('lets the same person start over at once, with the same handle', async () => {
    const name = id().slice(0, 12)
    const profile = { name: 'Ana', handle: `ana_${id().slice(0, 6)}` }
    const before = await Phone.signIn(name)
    await before.send('PATCH', '/v1/me', profile)
    await before.push(saveRecipe())
    expect((await before.send('DELETE', '/v1/me')).status).toBe(204)

    const after = await Phone.signIn(name)
    expect(after.userId).not.toBe(before.userId)
    expect((await after.send('PATCH', '/v1/me', profile)).status).toBe(200)
    const recipe = saveRecipe()
    await after.push(recipe)
    await runJob(env, { type: 'delete-account', userId: before.userId })
    const recipes = (await after.pull()).items.filter((item) => item.kind === 'recipe')
    expect(recipes).toMatchObject([{ id: recipe.recipeId }])
  })
})
