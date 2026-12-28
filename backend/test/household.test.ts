import { describe, expect, it } from 'vitest'
import { runJob } from '../src/jobs'
import {
  env,
  id,
  Phone,
  putInCookbook,
  request,
  saveGrocery,
  saveMeal,
  savePlan,
  saveRecipe,
} from './client'

/** Elena started it. Beto and Rosa came later. */
async function kitchen() {
  const [elena, beto, rosa] = [await Phone.signIn(), await Phone.signIn(), await Phone.signIn()]
  const household = await elena.startHousehold('Elena')
  for (const [phone, name] of [
    [beto, 'Beto'],
    [rosa, 'Rosa'],
  ] as const) {
    expect((await phone.join((await elena.invite()).token, name)).status).toBe(200)
  }
  return { household, elena, beto, rosa }
}

type Items = Awaited<ReturnType<Phone['pull']>>['items']
const of = (items: Items, kind: string) => items.filter((item) => item.kind === kind)

/** Puts a recipe with an earlier version in the cookbook. */
async function shared(owner: Phone) {
  const first = saveRecipe({ title: 'With a secret' })
  const now = saveRecipe({
    recipeId: first.recipeId,
    parentId: first.version.id,
    title: 'Pozole rojo',
  })
  const results = await owner.push(first, now, putInCookbook(first.recipeId))
  expect(results.every((result) => result.status === 'applied')).toBe(true)
  return { recipeId: first.recipeId, before: first.version.id, versionId: now.version.id }
}

describe('joining', () => {
  it('lets in one person per invitation, and only once', async () => {
    const elena = await Phone.signIn()
    const [beto, stranger] = [await Phone.signIn(), await Phone.signIn()]
    const household = await elena.startHousehold()
    const { token } = await elena.invite()

    const seen = await request(`/v1/public/invitations/${token}`)
    expect(await seen.json()).toEqual({ household: 'Casa Marín', invitedBy: 'Elena' })

    expect((await beto.join(token, 'Beto')).status).toBe(200)
    // The reply was lost, so the phone asks again.
    expect((await beto.join(token, 'Beto')).status).toBe(200)
    expect((await stranger.join(token, 'X')).status).toBe(404)
    expect((await request(`/v1/public/invitations/${token}`)).status).toBe(404)
    expect((await request(`/h/${token}`)).status).toBe(404)

    const { items } = await beto.home()
    expect(of(items, 'person')).toMatchObject([{ name: 'Elena' }, { name: 'Beto', leftAt: null }])
    expect((await stranger.home(household)).household).toBeNull()
  })

  it('refuses with the same words, whatever the reason', async () => {
    const { elena, beto } = await kitchen()
    const cancelled = await elena.invite()
    await beto.send('DELETE', `/v1/household/invitations/${cancelled.id}`)
    const expired = await elena.invite()
    await env.DB.prepare('UPDATE household_invites SET expires_at = 1 WHERE id = ?')
      .bind(expired.id)
      .run()
    const blocked = await Phone.signIn()
    await beto.send('PUT', `/v1/people/${blocked.userId}/block`)

    const attempts = [
      [await Phone.signIn(), cancelled.token],
      [await Phone.signIn(), expired.token],
      [blocked, (await elena.invite()).token],
      [await Phone.signIn(), 'a'.repeat(64)],
    ] as const
    for (const [phone, token] of attempts) {
      const response = await phone.join(token, 'X')
      expect(response.status).toBe(404)
      expect(await response.json()).toMatchObject({ error: { code: 'invitation_closed' } })
    }
  })

  it('stops at ten people, also when two arrive together', async () => {
    const elena = await Phone.signIn()
    const household = await elena.startHousehold()
    await env.DB.batch(
      Array.from({ length: 8 }, () =>
        env.DB.prepare(
          'INSERT INTO household_members (household_id, user_id, name, joined_at, seq) VALUES (?, ?, ?, 1, 1)',
        ).bind(household, id(), 'Guest'),
      ),
    )
    const [first, second] = [await elena.invite(), await elena.invite()]
    const [beto, rosa] = [await Phone.signIn(), await Phone.signIn()]
    const statuses = await Promise.all([
      beto.join(first.token, 'Beto').then((response) => response.status),
      rosa.join(second.token, 'Rosa').then((response) => response.status),
    ])
    expect(statuses.sort()).toEqual([200, 404])
  })

  it('allows one household at a time', async () => {
    const { elena, beto } = await kitchen()
    const other = await Phone.signIn()
    await other.startHousehold()
    expect((await beto.join((await other.invite()).token, 'Beto')).status).toBe(409)
    expect(
      (await elena.send('POST', '/v1/household', { id: id(), name: 'B', you: 'E' })).status,
    ).toBe(409)
  })

  it('brings their groceries and plans along', async () => {
    const elena = await Phone.signIn()
    const beto = await Phone.signIn()
    const [milk, dinner] = [saveGrocery(), savePlan()]
    await beto.push(milk, dinner)
    await elena.startHousehold()
    await beto.join((await elena.invite()).token, 'Beto')

    const entries = of((await elena.home()).items, 'entry')
    expect(entries.map((item) => item.id).sort()).toEqual([milk.entryId, dinner.entryId].sort())
    expect(entries.find((item) => item.id === milk.entryId)?.content).toMatchObject({
      addedBy: beto.userId,
    })
    expect(of((await beto.pull()).items, 'entry')).toEqual([])
  })
})

