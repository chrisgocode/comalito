import type { Context } from 'hono'
import type { z } from 'zod'
import type { AppEnv } from '../env'
import { ApiError } from './errors'

const MAX_BODY_BYTES = 2_000_000

function parse<Schema extends z.ZodType>(schema: Schema, value: unknown): z.output<Schema> {
  const result = schema.safeParse(value)
  if (result.success) return result.data
  const issue = result.error.issues[0]
  throw new ApiError(400, 'invalid', issue && `${issue.path.join('.') || 'body'}: ${issue.message}`)
}

export async function body<Schema extends z.ZodType>(c: Context<AppEnv>, schema: Schema) {
  if (Number(c.req.header('content-length') ?? 0) > MAX_BODY_BYTES) {
    throw new ApiError(413, 'too_large')
  }
  const text = await c.req.text()
  if (text.length > MAX_BODY_BYTES) throw new ApiError(413, 'too_large')
  let value: unknown
  try {
    value = JSON.parse(text)
  } catch {
    throw new ApiError(400, 'invalid', 'body: not JSON')
  }
  return parse(schema, value)
}

export function query<Schema extends z.ZodType>(c: Context<AppEnv>, schema: Schema) {
  return parse(schema, c.req.query())
}

export function param<Schema extends z.ZodType>(c: Context<AppEnv>, name: string, schema: Schema) {
  return parse(schema, c.req.param(name))
}
