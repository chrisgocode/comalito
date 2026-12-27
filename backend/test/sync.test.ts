import { describe, expect, it } from 'vitest'
import { cleanUp } from '../src/jobs'
import { env, id, Phone, request, saveGrocery, saveMeal, savePlan, saveRecipe } from './client'

describe('pushing changes', () => {
  it('applies a repeated change once', async () => {
    const phone = await Phone.signIn()
    const save = saveRecipe()
    await phone.push(save)
    const before = await phone.pull()

    expect(await phone.push(save)).toMatchObject([{ status: 'applied' }])
    expect(await phone.pull()).toEqual(before)
  })

  it('keeps the newer recipe and stores a late edit in its history', async () => {
    const phone = await Phone.signIn()
    const first = saveRecipe({ title: 'First' })
    const { recipeId } = first
    const newer = saveRecipe({ recipeId, parentId: first.version.id, title: 'Newer' })
    const late = saveRecipe({ recipeId, parentId: first.version.id, title: 'From an old tablet' })
    await phone.push(first, newer)

    expect(await phone.push(late)).toMatchObject([{ status: 'conflict' }])
    // The reply to the first attempt may have been lost, so asking again gives the same answer.
    expect(await phone.push(late)).toMatchObject([{ status: 'conflict' }])
    expect(await phone.push(first)).toMatchObject([{ status: 'applied' }])

    const { items } = await phone.pull()
    expect(items.find((item) => item.kind === 'recipe')?.versionId).toBe(newer.version.id)
    expect(items.filter((item) => item.kind === 'version')).toHaveLength(3)
  })

  it('lets a deletion win over a later edit, and restores on request', async () => {
    const phone = await Phone.signIn()
    const save = saveRecipe()
    const { recipeId } = save
    const edit = saveRecipe({ recipeId, parentId: save.version.id })
    await phone.push(save, { type: 'recipe.delete', id: id(), recipeId })

    expect(await phone.push(edit)).toMatchObject([{ status: 'conflict' }])
    const recipe = async () => (await phone.pull()).items.find((item) => item.kind === 'recipe')
    expect((await recipe())?.deletedAt).toEqual(expect.any(Number))

    await phone.push({ type: 'recipe.restore', id: id(), recipeId })
    expect(await recipe()).toMatchObject({ deletedAt: null, versionId: save.version.id })
  })

  it('keeps the latest edit of a meal, whatever order they arrive in', async () => {
    const phone = await Phone.signIn()
    const mealId = id()
    await phone.push(
      saveMeal({ mealId, note: 'new', updatedAt: 2_000 }),
      saveMeal({ mealId, note: 'old', updatedAt: 1_000 }),
    )
    const { items } = await phone.pull()
    expect(items).toMatchObject([{ kind: 'meal', content: { note: 'new' } }])
  })

  it('keeps the last tick on a grocery, and a removed one stays away', async () => {
    const phone = await Phone.signIn()
    const { entryId } = saveGrocery()
    await phone.push(
      saveGrocery({ entryId, checked: true, updatedAt: 2_000 }),
      saveGrocery({ entryId, checked: false, updatedAt: 1_000 }),
      savePlan(),
    )
    expect((await phone.pull()).items).toMatchObject([
      { kind: 'entry', type: 'grocery', content: { checked: true }, deletedAt: null },
      { kind: 'entry', type: 'plan', content: { day: '2026-12-28' } },
    ])

    await phone.push(
      { type: 'entry.delete', id: id(), entryId },
      saveGrocery({ entryId, checked: false, updatedAt: 3_000 }),
    )
    const grocery = (await phone.pull()).items.find((item) => item.id === entryId)
    expect(grocery?.deletedAt).toEqual(expect.any(Number))
  })

  it('rejects only the broken change and applies the rest', async () => {
    const phone = await Phone.signIn()
    const newer = saveRecipe()
    newer.version.schema = 99
    const results = await phone.push({ id: id(), type: 'nonsense' }, newer, saveRecipe())
    expect(results).toMatchObject([
      { status: 'rejected', code: 'invalid' },
      { status: 'rejected', code: 'server_too_old' },
      { status: 'applied' },
    ])
  })
})

