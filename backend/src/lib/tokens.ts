import { jwtVerify, SignJWT } from 'jose'
import type { Env } from '../env'
import { ApiError } from './errors'

export const ACCESS_TOKEN_SECONDS = 30 * 60
const ISSUER = 'comalito'

function signingKey(env: Env): Uint8Array {
  const secret = env.TOKEN_SECRET ?? (env.ENVIRONMENT === 'local' ? 'local-only-secret' : undefined)
  if (!secret) throw new Error('TOKEN_SECRET is not set')
  return new TextEncoder().encode(secret)
}

export async function makeAccessToken(env: Env, userId: string) {
  return new SignJWT()
    .setProtectedHeader({ alg: 'HS256' })
    .setIssuer(ISSUER)
    .setSubject(userId)
    .setIssuedAt()
    .setExpirationTime(`${ACCESS_TOKEN_SECONDS}s`)
    .sign(signingKey(env))
}

export async function readAccessToken(env: Env, token: string) {
  try {
    const { payload } = await jwtVerify(token, signingKey(env), {
      issuer: ISSUER,
      algorithms: ['HS256'],
    })
    if (typeof payload.sub !== 'string') throw new Error('no subject')
    return payload.sub
  } catch {
    throw new ApiError(401, 'token_expired')
  }
}

export function makeRefreshToken(): string {
  return toHex(crypto.getRandomValues(new Uint8Array(32)))
}

export async function sha256(text: string): Promise<string> {
  return toHex(
    new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))),
  )
}

function toHex(bytes: Uint8Array): string {
  return Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('')
}
