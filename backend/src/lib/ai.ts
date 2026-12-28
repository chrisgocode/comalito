import { z } from 'zod'

/** The generated types lag behind the model catalogue, and every reply is validated here anyway. */
type Models = { run(model: string, input: unknown): Promise<unknown> }

const chatReply = z.object({
  choices: z.array(z.object({ message: z.object({ content: z.string() }) })).min(1),
})

/**
 * Asks Gemma for an object of one exact shape. Workers AI takes a strict schema but doesn't promise to follow it,
 * so the reply is checked and asked for once more before giving up.
 */
export async function generate<Schema extends z.ZodType>(
  ai: Ai,
  request: {
    schema: Schema
    name: string
    instructions: string
    input: string
    /** JPEGs in base64, in order. At most 32, or the model refuses them all. */
    pictures?: string[]
    maxTokens: number
  },
): Promise<z.output<Schema>> {
  let failure: unknown
  for (let attempt = 0; attempt < 2; attempt += 1) {
    const reply = await (ai as unknown as Models).run('@cf/google/gemma-4-26b-a4b-it', {
      messages: [
        { role: 'system', content: request.instructions },
        {
          role: 'user',
          content: request.pictures
            ? [
                { type: 'text', text: request.input },
                ...request.pictures.map((jpeg) => ({
                  type: 'image_url',
                  image_url: { url: `data:image/jpeg;base64,${jpeg}` },
                })),
              ]
            : request.input,
        },
      ],
      response_format: {
        type: 'json_schema',
        json_schema: { name: request.name, strict: true, schema: z.toJSONSchema(request.schema) },
      },
      chat_template_kwargs: { enable_thinking: false },
      max_completion_tokens: request.maxTokens,
      temperature: attempt === 0 ? 0 : 0.3,
    })
    try {
      const text = chatReply.parse(reply).choices[0]?.message.content ?? ''
      // Tolerates a code fence around the object.
      return request.schema.parse(
        JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1)),
      )
    } catch (error) {
      failure = error
    }
  }
  throw failure
}

/** Asks Clef yes/no questions about a photo. Returns the probability of "yes" for each. */
export async function askAboutPhoto<Question extends string>(
  ai: Ai,
  jpeg: ArrayBuffer,
  context: string,
  questions: Record<Question, string>,
): Promise<Record<Question, number>> {
  const ids = Object.keys(questions) as Question[]
  const reply = await (ai as unknown as Models).run('@cf/cloudflare/clef-2', {
    model: 'clef-2',
    state: context,
    images: [`data:image/jpeg;base64,${toBase64(jpeg)}`],
    questions: Object.fromEntries(
      ids.map((id) => [id, { type: 'noul', instructions: questions[id] }]),
    ),
  })
  const { answers } = z
    .object({ answers: z.record(z.string(), z.object({ noul: z.number().min(0).max(1) })) })
    .parse(reply)
  return Object.fromEntries(
    ids.map((id) => {
      const answer = answers[id]
      if (!answer) throw new Error(`No answer for ${id}`)
      return [id, answer.noul]
    }),
  ) as Record<Question, number>
}

function toBase64(data: ArrayBuffer): string {
  const bytes = new Uint8Array(data)
  let binary = ''
  for (let start = 0; start < bytes.length; start += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(start, start + 0x8000))
  }
  return btoa(binary)
}