describe('schema numbers', () => {
  it('stops an old app from overwriting a newer record', async () => {
    const phone = await Phone.signIn()
    const [save, meal] = [saveRecipe(), saveMeal()]
    await phone.push(save, meal)
    await env.DB.batch([
      env.DB.prepare('UPDATE recipe_versions SET schema = 2 WHERE id = ?').bind(save.version.id),
      env.DB.prepare('UPDATE meals SET schema = 2 WHERE id = ?').bind(meal.mealId),
    ])
    const results = await phone.push(
      saveRecipe({ recipeId: save.recipeId, parentId: save.version.id }),
      saveMeal({ mealId: meal.mealId, updatedAt: 9_000 }),
    )
    expect(results).toMatchObject([{ code: 'app_too_old' }, { code: 'app_too_old' }])
  })
})

describe('pulling changes', () => {
  it('delivers every row exactly once across small pages', async () => {
    const phone = await Phone.signIn()
    await phone.push(saveRecipe(), saveMeal(), saveRecipe(), saveMeal(), saveRecipe())
    const seen: string[] = []
    let cursor = 0
    let more = true
    while (more) {
      const page = await phone.pull(cursor, 2)
      seen.push(...page.items.map((item) => item.id))
      cursor = page.cursor
      more = page.more
    }
    expect(seen).toHaveLength(8)
    expect(new Set(seen).size).toBe(8)
    expect((await phone.pull(cursor)).items).toEqual([])
  })
})

describe('ownership', () => {
  it('never shows or changes another account’s records', async () => {
    const [mine, theirs] = [await Phone.signIn(), await Phone.signIn()]
    const recipe = saveRecipe({ title: 'Mine' })
    const meal = saveMeal({ note: 'mine' })
    const grocery = saveGrocery()
    const photoId = await mine.addPhoto()
    await mine.push(recipe, meal, grocery)
    const before = await mine.pull()

    const { recipeId } = recipe
    const { mealId } = meal
    const results = await theirs.push(
      saveRecipe({ recipeId, parentId: recipe.version.id, title: 'Taken' }),
      saveMeal({ mealId, note: 'taken', updatedAt: 9_000 }),
      saveGrocery({ entryId: grocery.entryId, checked: true, updatedAt: 9_000 }),
      { type: 'recipe.delete', id: id(), recipeId },
      { type: 'meal.delete', id: id(), mealId },
      { type: 'entry.delete', id: id(), entryId: grocery.entryId },
    )
    expect(results.slice(0, 3)).toMatchObject(Array(3).fill({ status: 'rejected' }))
    expect((await theirs.send('GET', `/v1/photos/${photoId}/large`)).status).toBe(404)
    expect(
      (await theirs.send('PUT', `/v1/photos/${photoId}/large`, new Uint8Array([0xff, 0xd8, 0xff])))
        .status,
    ).toBe(404)
    expect((await theirs.pull()).items).toEqual([])
    expect(await mine.pull()).toEqual(before)
  })

  it('needs a valid access token', async () => {
    expect((await request('/v1/sync/pull')).status).toBe(401)
    expect(
      (await request('/v1/sync/pull', { headers: { authorization: 'Bearer nope' } })).status,
    ).toBe(401)
  })
})

describe('daily cleanup', () => {
  const DAY = 86_400_000

  it('erases deleted recipes and unused photos only after 30 days', async () => {
    const phone = await Phone.signIn()
    const save = saveRecipe()
    const [used, unused] = [await phone.addPhoto(), await phone.addPhoto()]
    const grocery = saveGrocery()
    await phone.push(
      save,
      saveMeal({ photoId: used }),
      grocery,
      { type: 'recipe.delete', id: id(), recipeId: save.recipeId },
      { type: 'entry.delete', id: id(), entryId: grocery.entryId },
    )
    const versions = async () =>
      (await phone.pull()).items.filter((item) => item.kind === 'version').length
    const erased = async () =>
      (await phone.pull()).items.find((item) => item.kind === 'entry')?.content
    const status = async (photo: string) =>
      (await phone.send('GET', `/v1/photos/${photo}/large`)).status

    const now = Date.now()
    await cleanUp(env, now)
    await cleanUp(env, now + 29 * DAY)
    expect([await versions(), await status(used), await status(unused)]).toEqual([1, 200, 200])
    expect(await erased()).toMatchObject({ name: 'garlic' })

    await cleanUp(env, now + 31 * DAY)
    expect([await versions(), await status(used), await status(unused)]).toEqual([0, 200, 404])
    expect(await erased()).toEqual({})
  })
})
