import { describe, expect, it } from 'vitest'
import type { Env } from '../src/env'
import { checkMeal, cleanUp, runJob } from '../src/jobs'
import { env, id, Phone, putInCookbook, saveMeal, saveRecipe } from './client'

type Post = {
  id: string
  title: string
  caption: string | null
  photoId: string | null
  author: { id: string; name: string }
  isMyRecipe: boolean
  liked: boolean
  replies: number
  state: string | null
}
type Detail = {
  post: Post
  recipeId: string | null
  recipe: { recipeId: string } | null
  likers: string[]
  otherLikes: number
  replies: { id: string; answersId: string | null; text: string; authorName: string }[]
}
type Audience = 'me' | 'home' | 'followers'

const share = (
  audience: Audience,
  options: Parameters<typeof saveMeal>[0] & { caption?: string } = {},
) => {
  const meal = saveMeal(options)
  return { ...meal, schema: 4, content: { ...meal.content, audience, caption: options.caption } }
}

async function finishMealCheck(mealId: string, using: Env = env) {
  const row = await env.DB.prepare('SELECT check_id FROM meal_posts WHERE meal_id = ?')
    .bind(mealId)
    .first<{ check_id: string | null }>()
  if (row?.check_id) await checkMeal(using, mealId, row.check_id)
}

const page = async (phone: Phone, before = '') =>
  phone.get<{ posts: Post[]; next: string | null }>(`/v1/posts${before && `?before=${before}`}`)
const ids = async (phone: Phone) => (await page(phone)).posts.map((post) => post.id)
const open = (phone: Phone, post: string) => phone.get<Detail>(`/v1/posts/${post}`)
const status = async (phone: Phone, post: string) =>
  (await phone.send('GET', `/v1/posts/${post}`)).status
const reply = (phone: Phone, post: string, text: string, more: object = {}) =>
  phone.send('POST', `/v1/posts/${post}/replies`, { id: id(), text, ...more })
const follow = (phone: Phone, other: Phone) =>
  phone.send('PUT', `/v1/people/${other.userId}/follow`)

/** Rosa lives with Beto and is followed by Ana. Nico is a stranger. */
async function people() {
  const [rosa, beto, ana, nico] = [
    await Phone.withProfile('Rosa'),
    await Phone.withProfile('Beto'),
    await Phone.withProfile('Ana'),
    await Phone.withProfile('Nico'),
  ]
  await rosa.startHousehold('Mamá')
  await beto.join((await rosa.invite()).token, 'Tío')
  await follow(ana, rosa)
  return { rosa, beto, ana, nico }
}

describe('who sees a meal', () => {
  it.each<[Audience, [boolean, boolean, boolean]]>([
    ['me', [false, false, false]],
    ['home', [true, false, false]],
    ['followers', [true, true, false]],
  ])('%s: household, follower, stranger', async (audience, [home, follower, stranger]) => {
    const { rosa, beto, ana, nico } = await people()
    const meal = share(audience, { photoId: await rosa.addPhoto(), note: 'too salty' })
    await rosa.push(meal)
    await finishMealCheck(meal.mealId)
    for (const [phone, sees] of [
      [beto, home],
      [ana, follower],
      [nico, stranger],
    ] as const) {
      expect((await ids(phone)).includes(meal.mealId)).toBe(sees)
      const photo = await phone.send('GET', `/v1/posts/${meal.mealId}/photo/small`)
      await photo.arrayBuffer()
      expect([photo.status, await status(phone, meal.mealId)]).toEqual(
        sees ? [200, 200] : [404, 404],
      )
    }
    const seen = await (await beto.send('GET', '/v1/posts')).text()
    expect(seen).not.toMatch(/salty|stars/)
  })

  it('never shows meals from before there was a home page', async () => {
    const { rosa, beto } = await people()
    await rosa.push(saveMeal())
    expect(await ids(beto)).toEqual([])
    expect(await ids(rosa)).toEqual([])
  })

  it('ends when somebody leaves, and another household doesn’t inherit it', async () => {
    const { rosa, beto, nico } = await people()
    const meal = share('home')
    await rosa.push(meal)
    await rosa.leave()
    expect(await ids(beto)).toEqual([])
    await nico.startHousehold()
    await rosa.join((await nico.invite()).token, 'Rosa')
    expect(await ids(nico)).toEqual([])
  })

  it('takes it back at once, and shows no plate on the recipe at home either', async () => {
    const { rosa, beto } = await people()
    const recipe = saveRecipe()
    await rosa.push(recipe, putInCookbook(recipe.recipeId))
    const mealId = id()
    const cooked = { mealId, recipeId: recipe.recipeId, cookedAt: Date.now() + 1_000 }
    const plates = async () =>
      (await beto.home()).items.filter((item) => item.kind === 'plate' && !item.removedAt).length
    await rosa.push(share('home', { ...cooked, updatedAt: 1 }))
    expect([await plates(), await status(beto, mealId)]).toEqual([1, 200])
    await rosa.push(share('me', { ...cooked, updatedAt: 2 }))
    expect([await plates(), await status(beto, mealId)]).toEqual([0, 404])
  })
})

