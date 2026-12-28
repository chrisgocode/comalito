import { describe, expect, it } from 'vitest'
import { app } from '../src/app'
import { env, Phone } from './client'

const reply = { title: 'Fries', from: null, servings: 2, ingredients: [], steps: [] }

describe('looking at a video’s pictures', () => {
  const jpeg = '/9j/4AAQ'

  /** Stands in for Workers AI and keeps what it was asked. */
  async function look(phone: Phone, body: unknown) {
    const asked: { messages: { content: unknown }[] }[] = []
    const AI = {
      async run(_model: string, input: (typeof asked)[number]) {
        asked.push(input)
        return { choices: [{ message: { content: JSON.stringify(reply) }, finish_reason: 'stop' }] }
      },
    }
    const response = await app.request(
      '/v1/draft/look',
      {
        method: 'POST',
        headers: { authorization: `Bearer ${phone.token}` },
        body: JSON.stringify(body),
      },
      { ...env, AI },
    )
    return { status: response.status, asked }
  }

  it('sends every picture to the model, in order', async () => {
    const phone = await Phone.signIn()
    const pictures = [jpeg, `${jpeg}SkZJ`]
    const { status, asked } = await look(phone, { pictures, words: '', language: 'en' })
    expect(status).toBe(200)
    const parts = (asked[0]?.messages[1]?.content ?? []) as { image_url?: { url: string } }[]
    const urls = parts.map((part) => part.image_url?.url).filter(Boolean)
    expect(urls).toEqual(pictures.map((picture) => `data:image/jpeg;base64,${picture}`))
  })

  it.each([
    ['something that isn’t a JPEG', ['aHR0cHM6']],
    ['an address to fetch', ['https://example.com/a.jpg']],
    ['more than the model takes', Array(33).fill(jpeg)],
    ['none', []],
  ])('refuses %s before asking the model', async (_, pictures) => {
    const phone = await Phone.signIn()
    const { status, asked } = await look(phone, { pictures, words: '', language: 'en' })
    expect(status).toBe(400)
    expect(asked).toEqual([])
  })

  it('counts towards the same daily limit as written recipes', async () => {
    const phone = await Phone.signIn()
    await env.DB.prepare('INSERT INTO draft_usage (day, user_id, count) VALUES (?, ?, 40)')
      .bind(new Date().toISOString().slice(0, 10), phone.userId)
      .run()
    const { status, asked } = await look(phone, { pictures: [jpeg], words: '', language: 'en' })
    expect(status).toBe(429)
    expect(asked).toEqual([])
  })
})