describe('the shared list', () => {
  it('keeps a correction and a tick made at the same time', async () => {
    const { elena, beto, rosa } = await kitchen()
    const milk = saveGrocery({ amount: '1 gallon', checkedAt: 1_000 })
    await elena.push(milk)
    const { entryId } = milk
    await rosa.push(
      saveGrocery({ entryId, amount: '2 gallons', checkedAt: 1_000, updatedAt: 3_000 }),
    )
    // Beto was offline in the shop and still has the old amount.
    await beto.push(
      saveGrocery({
        entryId,
        amount: '1 gallon',
        checked: true,
        checkedAt: 2_000,
        updatedAt: 1_000,
      }),
    )

    const { items } = await elena.home()
    expect(of(items, 'entry')).toMatchObject([
      {
        content: {
          amount: '2 gallons',
          checked: true,
          addedBy: elena.userId,
          changedBy: rosa.userId,
          checkedBy: beto.userId,
        },
      },
    ])
  })

  it('doesn’t let a phone whose clock is ahead win for ever', async () => {
    const { elena, beto } = await kitchen()
    const { entryId } = saveGrocery()
    await elena.push(saveGrocery({ entryId, amount: '1', updatedAt: Date.now() + 86_400_000 }))
    await new Promise((resolve) => setTimeout(resolve, 5))
    await beto.push(saveGrocery({ entryId, amount: '2', updatedAt: Date.now() }))
    expect(of((await elena.home()).items, 'entry')).toMatchObject([{ content: { amount: '2' } }])
  })

  it('reads page by page, then says nothing is new', async () => {
    const { household, elena, beto } = await kitchen()
    await elena.push(saveGrocery(), saveGrocery(), savePlan(), saveGrocery())
    await shared(elena)
    const seen: string[] = []
    let cursor = 0
    let more = true
    while (more) {
      const page = await beto.home(household, cursor, 2)
      seen.push(...page.items.map((item) => item.id))
      cursor = page.cursor
      more = page.more
    }
    expect(seen).toHaveLength(3 + 4 + 2)
    expect(new Set(seen).size).toBe(seen.length)
    expect(await beto.home(household, cursor)).toMatchObject({ cursor, more: false, items: [] })
  })
})

describe('our cookbook', () => {
  it('shows a recipe as it is now, and not what it was before', async () => {
    const { elena, beto } = await kitchen()
    const mine = saveRecipe({ title: 'Only mine' })
    await elena.push(mine)
    const { recipeId, versionId } = await shared(elena)

    const { items } = await beto.home()
    expect(of(items, 'recipe')).toMatchObject([{ id: recipeId, ownerId: elena.userId, versionId }])
    expect(of(items, 'version').map((item) => item.id)).toEqual([versionId])
    expect(JSON.stringify(items)).not.toContain('secret')
    expect(JSON.stringify(items)).not.toContain('Only mine')
  })

  it('lets everybody change it, with their name on the change', async () => {
    const { elena, beto, rosa } = await kitchen()
    const { recipeId, versionId } = await shared(elena)
    const edit = saveRecipe({ recipeId, parentId: versionId, title: 'Pozole verde' })
    expect(await beto.push(edit)).toMatchObject([{ status: 'applied' }])
    // Rosa hadn't seen it yet. Hers is kept in the history.
    const late = saveRecipe({ recipeId, parentId: versionId, title: 'Pozole blanco' })
    expect(await rosa.push(late)).toMatchObject([{ status: 'conflict' }])
    expect(await rosa.push(late)).toMatchObject([{ status: 'conflict' }])

    for (const items of [(await rosa.home()).items, (await elena.pull()).items]) {
      expect(of(items, 'recipe')).toMatchObject([{ id: recipeId, versionId: edit.version.id }])
      const saved = of(items, 'version').find((item) => item.id === edit.version.id)
      expect(saved).toMatchObject({ authorId: beto.userId, authorName: 'Beto' })
    }
  })

  it('leaves publishing, deleting and taking out to the person it belongs to', async () => {
    const { elena, beto } = await kitchen()
    const { recipeId } = await shared(elena)
    await beto.push({ type: 'recipe.delete', id: id(), recipeId }, putInCookbook(recipeId, false))
    expect(
      (await beto.send('POST', `/v1/recipes/${recipeId}/publish`, { versionId: id(), changes: [] }))
        .status,
    ).not.toBe(202)
    expect(of((await beto.home()).items, 'recipe')).toMatchObject([
      { id: recipeId, removedAt: null },
    ])

    await elena.push(putInCookbook(recipeId, false))
    const { items } = await beto.home()
    expect(of(items, 'recipe')).toMatchObject([
      { id: recipeId, removedAt: expect.any(Number), versionId: null },
    ])
    expect(of(items, 'version')).toEqual([])
    const [result] = await beto.push(saveRecipe({ recipeId }))
    expect(result).toMatchObject({ status: 'rejected', code: 'not_found' })
  })
})

