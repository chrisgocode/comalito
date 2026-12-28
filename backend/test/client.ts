import { env as bindings } from 'cloudflare:test'
import { exports } from 'cloudflare:workers'
import { expect } from 'vitest'
import type { Env } from '../src/env'
import { checkPublication } from '../src/jobs'

export const env = bindings as unknown as Env
export const id = () => crypto.randomUUID() as string
export const JPEG = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3])

export const request = (path: string, init?: RequestInit) =>
  exports.default.fetch(new Request(`http://localhost${path}`, init))

type Item = { kind: string; id: string; [key: string]: unknown }
type Pull = { epoch: string; cursor: number; more: boolean; items: Item[] }

/** One phone, talking to the Worker the way the app does. */
export class Phone {
  constructor(
    readonly userId: string,
    readonly token: string,
    readonly refreshToken: string,
  ) {}

  static async signIn(name: string = id().slice(0, 12)) {
    const response = await request('/v1/auth/dev', {
      method: 'POST',
      body: JSON.stringify({ name }),
    })
    expect(response.status).toBe(200)
    const session = await response.json<{
      accessToken: string
      refreshToken: string
      user: { id: string }
    }>()
    return new Phone(session.user.id, session.accessToken, session.refreshToken)
  }

  static async withProfile(name: string) {
    const phone = await Phone.signIn()
    const handle = `${name.toLowerCase()}_${id().slice(0, 6)}`
    expect((await phone.send('PATCH', '/v1/me', { name, handle })).status).toBe(200)
    return phone
  }

  send(method: string, path: string, body?: unknown) {
    return request(path, {
      method,
      headers: { authorization: `Bearer ${this.token}` },
      ...(body === undefined
        ? {}
        : { body: body instanceof Uint8Array ? body : JSON.stringify(body) }),
    })
  }

  async get<T>(path: string): Promise<T> {
    const response = await this.send('GET', path)
    expect(response.status).toBe(200)
    return response.json<T>()
  }

  async push(...changes: unknown[]) {
    const response = await this.send('POST', '/v1/sync/push', { changes })
    expect(response.status).toBe(200)
    const { results } = await response.json<{ results: { status: string; code?: string }[] }>()
    return results
  }

  pull(after = 0, limit = 200) {
    return this.get<Pull>(`/v1/sync/pull?after=${after}&limit=${limit}`)
  }

  async addPhoto(photoId = id()) {
    for (const size of ['large', 'small']) {
      const response = await this.send('PUT', `/v1/photos/${photoId}/${size}`, JPEG)
      expect(response.status).toBe(204)
    }
    return photoId
  }

  /** Saves a recipe, publishes it and lets the check finish. */
  async publish(save: ReturnType<typeof saveRecipe>, photoId?: string) {
    expect(await this.push(save)).toMatchObject([{ status: 'applied' }])
    expect((await this.requestPublish(save, photoId)).status).toBe(202)
    await finishCheck(save.recipeId)
  }

  requestPublish(save: ReturnType<typeof saveRecipe>, photoId?: string) {
    return this.send('POST', `/v1/recipes/${save.recipeId}/publish`, {
      versionId: save.version.id,
      photoId,
      changes: [],
    })
  }

  async publicationOf(recipeId: string) {
    const { items } = await this.pull()
    return items.find((item) => item.kind === 'publication' && item.id === recipeId)
  }
}

export async function finishCheck(recipeId: string, using: Env = env) {
  const row = await env.DB.prepare('SELECT pending_id FROM publications WHERE recipe_id = ?')
    .bind(recipeId)
    .first<{ pending_id: string | null }>()
  if (row?.pending_id) await checkPublication(using, recipeId, row.pending_id)
}

export function saveRecipe(
  options: {
    recipeId?: string
    parentId?: string
    title?: string
    notes?: string
    forkedFrom?: { recipeId: string; versionId: string }
  } = {},
) {
  return {
    type: 'recipe.save',
    id: id(),
    recipeId: options.recipeId ?? id(),
    version: {
      id: id(),
      parentId: options.parentId,
      schema: 1,
      content: {
        title: options.title ?? 'Arroz con pollo',
        from: 'Mamá',
        servings: 6,
        ingredients: [{ id: id(), amount: '5', name: 'garlic cloves' }],
        steps: [{ id: id(), text: 'Brown the chicken.', minutes: 10 }],
        notes: options.notes ?? '',
        rim: 'tomato',
      },
      createdAt: 1_000,
    },
    forkedFrom: options.forkedFrom,
  }
}

export function saveMeal(
  options: { mealId?: string; note?: string; updatedAt?: number; photoId?: string } = {},
) {
  return {
    type: 'meal.save',
    id: id(),
    mealId: options.mealId ?? id(),
    schema: 1,
    photoId: options.photoId,
    content: { title: 'Pozole', cookedAt: 1_000, note: options.note ?? '', rim: 'steel' },
    updatedAt: options.updatedAt ?? 1_000,
  }
}