describe('the check before followers see a meal', () => {
  const unsafe = {
    ...env,
    AI: { run: async () => ({ response: { safe: false } }) },
  } as unknown as Env

  it('shows it at home at once, tells the author, and starts again when it changes', async () => {
    const { rosa, beto, ana } = await people()
    const mealId = id()
    await rosa.push(share('followers', { mealId, caption: 'Third try', updatedAt: 1 }))
    await finishMealCheck(mealId)
    // Only stars and notes changed: nothing others see, so nothing to check.
    await rosa.push(
      share('followers', { mealId, caption: 'Third try', note: 'mine', updatedAt: 2 }),
    )
    expect(await status(ana, mealId)).toBe(200)

    const { cursor } = await rosa.pull()
    await env.DB.prepare(
      `UPDATE meal_posts SET content = json_set(content, '$.caption', 'x'), check_id = 'c', checked_at = NULL WHERE meal_id = ?`,
    )
      .bind(mealId)
      .run()
    expect([await status(beto, mealId), await status(ana, mealId)]).toEqual([200, 404])
    await finishMealCheck(mealId, unsafe)
    expect([await status(beto, mealId), await status(ana, mealId)]).toEqual([200, 404])
    expect((await rosa.pull(cursor)).items).toMatchObject([
      { kind: 'meal', id: mealId, shareState: 'refused', refusal: 'unsafe_text' },
    ])
  })

  it('waits for the photo', async () => {
    const { rosa, ana } = await people()
    const photoId = id()
    const meal = share('followers', { photoId })
    await rosa.push(meal)
    await expect(finishMealCheck(meal.mealId)).rejects.toThrow()
    expect(await status(ana, meal.mealId)).toBe(404)
    await rosa.addPhoto(photoId)
    await expect.poll(() => status(ana, meal.mealId), { timeout: 10_000 }).toBe(200)
  })
})

describe('the home page', () => {
  it('puts meals and recipes in one order, page by page, without losing any', async () => {
    const { rosa, ana } = await people()
    const recipe = saveRecipe()
    await rosa.publish(recipe)
    const meals = Array.from({ length: 24 }, () => share('followers'))
    await rosa.push(...meals)
    for (const meal of meals) await finishMealCheck(meal.mealId)
    // All at the same moment, which the cursor has to survive.
    await env.DB.prepare('UPDATE meal_posts SET shared_at = 5 WHERE user_id = ?')
      .bind(rosa.userId)
      .run()
    const first = await page(ana)
    const second = await page(ana, first.next as string)
    expect(first.posts[0]?.id).toBe(recipe.recipeId)
    expect(second.next).toBeNull()
    expect(new Set([...first.posts, ...second.posts].map((post) => post.id)).size).toBe(25)
  })

  it('doesn’t move a recipe up again when its author publishes changes', async () => {
    const { rosa, ana } = await people()
    const [old, newer] = [saveRecipe(), saveRecipe()]
    await rosa.publish(old)
    await rosa.publish(newer)
    await rosa.publish(saveRecipe({ recipeId: old.recipeId, parentId: old.version.id }))
    expect(await ids(ana)).toEqual([newer.recipeId, old.recipeId])
  })

  it('says when somebody cooked your recipe, and passes on where a recipe came from', async () => {
    const { rosa, ana, nico } = await people()
    const original = saveRecipe()
    await rosa.publish(original)
    const copy = saveRecipe({
      forkedFrom: { recipeId: original.recipeId, versionId: original.version.id },
    })
    await follow(rosa, ana)
    await follow(nico, ana)
    const meal = share('followers', { recipeId: copy.recipeId })
    await ana.push(copy, meal)
    await finishMealCheck(meal.mealId)
    expect((await page(rosa)).posts.find((post) => post.id === meal.mealId)?.isMyRecipe).toBe(true)
    const seen = await open(nico, meal.mealId)
    expect(seen.post.isMyRecipe).toBe(false)
    expect(seen.recipe?.recipeId).toBe(original.recipeId)

    await ana.publish(saveRecipe({ recipeId: copy.recipeId, parentId: copy.version.id }))
    const shared = async (reader: Phone) =>
      (await page(reader)).posts.find((post) => post.id === copy.recipeId)
    expect((await shared(rosa))?.isMyRecipe).toBe(true)
    expect((await shared(nico))?.isMyRecipe).toBe(false)
  })
})

