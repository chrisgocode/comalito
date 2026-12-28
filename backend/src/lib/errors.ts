import type { ContentfulStatusCode } from 'hono/utils/http-status'

/** An error the app understands. `code` is stable; the app chooses the words people read. */
export class ApiError extends Error {
  constructor(
    readonly status: ContentfulStatusCode,
    readonly code: string,
    message?: string,
  ) {
    super(message ?? code)
  }
}

export const notFound = () => new ApiError(404, 'not_found')
export const unauthorized = () => new ApiError(401, 'unauthorized')

/** D1 reports constraint failures only in the message text. */
export function constraintFailed(error: unknown, constraint: string): boolean {
  return error instanceof Error && error.message.includes(`constraint failed: ${constraint}`)
}