describe('plates', () => {
  it('shows a photo, a name and a day, and never the stars or the note', async () => {
    const { elena, beto } = await kitchen()
    const { recipeId } = await shared(elena)
    const cookedAt = Date.now() + 1_000
    const photoId = await beto.addPhoto()
    const meal = saveMeal({ recipeId, photoId, cookedAt, note: 'too salty' })
    const own = saveMeal({ cookedAt })
    const before = saveMeal({ recipeId, cookedAt: 1_000 })
    const hidden = saveMeal({ recipeId, cookedAt, hidden: true })
    await beto.push(meal, own, before, { ...hidden, schema: 3 })

    const { items } = await elena.home()
    expect(of(items, 'plate')).toEqual([
      {
        kind: 'plate',
        id: meal.mealId,
        userId: beto.userId,
        recipeId,
        photoId,
        crop: null,
        title: 'Pozole',
        cookedAt,
        removedAt: null,
      },
    ])
    const photo = `/v1/household/plates/${meal.mealId}/small`
    expect((await elena.send('GET', photo)).status).toBe(200)
    expect((await (await Phone.signIn()).send('GET', photo)).status).toBe(404)
  })

  it('takes them away when they are switched off, and back', async () => {
    const { elena, beto } = await kitchen()
    const { recipeId } = await shared(elena)
    const photoId = await beto.addPhoto()
    const meal = saveMeal({ recipeId, photoId, cookedAt: Date.now() + 1_000 })
    await beto.push(meal)
    const plate = async () => of((await elena.home()).items, 'plate')[0]

    await beto.send('PATCH', '/v1/household/me', { showsPlates: false })
    expect(await plate()).toMatchObject({ removedAt: expect.any(Number), photoId: null })
    expect((await elena.send('GET', `/v1/household/plates/${meal.mealId}/small`)).status).toBe(404)
    await beto.send('PATCH', '/v1/household/me', { showsPlates: true })
    expect(await plate()).toMatchObject({ removedAt: null, photoId })
    await beto.push({ type: 'meal.delete', id: id(), mealId: meal.mealId })
    expect(await plate()).toMatchObject({ removedAt: expect.any(Number) })
  })
})