describe('likes and replies', () => {
  it('counts one like each and names people the way the reader knows them', async () => {
    const { rosa, beto, ana } = await people()
    const meal = share('followers')
    await rosa.push(meal)
    await finishMealCheck(meal.mealId)
    for (const phone of [ana, ana, beto])
      expect((await phone.send('PUT', `/v1/posts/${meal.mealId}/like`)).status).toBe(204)
    expect(await open(rosa, meal.mealId)).toMatchObject({ likers: ['Tío', 'Ana'], otherLikes: 2 })
    // Ana isn't in the household, so its names are none of her business.
    expect(await open(ana, meal.mealId)).toMatchObject({
      post: { liked: true },
      likers: ['Beto'],
      otherLikes: 1,
    })
    await ana.send('DELETE', `/v1/posts/${meal.mealId}/like`)
    expect((await open(ana, meal.mealId)).post.liked).toBe(false)
  })

  it('keeps what was said at home at home, also when followers see the meal later', async () => {
    const { rosa, beto, ana } = await people()
    const mealId = id()
    await rosa.push(share('home', { mealId, updatedAt: 1 }))
    await beto.send('PUT', `/v1/posts/${mealId}/like`)
    // A phone number is fine among people who live together.
    expect((await reply(beto, mealId, 'Call me on 512 555 0147')).status).toBe(204)
    await rosa.push(share('followers', { mealId, updatedAt: 2 }))
    await finishMealCheck(mealId)
    expect(await open(ana, mealId)).toMatchObject({
      post: { replies: 0 },
      otherLikes: 0,
      replies: [],
    })
    expect(await open(rosa, mealId)).toMatchObject({ post: { replies: 1 }, otherLikes: 1 })
  })

  it('checks what strangers can read, and says a reply once', async () => {
    const { rosa, ana } = await people()
    const recipe = saveRecipe()
    await rosa.publish(recipe)
    const refused = await reply(ana, recipe.recipeId, 'More at www.example.com')
    expect([refused.status, await refused.json()]).toMatchObject([
      422,
      { error: { code: 'contact_details' } },
    ])
    const same = { id: id() }
    await reply(ana, recipe.recipeId, 'What’s in the salsa?', same)
    await reply(ana, recipe.recipeId, 'What’s in the salsa?', same)
    // An answer to an answer stays with the first question.
    const answer = id()
    await reply(rosa, recipe.recipeId, 'Tomatillos', { id: answer, answers: same.id })
    await reply(ana, recipe.recipeId, 'Thanks', { answers: answer })
    expect((await open(ana, recipe.recipeId)).replies).toMatchObject([
      { id: same.id, answersId: null, authorName: 'Ana' },
      { id: answer, answersId: same.id },
      { text: 'Thanks', answersId: same.id },
    ])
  })

  it('can be removed by whoever wrote it or whose post it is, with its answers', async () => {
    const { rosa, beto, ana } = await people()
    const recipe = saveRecipe()
    await rosa.publish(recipe)
    const question = id()
    await reply(ana, recipe.recipeId, 'Hot?', { id: question })
    await reply(rosa, recipe.recipeId, 'Very', { answers: question })
    const remove = (phone: Phone) =>
      phone.send('DELETE', `/v1/posts/${recipe.recipeId}/replies/${question}`)
    await remove(beto)
    expect((await open(ana, recipe.recipeId)).post.replies).toBe(2)
    await remove(rosa)
    expect((await open(ana, recipe.recipeId)).post.replies).toBe(0)
  })

  it('hides people who blocked each other, and their answers', async () => {
    const { rosa, beto, ana } = await people()
    const recipe = saveRecipe()
    await rosa.publish(recipe)
    const question = id()
    await reply(ana, recipe.recipeId, 'Hot?', { id: question })
    await reply(rosa, recipe.recipeId, 'Very', { answers: question })
    await ana.send('PUT', `/v1/posts/${recipe.recipeId}/like`)
    await beto.send('PUT', `/v1/people/${ana.userId}/block`)
    expect(await open(beto, recipe.recipeId)).toMatchObject({ replies: [], otherLikes: 0 })
    expect((await open(rosa, recipe.recipeId)).replies).toHaveLength(2)
    // Blocked by the author: gone for everybody.
    await rosa.send('PUT', `/v1/people/${ana.userId}/block`)
    const nico = await Phone.withProfile('Nico')
    expect((await open(nico, recipe.recipeId)).replies).toEqual([])
    expect((await reply(ana, recipe.recipeId, 'Hello?')).status).toBe(404)
  })

  it('shows a plate sent as a reply', async () => {
    const { rosa, ana, nico } = await people()
    const recipe = saveRecipe()
    await rosa.publish(recipe)
    const [replyId, photoId] = [id(), await ana.addPhoto()]
    await reply(ana, recipe.recipeId, '', { id: replyId, photoId })
    const photo = await nico.send(
      'GET',
      `/v1/posts/${recipe.recipeId}/replies/${replyId}/photo/small`,
    )
    expect(photo.status).toBe(200)
    await photo.arrayBuffer()
    // Somebody else's photo can't be passed off, or fetched, this way.
    expect((await reply(nico, recipe.recipeId, '', { photoId })).status).toBe(409)
    // In use, so the daily cleanup leaves it alone.
    await cleanUp(env, Date.now())
    const unused = await env.DB.prepare('SELECT unused_since FROM photos WHERE id = ?')
      .bind(photoId)
      .first()
    expect(unused).toEqual({ unused_since: null })
  })
})

