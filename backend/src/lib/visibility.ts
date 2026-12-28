/** SQL that is true unless either person has blocked the other. Pass column names or numbered parameters only. */
export const notBlocked = (viewer: string, other: string) =>
  `NOT EXISTS (SELECT 1 FROM blocks WHERE (blocks.user_id = ${viewer} AND blocks.blocked_id = ${other})
                                       OR (blocks.user_id = ${other} AND blocks.blocked_id = ${viewer}))`

/** SQL that is true for a publication `p` by an author `u` that people may see. */
export const IS_PUBLIC = `p.live_version_id IS NOT NULL AND p.hidden_at IS NULL AND u.status = 'active'`