describe('leaving', () => {
  it('gives everybody their own copies, with the names on the changes', async () => {
    const { elena, beto, rosa } = await kitchen()
    const [hers, his] = [await shared(elena), await shared(beto)]
    const edit = saveRecipe({ recipeId: hers.recipeId, parentId: hers.versionId, title: 'By Rosa' })
    await rosa.push(edit)
    const grocery = saveGrocery({ recipeId: hers.recipeId })
    await rosa.push(grocery)
    const meal = saveMeal({ recipeId: hers.recipeId, cookedAt: Date.now() + 1_000 })
    await rosa.push(meal)

    expect((await elena.leave()).status).toBe(204)
    expect((await elena.leave()).status).toBe(204)

    // Elena has Beto's recipe as her own, and her list.
    expect((await elena.home()).household).toBeNull()
    const mine = (await elena.pull()).items
    const copy = of(mine, 'recipe').find((item) => item.copiedFrom === his.recipeId)
    expect(of(mine, 'recipe')).toHaveLength(2)
    expect(of(mine, 'version').find((item) => item.id === copy?.versionId)).toMatchObject({
      recipeId: copy?.id,
      content: { title: 'Pozole rojo' },
      authorId: beto.userId,
      authorName: 'Beto',
    })
    expect(of(mine, 'entry')).toMatchObject([{ content: { recipeId: hers.recipeId } }])

    // The others have hers, which Beto now owns because he has been there longest.
    const theirs = (await rosa.home()).items
    const old = of(theirs, 'recipe').find((item) => item.id === hers.recipeId)
    const stays = of(theirs, 'recipe').find((item) => item.id === old?.replacedBy)
    expect(old).toMatchObject({ removedAt: expect.any(Number) })
    expect(stays).toMatchObject({ ownerId: beto.userId, removedAt: null })
    const versions = of(theirs, 'version').filter((item) => item.recipeId === stays?.id)
    expect(versions).toMatchObject([
      { authorName: 'Elena', content: { title: 'Pozole rojo' } },
      { authorName: 'Rosa', content: { title: 'By Rosa' }, parentId: versions[0]?.id },
    ])
    expect(stays?.versionId).toBe(versions[1]?.id)
    expect(of(theirs, 'entry')).toMatchObject([{ content: { recipeId: stays?.id } }])
    expect(of(theirs, 'plate')).toMatchObject([{ recipeId: stays?.id, removedAt: null }])

    // Nothing connects the two any more.
    await elena.push(
      saveRecipe({ recipeId: hers.recipeId, parentId: edit.version.id, title: 'After' }),
    )
    expect(JSON.stringify((await rosa.home()).items)).not.toContain('After')
    expect(await rosa.push(saveRecipe({ recipeId: hers.recipeId }))).toMatchObject([
      { status: 'rejected', code: 'not_found' },
    ])
    expect(
      await elena.push(saveGrocery({ entryId: grocery.entryId, updatedAt: 9_000 })),
    ).toMatchObject([{ status: 'rejected' }])
  })

  it('lets only the person who started it remove somebody, and passes that on', async () => {
    const { elena, beto, rosa } = await kitchen()
    expect((await beto.leave(rosa.userId)).status).toBe(403)
    await elena.leave()
    expect((await rosa.leave(beto.userId)).status).toBe(403)
    expect((await beto.leave(rosa.userId)).status).toBe(204)
    expect((await rosa.home()).household).toBeNull()
  })

  it('closes with the last person, and lets everybody start again', async () => {
    const elena = await Phone.signIn()
    const household = await elena.startHousehold()
    const { token } = await elena.invite()
    const recipe = await shared(elena)
    await elena.push(saveGrocery())
    await elena.leave()

    expect((await (await Phone.signIn()).join(token, 'X')).status).toBe(404)
    const { items } = await elena.pull()
    expect(of(items, 'recipe').map((item) => item.id)).toEqual([recipe.recipeId])
    expect(of(items, 'entry')).toHaveLength(1)
    expect(await elena.startHousehold()).not.toBe(household)
  })

  it('takes a person who comes back in again, without doubling the list', async () => {
    const { elena, beto } = await kitchen()
    const cooked = savePlan('2026-12-29')
    await elena.push(saveGrocery(), saveGrocery({ amount: '2 cloves' }), savePlan())
    await beto.push({ ...cooked, content: { ...cooked.content, cookedBy: beto.userId } })
    await beto.leave()
    // Changed since, so it is no longer the same thing.
    const copies = of((await beto.pull()).items, 'entry')
    expect(copies.map((item) => item.content)).toContainEqual(
      expect.objectContaining({ day: '2026-12-29', cookedBy: beto.userId }),
    )
    const changed = copies.find(
      (item) => (item.content as { amount?: string }).amount === '2 cloves',
    )
    if (!changed) throw new Error('The list wasn’t copied')
    await beto.push(saveGrocery({ entryId: changed.id, amount: '3 cloves', updatedAt: Date.now() }))

    expect((await beto.join((await elena.invite()).token, 'Beto')).status).toBe(200)
    const { items } = await beto.home()
    expect(of(items, 'person')).toHaveLength(3)
    const shown = of(items, 'entry').filter((item) => !item.deletedAt)
    const words = shown.map((item) => {
      const content = item.content as { amount?: string; title?: string }
      return content.amount ?? content.title
    })
    expect(words.sort()).toEqual(['2 cloves', '3 cloves', '4 cloves', 'Leftovers', 'Leftovers'])
    // His phone takes his own ones away.
    const own = of((await beto.pull()).items, 'entry')
    expect(own.map((item) => typeof item.deletedAt)).toEqual(['number', 'number', 'number'])
  })

  it('keeps the cookbook when an account is deleted, and forgets the name', async () => {
    const { elena, beto } = await kitchen()
    const { recipeId } = await shared(elena)
    expect((await elena.send('DELETE', '/v1/me')).status).toBe(204)
    await runJob(env, { type: 'delete-account', userId: elena.userId })

    const { items } = await beto.home()
    const stays = of(items, 'recipe').find((item) => item.removedAt === null)
    expect(of(items, 'recipe').find((item) => item.id === recipeId)?.replacedBy).toBe(stays?.id)
    expect(of(items, 'version')).toMatchObject([
      { recipeId: stays?.id, authorName: null, content: { title: 'Pozole rojo' } },
    ])
    expect(JSON.stringify(items)).not.toContain('Elena')
  })
})