describe('reports', () => {
  it('hide a meal and a reply after three people, but not from whoever made them', async () => {
    const { rosa, ana } = await people()
    const meal = share('followers')
    await rosa.push(meal)
    await finishMealCheck(meal.mealId)
    const replyId = id()
    await reply(ana, meal.mealId, 'Yuck', { id: replyId })
    const reporters = [
      await Phone.withProfile('One'),
      await Phone.withProfile('Two'),
      await Phone.withProfile('Three'),
    ]
    const report = (phone: Phone, body: object) =>
      phone.send('POST', '/v1/reports', { mealId: meal.mealId, reason: 'other', ...body })
    // A stranger can't see it, so can't report it.
    expect((await report(reporters[0] as Phone, { userId: rosa.userId })).status).toBe(404)
    for (const phone of reporters) {
      await follow(phone, rosa)
      expect((await report(phone, { userId: ana.userId, replyId })).status).toBe(204)
    }
    expect((await open(rosa, meal.mealId)).replies).toEqual([])
    expect((await open(ana, meal.mealId)).replies).toHaveLength(1)
    for (const phone of reporters) await report(phone, { userId: rosa.userId })
    expect(await status(ana, meal.mealId)).toBe(404)
    expect((await open(rosa, meal.mealId)).post.state).toBe('hidden')

    // Taking it back and showing it again doesn't undo that.
    await rosa.push(share('me', { mealId: meal.mealId, updatedAt: 2_000 }))
    expect(await ids(rosa)).toEqual([])
    await rosa.push(share('followers', { mealId: meal.mealId, updatedAt: 3_000 }))
    await finishMealCheck(meal.mealId)
    expect(await status(ana, meal.mealId)).toBe(404)
    expect((await open(rosa, meal.mealId)).post.state).toBe('hidden')
  })
})

describe('a deleted account', () => {
  it('takes its meals, likes and replies along', async () => {
    const { rosa, ana } = await people()
    const [recipe, meal] = [saveRecipe(), share('followers')]
    await rosa.publish(recipe)
    await follow(rosa, ana)
    await ana.push(meal)
    await finishMealCheck(meal.mealId)
    await ana.send('PUT', `/v1/posts/${recipe.recipeId}/like`)
    await reply(ana, recipe.recipeId, 'Lovely')
    await ana.send('DELETE', '/v1/me')
    const gone = { replies: [], otherLikes: 0 }
    expect(await open(rosa, recipe.recipeId)).toMatchObject(gone)
    expect(await ids(rosa)).toEqual([recipe.recipeId])
    await runJob(env, { type: 'delete-account', userId: ana.userId })
    const left = await env.DB.prepare(
      `SELECT (SELECT COUNT(*) FROM likes WHERE user_id = ?1) + (SELECT COUNT(*) FROM replies WHERE user_id = ?1)
            + (SELECT COUNT(*) FROM meal_posts WHERE user_id = ?1) AS n`,
    )
      .bind(ana.userId)
      .first()
    expect(left).toEqual({ n: 0 })
  })
})
