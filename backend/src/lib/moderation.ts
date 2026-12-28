import { z } from 'zod'
import type { Env } from '../env'
import { askAboutPhoto } from './ai'
import type { RecipeContent } from './schemas'

/** Why something can't be public. The app has words for each. */
export type Refusal = 'contact_details' | 'unsafe_text' | 'unsafe_photo'

export type PublicText = Pick<RecipeContent, 'title' | 'from' | 'ingredients' | 'steps' | 'notes'>

const EMAIL = /[\w.+-]+@[\w-]+\.[a-z]{2,}/i
const LINK = /\b(?:https?:\/\/|www\.)\S+/i
// Nine or more digits, however they are spaced. "350 F for 45 minutes" never gets there.
const PHONE = /(?:\+|\b)\d(?:[ ().-]{0,2}\d){8,14}\b/

export function hasContactDetails(text: string): boolean {
  return EMAIL.test(text) || LINK.test(text) || PHONE.test(text)
}

export function recipeText(content: PublicText, changes: { reason?: string | null | undefined }[]) {
  return [
    content.title,
    content.from ?? '',
    ...content.ingredients.map((item) => `${item.amount} ${item.name}`),
    ...content.steps.map((step) => step.text),
    content.notes,
    ...changes.map((change) => change.reason ?? ''),
  ]
    .filter(Boolean)
    .join('\n')
}

const TEXT_PART = 12_000

/**
 * Throws when the check can't run, so the caller retries and nothing goes public unchecked.
 * Only local runs, which have no AI binding, skip the model.
 */
export async function checkText(env: Env, text: string): Promise<Refusal | null> {
  if (hasContactDetails(text)) return 'contact_details'
  if (!env.AI) return skipLocally(env)
  // Long recipes are checked in parts, so nothing past the model's limit goes unread.
  for (let start = 0; start < text.length; start += TEXT_PART) {
    const reply = await env.AI.run('@cf/meta/llama-guard-3-8b', {
      messages: [{ role: 'user', content: text.slice(start, start + TEXT_PART) }],
      response_format: { type: 'json_object' },
      temperature: 0,
    })
    if (!isSafe(reply)) return 'unsafe_text'
  }
  return null
}

function isSafe(reply: unknown): boolean {
  const { response } = z
    .object({ response: z.union([z.object({ safe: z.boolean() }), z.string()]) })
    .parse(reply)
  if (typeof response === 'object') return response.safe
  const word = response.trim().toLowerCase()
  if (word.startsWith('safe')) return true
  if (word.startsWith('unsafe')) return false
  throw new Error('Unexpected reply from the text check')
}

const PHOTO_QUESTIONS = {
  sexual: 'Does the photo show nudity or sexual content?',
  violent: 'Does the photo show gore, violence, self-harm or a weapon used against someone?',
  hateful: 'Does the photo show a hateful symbol, gesture or slogan?',
  drugs: 'Does the photo show illegal drugs?',
  personal: 'Does the photo show a readable phone number, home address, ID document or bank card?',
}
/** Below one half on purpose: a wrongly refused photo can be swapped, a wrongly public one can't be unseen. */
const PHOTO_LIMIT = 0.35

export async function checkPhoto(env: Env, jpeg: ArrayBuffer): Promise<Refusal | null> {
  if (!env.AI) return skipLocally(env)
  const context =
    'A photo of something somebody cooked, which they want to show in a family recipe app.'
  const answers = await askAboutPhoto(env.AI, jpeg, context, PHOTO_QUESTIONS)
  return Object.values(answers).some((chance) => chance >= PHOTO_LIMIT) ? 'unsafe_photo' : null
}

function skipLocally(env: Env): null {
  if (env.ENVIRONMENT !== 'local') throw new Error('No AI binding')
  return null
}
