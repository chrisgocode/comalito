import type { Env } from '../env'

/** Tells the operator that something needs a look. Carries IDs only, never what people wrote. */
export async function alertOperator(env: Env, text: string): Promise<void> {
  console.warn(text)
  if (!env.ALERT_WEBHOOK_URL) return
  try {
    const response = await fetch(env.ALERT_WEBHOOK_URL, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ text, content: text }),
    })
    if (!response.ok) console.error(`Alert webhook answered ${response.status}`)
  } catch (error) {
    console.error('Alert webhook failed', error)
  }
}
