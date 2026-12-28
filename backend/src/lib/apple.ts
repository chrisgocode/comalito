import { createRemoteJWKSet, importPKCS8, jwtVerify, SignJWT } from 'jose'
import type { Env } from '../env'
import { ApiError } from './errors'
import { sha256 } from './tokens'

const APPLE = 'https://appleid.apple.com'
// Public keys, not request state: safe to share between requests.
const appleKeys = createRemoteJWKSet(new URL(`${APPLE}/auth/keys`))

/** Checks the token came from Apple, for this app, for this sign-in attempt. Returns Apple's ID for the person. */
export async function verifyIdentityToken(env: Env, identityToken: string, nonce: string) {
  try {
    const { payload } = await jwtVerify(identityToken, appleKeys, {
      issuer: APPLE,
      audience: env.APPLE_BUNDLE_ID,
    })
    if (payload.nonce !== (await sha256(nonce)) || !payload.sub) throw new Error('wrong nonce')
    return payload.sub
  } catch (error) {
    if (error instanceof Error && error.name === 'JWKSTimeout') {
      throw new ApiError(503, 'apple_unavailable')
    }
    throw new ApiError(401, 'apple_token_invalid')
  }
}

async function clientSecret(env: Env): Promise<string | null> {
  if (!env.APPLE_KEY_ID || !env.APPLE_PRIVATE_KEY) return null
  return new SignJWT()
    .setProtectedHeader({ alg: 'ES256', kid: env.APPLE_KEY_ID })
    .setIssuer(env.APPLE_TEAM_ID)
    .setSubject(env.APPLE_BUNDLE_ID)
    .setAudience(APPLE)
    .setIssuedAt()
    .setExpirationTime('5m')
    .sign(await importPKCS8(env.APPLE_PRIVATE_KEY, 'ES256'))
}

/** Trades the sign-in code for the token Apple needs later to revoke access. Null when no Apple key is configured. */
export async function exchangeCode(env: Env, code: string): Promise<string | null> {
  const secret = await clientSecret(env)
  if (!secret) return null
  const response = await fetch(`${APPLE}/auth/token`, {
    method: 'POST',
    body: new URLSearchParams({
      client_id: env.APPLE_BUNDLE_ID,
      client_secret: secret,
      code,
      grant_type: 'authorization_code',
    }),
  })
  if (!response.ok) return null
  const body = await response.json<{ refresh_token?: string }>()
  return body.refresh_token ?? null
}

export async function revokeAppleToken(env: Env, refreshToken: string): Promise<void> {
  const secret = await clientSecret(env)
  if (!secret) return
  const response = await fetch(`${APPLE}/auth/revoke`, {
    method: 'POST',
    body: new URLSearchParams({
      client_id: env.APPLE_BUNDLE_ID,
      client_secret: secret,
      token: refreshToken,
      token_type_hint: 'refresh_token',
    }),
  })
  if (!response.ok) throw new Error(`Apple revoke failed: ${response.status}`)
}
